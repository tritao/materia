package app.editor;

import app.BlueprintAssemblySession;
import app.EditorScene;
import app.Main.ReferenceEditorApp;
import app.SheetSettings.BackgroundExport;
import app.drawing.DrawingSurface;
import app.drawing.SheetRenderer;
import app.editor.MechanicalDrawingSession.DrawingTool;
import drawingkit.Sheet;
import drawingkit.Sheet.Viewport;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Rect;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.style.StyleType;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import std.Observable;

private class DrawingCanvasState implements Observable implements Disposable {
  public final surface = new DrawingSurface();
  public var drag:Null<Viewport> = null;
  public var dx:Float = 0.0;
  public var dy:Float = 0.0;
  public var panning:Bool = false;
  public var startX:Float = 0.0;
  public var startY:Float = 0.0;
  public var pendingDimStart:Null<{x:Float, y:Float}> = null;

  public function new() {}

  public function dispose():Void surface.dispose();

  public function cancel():Void {
    drag = null;
    panning = false;
    dx = 0.0;
    dy = 0.0;
    pendingDimStart = null;
  }
}

/**
 * Interactive 2D Mechanical Engineering Drawing dock panel (`"drawing"`).
 *
 * Renders associative multi-view orthographic & section drawings (`drawingkit.Sheet`) on a
 * pan/zoom paper canvas with draggable viewports, BOM tables, interactive callout balloons,
 * GD&T feature-control frames, linear dimensions, and one-click PDF / SVG / DXF export.
 */
@:access(app.Main.ReferenceEditorApp)
class MechanicalDrawingPanel {
  static final exports = new BackgroundExport();

  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    final drawing = app.drawingSession;
    final _ = drawing.revision;
    final tokens = context.theme.tokens;
    final toolbarStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      padding = new Insets(8.0, 6.0, 8.0, 6.0),
      childGap = 6.0,
      rowGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap
    };

    function pill(key:String, label:String, active:Bool, onClick:Void->Void):Keyed {
      return new Keyed(key, new Button(label, null, () -> {
        onClick();
        app.invalidateView();
      }, true, active ? ButtonVariant.Primary : ButtonVariant.Secondary));
    }

    final viewRow = new Row([
      pill("v-front", "Front", drawing.includeFront, () -> drawing.toggleView("front")),
      pill("v-top", "Top", drawing.includeTop, () -> drawing.toggleView("top")),
      pill("v-right", "Right", drawing.includeRight, () -> drawing.toggleView("right")),
      pill("v-iso", "Iso", drawing.includeIso, () -> drawing.toggleView("iso")),
      pill("v-sec", "Section", drawing.includeSection, () -> drawing.toggleView("section")),
      pill("opt-hid", "Hidden", drawing.showHiddenLines, () -> drawing.toggleOption("hidden")),
      pill("opt-dim", "Auto dims", drawing.showDimensions, () -> drawing.toggleOption("dims")),
      pill("opt-bom", "BOM", drawing.showBom, () -> drawing.toggleOption("bom")),
      pill("opt-bal", "Auto balloons", drawing.showBalloons, () -> drawing.toggleOption("balloons"))
    ], toolbarStyle);

    final formatRow = new Row([
      pill("fmt-a4", "A4", drawing.format == "A4", () -> drawing.setFormat("A4")),
      pill("fmt-a3", "A3", drawing.format == "A3", () -> drawing.setFormat("A3")),
      pill("fmt-a2", "A2", drawing.format == "A2", () -> drawing.setFormat("A2")),
      pill("fmt-port", drawing.portrait ? "Portrait" : "Landscape", drawing.portrait, () -> drawing.togglePortrait()),
      pill("sc-auto", "Auto", drawing.scaleFactor <= 0.0, () -> drawing.setScaleFactor(0.0)),
      pill("sc-1", "1:1", Math.abs(drawing.scaleFactor - 1.0) < 1e-4, () -> drawing.setScaleFactor(1.0)),
      pill("sc-2", "1:2", Math.abs(drawing.scaleFactor - 0.5) < 1e-4, () -> drawing.setScaleFactor(0.5)),
      pill("sc-5", "1:5", Math.abs(drawing.scaleFactor - 0.2) < 1e-4, () -> drawing.setScaleFactor(0.2)),
      pill("t-sel", "Move", drawing.activeTool == DrawingTool.Select, () -> drawing.setTool(DrawingTool.Select)),
      pill("t-bal", "+ Balloon", drawing.activeTool == DrawingTool.Balloon,
        () -> drawing.setTool(DrawingTool.Balloon)),
      pill("t-gdt", "+ GD&T", drawing.activeTool == DrawingTool.Gdt, () -> drawing.setTool(DrawingTool.Gdt)),
      pill("t-dim", "+ Dim", drawing.activeTool == DrawingTool.LinearDimension,
        () -> drawing.setTool(DrawingTool.LinearDimension)),
      pill("t-clr", "Clear notes", false, () -> drawing.clearAnnotations()),
      pill("exp-pdf", "Export PDF", false, () -> exportDrawing(app, "pdf")),
      pill("exp-svg", "Export SVG", false, () -> exportDrawing(app, "svg")),
      pill("exp-dxf", "Export DXF", false, () -> exportDrawing(app, "dxf"))
    ], toolbarStyle);

    final rootStyle = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow(), childGap = 0.0};
    final sheetResult = drawing.compose(app.scene, app.session.blueprintAssembly);
    final body:Keyed = switch sheetResult {
      case Ok(sheet):
        new Keyed("canvas", new MechanicalSheetCanvas(drawing, sheet, app.scene, app.session.blueprintAssembly,
          () -> app.invalidateView()));
      case Err(reason):
        new Keyed("empty", new Text(reason, null, tokens.textSecondary));
    };

    return new Column([
      new Keyed("views", viewRow),
      new Keyed("format", formatRow),
      body
    ], rootStyle);
  }

  static function exportDrawing(app:ReferenceEditorApp, ext:String):Void {
    final chooser = app.files;
    if (chooser == null || exports.running) return;
    final drawing = app.drawingSession;
    final baseName = drawing.sheetNumber + "." + ext;
    chooser.chooseExport("Export 2D Engineering Drawing (" + ext.toUpperCase() + ")", baseName, (path, error) -> {
      if (error != null) {
        app.reportFailure(error);
        return;
      }
      if (path == null) return;
      final sheet = switch drawing.compose(app.scene, app.session.blueprintAssembly) {
        case Ok(s): s;
        case Err(reason):
          app.reportFailure("2D drawing export failed: " + reason);
          return;
      };
      final startRevision = drawing.revision;
      exports.runOn(chooser.host.scheduler, "Exporting " + ext.toUpperCase() + "…",
        () -> MechanicalDrawingSession.writeSheetToFile(sheet, path),
        result -> {
          switch result {
            case Ok():
              app.clearFailure();
              app.log(BackgroundExport.saved(path, drawing.revision != startRevision));
            case Err(reason):
              app.reportFailure("2D drawing export failed: " + reason);
          }
          app.invalidateView();
        });
    });
  }
}

private class MechanicalSheetCanvas implements Stateful<DrawingCanvasState> {
  public static final Kind = new StyleType("mechanical-drawing-sheet");
  static inline var FOOTER_PX = 28.0;

  final session:MechanicalDrawingSession;
  final page:Sheet;
  final scene:EditorScene;
  final blueprint:Null<BlueprintAssemblySession>;
  final onChanged:Void->Void;

  public function new(session:MechanicalDrawingSession, page:Sheet, scene:EditorScene,
      blueprint:Null<BlueprintAssemblySession>, onChanged:Void->Void) {
    this.session = session;
    this.page = page;
    this.scene = scene;
    this.blueprint = blueprint;
    this.onChanged = onChanged;
  }

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):DrawingCanvasState return new DrawingCanvasState();

  public function body(context:BuildContext, state:DrawingCanvasState):ViewRoot {
    final style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    final node = context.createNode(context.rootId("mech-sheet"), LayoutVisualKind.Custom, style);
    node.focusable = true;
    node.semantics = new Semantics(AccessibilityRole.Image, "Mechanical 2D engineering drawing sheet");
    final tokens = context.theme.tokens;
    final fonts = context.fonts;
    final camera = session.camera;
    function frame(w:Float, h:Float) return camera.frame(0, -page.height, page.width, 0, w, h - FOOTER_PX, 16);

    node.onPaint((canvas, bounds) -> {
      final w = bounds.width, h = bounds.height - FOOTER_PX;
      if (w <= 0 || h <= 0) return;
      final f = frame(w, bounds.height);
      final s = f.scale;
      final surface = state.surface;
      surface.beginPaint();
      canvas.save();
      canvas.clip(new Rect(0, 0, w, h));
      canvas.fillRect(new Rect(0, 0, w, h), tokens.surfaceSunken);
      canvas.fillRect(new Rect(f.x(0), f.y(0), page.width * s, page.height * s), Color.rgba(1, 1, 1));
      SheetRenderer.drawMarks(canvas, fonts, surface, page.marks, f.x(0), f.y(0), s, page.markStyles);
      for (v in page.views) {
        final active = state.drag == v;
        final x = f.x(v.x + (active ? state.dx : 0.0));
        final y = f.y(-v.y - (active ? state.dy : 0.0));
        SheetRenderer.drawMarks(canvas, fonts, surface, v.marks, x, y, s, v.markStyles);
        if (active || session.selectedViewportId == v.id)
          canvas.drawRectBorder(new Rect(x, y, v.width * s, v.height * s), 1.5, tokens.accent);
      }
      canvas.restore();
      final problem = page.problem();
      final hint = switch session.activeTool {
        case Select: "Drag views to arrange · Scroll to zoom · Middle-drag to pan";
        case Balloon: "Click on a view to place a numbered BOM callout balloon · Esc to cancel";
        case Gdt: 'Click to place GD&T frame [${session.gdtSymbol} ${session.gdtTolerance} | ${session.gdtDatumA}] · Esc to cancel';
        case LinearDimension: state.pendingDimStart == null
          ? "Click first point for linear dimension · Esc to cancel"
          : "Click second point to finish linear dimension · Esc to cancel";
      };
      final footerText = problem != "" ? problem : hint;
      surface.label(canvas, fonts, footerText, w * 0.5, h + FOOTER_PX * 0.5, w - 12.0,
        problem != "" ? tokens.danger : tokens.textSecondary, 11.5);
    });

    node.on(UiEventKind.Scroll, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null || state.drag != null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      camera.zoomAt(p.x - bounds.x - bounds.width * 0.5, p.y - bounds.y - (bounds.height - FOOTER_PX) * 0.5,
        Math.pow(2, -event.deltaY * 0.002));
      event.preventDefault();
      event.stopPropagation();
    });

    node.on(UiEventKind.PointerDown, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      if (p.y - bounds.y >= bounds.height - FOOTER_PX) return;
      final f = frame(bounds.width, bounds.height);
      final paperX = f.worldX(p.x - bounds.x);
      final paperY = -f.worldY(p.y - bounds.y);
      if (event.button == 2) {
        state.panning = true;
        state.startX = p.x;
        state.startY = p.y;
        event.capturePointer();
        return;
      }
      if (event.button != 0) return;
      switch session.activeTool {
        case Select:
          state.drag = page.pick(paperX, paperY);
          session.selectedViewportId = state.drag?.id ?? "";
          if (state.drag != null) {
            state.dx = 0.0;
            state.dy = 0.0;
            state.startX = p.x;
            state.startY = p.y;
            event.capturePointer();
          }
          onChanged();
        case Balloon:
          final item = '${session.balloons.length + 1}';
          _ = session.addBalloon(item, paperX + 12.0, Math.max(12.0, paperY - 10.0), paperX, paperY);
          onChanged();
        case Gdt:
          _ = session.addGdtFrame(paperX + 10.0, Math.max(12.0, paperY - 10.0), paperX, paperY);
          onChanged();
        case LinearDimension:
          final first = state.pendingDimStart;
          if (first == null) {
            state.pendingDimStart = {x: paperX, y: paperY};
          } else {
            state.pendingDimStart = null;
            _ = session.addLinearDimension(first.x, first.y, paperX, paperY);
            onChanged();
          }
      }
    });

    node.on(UiEventKind.PointerMove, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      if (state.panning) {
        camera.pan(p.x - state.startX, p.y - state.startY);
        state.startX = p.x;
        state.startY = p.y;
      } else if (state.drag != null) {
        final s = frame(bounds.width, bounds.height).scale;
        final v = state.drag;
        if (v == null) return;
        final rawX = v.x + (p.x - state.startX) / s;
        final rawY = v.y + (p.y - state.startY) / s;
        if (event.modifiers.contains(UiModifier.Alt)) {
          state.dx = rawX - v.x;
          state.dy = rawY - v.y;
        } else {
          final snapped = page.align(v, rawX, rawY, 6.0 / s);
          state.dx = snapped.x - v.x;
          state.dy = snapped.y - v.y;
        }
      }
    });

    node.on(UiEventKind.PointerUp, _ -> {
      final v = state.drag;
      final dx = state.dx, dy = state.dy;
      state.drag = null;
      state.panning = false;
      state.dx = 0.0;
      state.dy = 0.0;
      if (v != null && (Math.abs(dx) > 0.25 || Math.abs(dy) > 0.25)) {
        session.moveViewport(v.id, dx, dy);
        onChanged();
      }
    });

    node.on(UiEventKind.PointerCancel, _ -> state.cancel());
    node.on(UiEventKind.Blur, _ -> state.cancel());
    node.on(UiEventKind.KeyDown, event -> {
      if (event.key == UiKey.Escape) {
        state.cancel();
        session.setTool(DrawingTool.Select);
        onChanged();
      }
    });

    return node;
  }
}
