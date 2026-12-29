package materia.bim.ui;

import app.core.editor.viewport.ViewportOverlayCard;
import materia.arch.BuildingSheetInput.SheetInput;
import materia.arch.Plan;
import materia.arch.SheetEdit;
import materia.arch.Sheets;
import materia.bim.ui.SheetSettings.SheetAnnotationGesture;
import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.Viewport;
import materia.drawing.Sheet;
import materia.drawing.SheetSnap.SheetSnapTarget;
import materia.drawing.SheetSnap;
import materia.drawing.ui.PaperSheetCanvas.PaperAnnotationHooks;
import materia.drawing.ui.PaperSheetCanvas.PaperSheetCanvasState;
import materia.drawing.ui.PaperSheetCanvas.PaperSnapReticle;
import materia.drawing.ui.PaperSheetCanvas;
import materia.drawing.ui.SheetAnnotationDrag.SheetAnnotationHandle;
import materia.drawing.ui.SheetAnnotationDrag;
import materia.drawing.ui.SheetToolController.SheetAnnotationTool;
import materia.drawing.ui.SheetToolController;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.style.StyleType;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.layout.Stack;
import haxeon.ui.widgets.text.Text;
import std.Observable;
import std.collections.ReadonlyArray;

class SheetState implements Observable implements Disposable {
  public final cache = SheetCache();
  public final canvas = PaperSheetCanvasState();
  public function new() {}
  public function dispose():Void canvas.dispose();
}

/** Memoization is independent of observable interaction state. */
class SheetCache {
  var previous:Null<Plan>;
  var cached:Null<Sheet>;
  var cachedSnaps:Array<SheetSnapTarget> = [];
  var cachedHandles:Array<SheetAnnotationHandle> = [];
  public function new() {}

  public function page(plan:Plan, id:String):Sheet {
    final current = cached;
    if (previous == plan && current != null && current.id == id) return current;
    final result = switch Sheets.compose(plan, id) {
      case Ok(sheet): sheet;
      case Err(reason): throw Exception('Could not compose sheet #$id: $reason');
    };
    previous = plan;
    cached = result;
    cachedSnaps = SheetSnap.extract(result);
    final def = plan.binding.value.sheet.find(s -> s.header.id == id);
    cachedHandles = def == null ? [] : SheetAnnotationMoves.handles(result, def);
    return result;
  }

  public function snapTargets(plan:Plan, id:String):Array<SheetSnapTarget> {
    _ = page(plan, id);
    return cachedSnaps;
  }

  public function handles(plan:Plan, id:String):Array<SheetAnnotationHandle> {
    _ = page(plan, id);
    return cachedHandles;
  }
}

/** Where the annotations of an architectural sheet can be grabbed, and what dragging one does to the model. */
private class SheetAnnotationMoves {
  static inline final BALLOON_RADIUS = 3.6;
  static inline final INK = "#0fa6d9";

  /** The handles of every annotation, in paint order. */
  public static function handles(page:Sheet, def:SheetInput):Array<SheetAnnotationHandle> {
    final result:Array<SheetAnnotationHandle> = [];
    for (c in def.sectionCut) {
      final vp = page.viewportById(c.view);
      final a = vp?.modelToPaper(c.x1.amount, c.y1.amount);
      final b = vp?.modelToPaper(c.x2.amount, c.y2.amount);
      if (a == null || b == null) continue;
      for (p in [a, {x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5}, b])
        result.push(SheetAnnotationHandle(SectionCut, c.header.id ?? "", c.view, p.x, p.y));
    }
    for (d in def.detail) {
      final p = page.viewportById(d.parent)?.modelToPaper(d.cx.amount, d.cy.amount);
      if (p != null) result.push(SheetAnnotationHandle(DetailCallout, d.header.id ?? "", d.parent, p.x, p.y));
    }
    for (a in def.assocDim) {
      final view = a.header.labels[0].trim();
      final line = dimensionLine(page.viewportById(view), a.x1.amount, a.y1.amount, a.x2.amount, a.y2.amount,
        a.offset.amount);
      if (line == null) continue;
      result.push(SheetAnnotationHandle(AssocDim, a.header.id ?? "", view, (line.ax + line.bx) * 0.5,
        (line.ay + line.by) * 0.5));
    }
    for (b in def.sheetBalloon) {
      final p = page.viewportById(b.view)?.modelToPaper(b.lx.amount, b.ly.amount);
      if (p != null) result.push(SheetAnnotationHandle(Balloon, b.header.id ?? "", b.view, p.x, p.y));
    }
    return result;
  }

  /** The ends of a dimension's line on paper, as `SheetAnnotations.appendLinearDim` offsets them. */
  static function dimensionLine(vp:Null<Viewport>, x1:Float, y1:Float, x2:Float, y2:Float,
      offset:Float):Null<{
        ax:Float,
        ay:Float,
        bx:Float,
        by:Float
      }> {
    final a = vp?.modelToPaper(x1, y1);
    final b = vp?.modelToPaper(x2, y2);
    if (a == null || b == null) return null;
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length < 1e-4) return null;
    final nx = -dy / length * offset;
    final ny = dx / length * offset;
    return {ax: a.x + nx, ay: a.y + ny, bx: b.x + nx, by: b.y + ny};
  }

  /** The place on paper that the dragged handle has moved to. */
  static function position(page:Sheet, vp:Viewport, g:SheetAnnotationGesture):{x:Float, y:Float} {
    final grid = g.free || g.handle.kind == AssocDim ? 0.0 : 1.0;
    final x = SheetAnnotationDrag.snapMm(g.handle.paperX + g.paperX - g.startX, grid);
    final y = SheetAnnotationDrag.snapMm(g.handle.paperY + g.paperY - g.startY, grid);
    // A detail or a cut shows what its view does, so it stays on that view.
    return switch g.handle.kind {
      case DetailCallout | SectionCut: SheetAnnotationDrag.clampToViewport(vp, x, y);
      case AssocDim | Balloon: SheetAnnotationDrag.clampToSheet(page, x, y);
    };
  }

  static function offset(vp:Viewport, a:materia.arch.BuildingSheetInput.SheetAssocDimInput, at:{x:Float, y:Float},
      free:Bool):Null<Float> {
    final value = SheetAnnotationDrag.computeAssocDimOffset(vp, a.x1.amount, a.y1.amount, a.x2.amount, a.y2.amount,
      at.x, at.y);
    return value == null ? null : SheetAnnotationDrag.snapMm(value, free ? 0.0 : 1.0);
  }

  /** The edit that a finished drag stands for. */
  public static function commit(plan:Plan, page:Sheet, def:SheetInput,
      g:SheetAnnotationGesture):Result<Plan, String> {
    final sheet = def.header.id ?? "";
    final id = g.handle.id;
    final vp = page.viewportById(g.handle.viewId);
    if (vp == null) return Err("Select the annotation again");
    final at = position(page, vp, g);
    switch g.handle.kind {
      case AssocDim:
        final item = def.assocDim.find(a -> a.header.id == id);
        final value = item == null ? null : offset(vp, item, at, g.free);
        if (value != null) return SheetEdit.moveAssocDimOffset(plan, sheet, id, value);
      case SectionCut:
        final delta = SheetAnnotationDrag.paperDeltaToModelDelta(vp, at.x - g.handle.paperX, at.y - g.handle.paperY);
        if (delta != null) return SheetEdit.moveSectionCut(plan, sheet, id, delta.dx, delta.dy);
      case DetailCallout:
        final model = vp.paperToModel(at.x, at.y);
        if (model != null) return SheetEdit.moveDetailCallout(plan, sheet, id, model.x, model.y);
      case Balloon:
        final model = vp.paperToModel(at.x, at.y);
        if (model != null) return SheetEdit.moveBalloon(plan, sheet, id, model.x, model.y);
    }
    return Err("Select the annotation again");
  }

  /** The outline of a dragged annotation at its new place, in paper millimetres. */
  public static function preview(page:Sheet, def:SheetInput, g:SheetAnnotationGesture):Array<Mark> {
    final id = g.handle.id;
    final vp = page.viewportById(g.handle.viewId);
    if (vp == null) return [];
    final at = position(page, vp, g);
    final dx = at.x - g.handle.paperX;
    final dy = at.y - g.handle.paperY;
    switch g.handle.kind {
      case AssocDim:
        final item = def.assocDim.find(a -> a.header.id == id);
        if (item == null) return [];
        final a = vp.modelToPaper(item.x1.amount, item.y1.amount);
        final b = vp.modelToPaper(item.x2.amount, item.y2.amount);
        final line = dimensionLine(vp, item.x1.amount, item.y1.amount, item.x2.amount, item.y2.amount,
          offset(vp, item, at, g.free) ?? item.offset.amount);
        if (a == null || b == null || line == null) return [];
        return [
          Line(a.x, a.y, line.ax, line.ay, INK, 0.2),
          Line(b.x, b.y, line.bx, line.by, INK, 0.2),
          Line(line.ax, line.ay, line.bx, line.by, INK, 0.4)
        ];
      case SectionCut:
        final item = def.sectionCut.find(c -> c.header.id == id);
        if (item == null) return [];
        final a = vp.modelToPaper(item.x1.amount, item.y1.amount);
        final b = vp.modelToPaper(item.x2.amount, item.y2.amount);
        return a == null || b == null ? [] : [Line(a.x + dx, a.y + dy, b.x + dx, b.y + dy, INK, 0.5)];
      case DetailCallout:
        final item = def.detail.find(d -> d.header.id == id);
        final scale = vp.transform?.scaleFactor;
        return item == null || scale == null ? [] : [Circle(at.x, at.y, item.r.amount * scale, INK, 0.4)];
      case Balloon:
        final item = def.sheetBalloon.find(b -> b.header.id == id);
        if (item == null) return [];
        final target = vp.modelToPaper(item.tx.amount, item.ty.amount);
        final marks:Array<Mark> = [Circle(at.x, at.y, BALLOON_RADIUS, INK, 0.4)];
        if (target != null) marks.push(Line(at.x, at.y, target.x, target.y, INK, 0.2));
        return marks;
    }
  }

  /** A ring around a handle. */
  public static function ring(h:SheetAnnotationHandle, strong:Bool):Mark
    return Circle(h.paperX, h.paperY, h.kind == Balloon ? BALLOON_RADIUS + 0.9 : 2.2, INK, strong ? 0.6 : 0.3);
}

/** The active sheet. While it has no views, a card over the paper offers the active floor plan or a full drawing set. */
struct SheetView implements View {
  /** Tried in order after the scale in the sheet's form, until the plan fits the paper. */
  static final SCALES:ReadonlyArray<Int> = [50, 75, 100, 125, 150, 200, 250, 500, 1000, 2000, 5000];

  public function new(final editor:ArchitectureSession, final id:String) {}

  public function build(context:BuildContext):ViewRoot {
    final layers = [StackChild("canvas", SheetCanvas(editor, id), 0.0, 0.0, 0, LayoutAxis.grow(),
      LayoutAxis.grow())];
    final sheet = editor.plan.binding.value.sheet.find(s -> s.header.id == id);
    if (sheet != null && sheet.viewport.length == 0) {
      layers.push(StackChild("empty",
        ViewportOverlayCard.cornerLayer("empty-sheet", prompt(context.theme.tokens), LayoutAlignmentX.Center,
        LayoutDistribution.Center), 0.0, 0.0, 1, LayoutAxis.grow(), LayoutAxis.grow()));
    }
    return Stack(layers).build(context);
  }

  function prompt(tokens:ThemeTokens):View {
    final level = editor.plan.levels[editor.floorIndex];
    final actions = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 8,
      rowGap = 6,
      wrapMode = LayoutWrapMode.Wrap
    };
    return ViewportOverlayCard.card([
      Keyed("title", Text("This sheet is empty", null, tokens.textPrimary)),
      Keyed("help", Text("Start with the plan of " + level.label
        + ", or create sheets with every floor plan, the elevations and a section. Other views are under Place a view in the Inspector.",
        null, tokens.textSecondary,
        TextStyleOverride.paragraph(TextWrap.Word))),
      Keyed("actions", Row([
        Keyed("place", Button("Place active plan", null, () -> placePlan(), null, ButtonVariant.Primary)),
        Keyed("set", Button("Create drawing set", null, () -> editor.sheets.addSet(editor)))
      ], actions))
    ], tokens, LayoutAxis.grow(0, 340, 1, 0), Insets(16.0, 14.0, 16.0, 14.0), 10.0, 1.0, 1.0);
  }

  /** Places the active level at the form's scale, or at the next smaller standard one that fits the paper. */
  function placePlan():Void {
    // The view must fit the paper the form shows.
    if (!editor.sheets.settle(editor)) return;
    final plan = editor.plan;
    final level = plan.levels[editor.floorIndex].id;
    final typed = Int.parse(editor.sheets.scale.trim()).unwrapOr(0);
    final first = typed > 0 ? typed : 100;
    var placed = SheetEdit.place(plan, id, level, first);
    for (scale in SCALES) {
      if (placed.isOk()) break;
      if (scale > first) placed = SheetEdit.place(plan, id, level, scale);
    }
    if (!editor.create(placed)) return;
    final views = editor.plan.binding.value.sheet.find(s -> s.header.id == id)?.viewport ?? [];
    if (views.length > 0) editor.sheets.select(editor.plan, views[views.length - 1].header.id ?? "");
  }
}

/** Architectural sheet canvas delegating paper framing, pan/zoom, and viewport drag to `PaperSheetCanvas`. */
private struct SheetCanvas implements Stateful<SheetState> {
  public static final Kind = StyleType("architecture-sheet");

  public function new(final editor:ArchitectureSession, final id:String) {}

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):SheetState return SheetState();

  public function body(context:BuildContext, state:SheetState):ViewRoot {
    final plan = editor.plan;
    final page = state.cache.page(plan, id);
    final snaps = state.cache.snapTargets(plan, id);
    final handles = state.cache.handles(plan, id);
    final activeTool = editor.sheets.tool;
    final hint = switch activeTool {
      case SnappedDim:
        editor.sheets.pendingStart == null
          ? "Click first snap point for dimension   ·   Esc to cancel"
          : "Click second snap point to place dimension   ·   Esc to cancel";
      case SectionCut:
        editor.sheets.pendingStart == null
          ? "Click start point for section cut line   ·   Esc to cancel"
          : "Click end point for section cut line   ·   Esc to cancel";
      case Detail:
        "Click a view to place circular detail callout   ·   Esc to cancel";
      case Balloon:
        editor.sheets.pendingStart == null
          ? "Click the element for the balloon to point at   ·   Esc to cancel"
          : "Click where the balloon goes   ·   Esc to cancel";
      default:
        final drag = handles.length > 0 ? "Drag views or annotations   ·   " : "Drag views   ·   ";
        (page.views.length == 0 ? "" : drag) + "Scroll to zoom   ·   Middle drag to pan";
    };
    return PaperSheetCanvas.buildNode(context, state.canvas, page, editor.sheetCamera, {rootKey: "sheet",
      accessibilityLabel: "Drawing sheet view",
      footerHeight: 32.0,
      marginPx: 14.0,
      selectedViewportId: editor.sheets.selected,
      snapEnabled: editor.sheets.snap,
      dragEnabled: activeTool == SheetAnnotationTool.Select,
      footerMessage: editor.message,
      footerIsError: editor.message != "",
      defaultHint: hint,
      onSelectViewport: v -> editor.sheets.select(plan, v?.id ?? ""),
      onMoveViewport: (v, dx, dy) -> {
        final rdx = Math.round(dx), rdy = Math.round(dy);
        if (plan == editor.plan && (rdx != 0 || rdy != 0))
          editor.create(Sheets.move(plan, v.id, Math.round(v.x) + rdx, Math.round(v.y) + rdy));
      },
        annotations: annotationHooks(plan, page, handles),
        resolveHoverSnap: (paperX, paperY) -> activeTool == SheetAnnotationTool.Balloon
        ? balloonReticle(page, snaps, paperX, paperY)
        : SheetToolController.resolveReticle(page, snaps, activeTool, paperX, paperY, editor.sheets.pendingStart,
        "Detail callout"),
        onToolPointerDown: (paperX, paperY) -> {
      if (plan != editor.plan) return;
      switch activeTool {
        case SnappedDim:
          final first = editor.sheets.pendingStart;
          if (first == null) {
            final hit = SheetSnap.nearest(snaps, paperX, paperY, 7.0);
            editor.sheets.pendingStart = hit != null ? {x: hit.paperX, y: hit.paperY} : {x: paperX, y: paperY};
            editor.reportSheetStatus("");
          } else {
            editor.sheets.pendingStart = null;
            switch SheetToolController.resolveSnappedDim(page, snaps, first.x, first.y, paperX, paperY, 8.0) {
              case Assoc(viewId, x1, y1, x2, y2, offsetMm):
                _ = editor.create(SheetEdit.addAssocDim(plan, id, {
                  viewId: viewId,
                  x1ModelMm: x1,
                  y1ModelMm: y1,
                  x2ModelMm: x2,
                  y2ModelMm: y2,
                  offsetMm: offsetMm
                }));
              case Paper(_, _, _, _, _):
                editor.reportSheetStatus("Pick both dimension points inside the same scaled view");
            }
          }
        case SectionCut:
          final first = editor.sheets.pendingStart;
          if (first == null) {
            final hit = SheetSnap.nearest(snaps, paperX, paperY, 7.0);
            final vp = hit != null ? page.viewportById(hit.viewId) : page.pick(paperX, paperY);
            if (vp == null || vp.transform == null) {
              editor.reportSheetStatus("Click inside a scaled view to start a section cut line");
            } else {
              editor.sheets.pendingStart = hit != null ? {x: hit.paperX, y: hit.paperY} : {x: paperX, y: paperY};
              editor.reportSheetStatus("");
            }
          } else {
            editor.sheets.pendingStart = null;
            final cut = SheetToolController.resolveSectionCut(page, snaps, first.x, first.y, paperX, paperY);
            if (cut == null) {
              editor.reportSheetStatus("Pick two distinct points inside the same scaled view for a section cut");
            } else {
              _ = editor.create(SheetEdit.addSectionCut(plan, id, {
                viewId: cut.viewId,
                x1ModelMm: cut.x1Model,
                y1ModelMm: cut.y1Model,
                x2ModelMm: cut.x2Model,
                y2ModelMm: cut.y2Model,
                lookX: cut.lookX,
                lookY: cut.lookY
              }));
            }
          }
        case Detail:
          final target = SheetToolController.resolveDetailTarget(page, snaps, paperX, paperY);
          if (target == null) {
            editor.reportSheetStatus("Click inside a scaled view to place a detail callout");
          } else {
            final vp = page.viewportById(target.viewId);
            final tr = vp?.transform;
            final radiusMm = tr != null && tr.scaleFactor > 1e-9
              ? Math.max(400.0, 12.0 / tr.scaleFactor)
              : 1200.0;
            _ = editor.create(SheetEdit.addDetailCallout(plan, id, {
              parentViewId: target.viewId,
              cxModelMm: target.cxModel,
              cyModelMm: target.cyModel,
              radiusModelMm: radiusMm,
              magnification: 2.5
            }));
          }
        case Balloon: placeBalloon(plan, page, snaps, paperX, paperY);
        default:
      }
    },
      onEscape: wasDragging -> {
      if (editor.sheets.pendingStart != null || editor.sheets.tool != SheetAnnotationTool.Select) {
        editor.sheets.resetTool();
      } else if (!wasDragging) {
        if (editor.sheets.selectedAnnotationId != null) editor.sheets.clearAnnotation();
        else editor.setTool("Select");
      }
    }
    });
  }

  function annotationHooks(plan:Plan, page:Sheet, handles:Array<SheetAnnotationHandle>):PaperAnnotationHooks {
    final settings = editor.sheets;
    final def = plan.binding.value.sheet.find(s -> s.header.id == id);
    return {press: (x, y) -> {
      final hit = plan == editor.plan ? SheetAnnotationDrag.hitTest(handles, x, y) : null;
      if (hit == null) return false;
      settings.selectAnnotation(hit);
      settings.annotationDrag = SheetAnnotationGesture(hit, x, y, x, y);
      return true;
    },
      drag: (x, y, free) -> {
      final g = settings.annotationDrag;
      if (g != null) settings.annotationDrag = g.with(paperX: x, paperY: y, free:);
    },
      release: () -> {
      final g = settings.annotationDrag;
      settings.annotationDrag = null;
      if (g == null || !g.moved() || def == null || plan != editor.plan) return;
      switch SheetAnnotationMoves.commit(plan, page, def, g) {
        // A drag back to where it began is not an edit.
        case Ok(next) if (next == plan):
        case result: _ = editor.create(result);
      }
    },
      cancel: () -> settings.annotationDrag = null,
      hover: (x, y) -> {
      final hit = SheetAnnotationDrag.hitTest(handles, x, y);
      if (hit?.id != settings.hoveredAnnotation?.id) settings.hoveredAnnotation = hit;
    },
      remove: () -> plan == editor.plan && settings.removeSelectedAnnotation(editor),
      overlay: () -> {
      final g = settings.annotationDrag;
      if (g != null && g.moved() && def != null) return SheetAnnotationMoves.preview(page, def, g);
      final picked = settings.selectedAnnotationId;
      final over = settings.hoveredAnnotation?.id;
      return [for (h in handles) if (h.id == picked || h.id == over) SheetAnnotationMoves.ring(h, h.id == picked)];
    }
    };
  }

  function balloonReticle(page:Sheet, snaps:Array<SheetSnapTarget>, x:Float, y:Float):Null<PaperSnapReticle> {
    if (editor.sheets.pendingStart == null)
      return SheetToolController.resolveReticle(page, snaps, SheetAnnotationTool.Detail, x, y, null, "Balloon target");
    final at = SheetAnnotationDrag.clampToSheet(page, x, y);
    return {kind: "circle", paperX: at.x, paperY: at.y, label: "Balloon"};
  }

  /** The first click picks the element and its view. The second can be beside the view, where balloons usually go. */
  function placeBalloon(plan:Plan, page:Sheet, snaps:Array<SheetSnapTarget>, x:Float, y:Float):Void {
    final settings = editor.sheets;
    final first = settings.pendingStart;
    final target = SheetToolController.resolveDetailTarget(page, snaps, first?.x ?? x, first?.y ?? y);
    final vp = target == null ? null : page.viewportById(target.viewId);
    if (target == null || vp == null) {
      settings.pendingStart = null;
      editor.reportSheetStatus("Click inside a scaled view to choose what the balloon points at");
      return;
    }
    if (first == null) {
      settings.pendingStart = {x: x, y: y};
      editor.reportSheetStatus("");
      return;
    }
    final at = SheetAnnotationDrag.clampToSheet(page, x, y);
    final tip = vp.modelToPaper(target.cxModel, target.cyModel);
    final head = vp.paperToModel(at.x, at.y);
    if (tip == null || head == null) return;
    final dx = at.x - tip.x;
    final dy = at.y - tip.y;
    if (dx * dx + dy * dy < 25.0) {
      editor.reportSheetStatus("Click farther from the element, so that the balloon does not cover it");
      return;
    }
    settings.pendingStart = null;
    final placed = editor.create(SheetEdit.addBalloon(plan, id, {
      viewId: target.viewId,
      txModelMm: target.cxModel,
      tyModelMm: target.cyModel,
      lxModelMm: head.x,
      lyModelMm: head.y,
      item: settings.balloonItem
    }));
    if (placed) settings.balloonItem = "";
  }
}
