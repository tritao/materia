package bimkit.ui;

import app.core.drawing.PaperSheetCanvas;
import app.core.drawing.PaperSheetCanvas.PaperSheetCanvasState;
import app.core.drawing.SheetToolController;
import app.core.drawing.SheetToolController.SheetAnnotationTool;
import app.core.editor.viewport.ViewportOverlayCard;
import archkit.Plan;
import archkit.SheetEdit;
import archkit.Sheets;
import drawingkit.Sheet;
import drawingkit.SheetSnap;
import drawingkit.SheetSnap.SheetSnapTarget;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.style.StyleType;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Stack;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import std.Observable;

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
    return result;
  }

  public function snapTargets(plan:Plan, id:String):Array<SheetSnapTarget> {
    _ = page(plan, id);
    return cachedSnaps;
  }
}

/** The active sheet. While it has no views, a card over the paper offers the active floor plan or a full drawing set. */
struct SheetView implements View {
  /** Tried in order after the scale in the sheet's form, until the plan fits the paper. */
  static final SCALES = [50, 75, 100, 125, 150, 200, 250, 500, 1000, 2000, 5000];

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
      default:
        (page.views.length == 0 ? "" : "Drag views   ·   ") + "Scroll to zoom   ·   Middle drag to pan";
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
        resolveHoverSnap: (paperX, paperY) -> SheetToolController.resolveReticle(page, snaps, activeTool, paperX,
        paperY,
        editor.sheets.pendingStart, "Detail callout"),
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
        default:
      }
    },
      onEscape: wasDragging -> {
      if (editor.sheets.pendingStart != null || editor.sheets.tool != SheetAnnotationTool.Select) {
        editor.sheets.resetTool();
      } else if (!wasDragging) {
        editor.setTool("Select");
      }
    }
    });
  }
}
