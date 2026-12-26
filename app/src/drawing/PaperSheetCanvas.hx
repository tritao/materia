package app.drawing;

import app.drawing.DrawingCamera;
import drawingkit.Sheet;
import drawingkit.Sheet.Viewport;
import haxeon.ui.Color;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Rect;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.style.StyleType;
import std.Observable;

/** Transient interaction state for a pan/zoom/drag 2D paper sheet canvas. */
class PaperSheetCanvasState implements Observable implements Disposable {
  public final surface = new DrawingSurface();
  public var drag:Null<Viewport> = null;
  public var dx:Float = 0.0;
  public var dy:Float = 0.0;
  public var panning:Bool = false;
  public var startX:Float = 0.0;
  public var startY:Float = 0.0;

  public function new() {}

  public function dispose():Void surface.dispose();

  public function cancel():Void {
    drag = null;
    panning = false;
    dx = 0.0;
    dy = 0.0;
  }
}

/** Configuration and callbacks for `PaperSheetCanvas`. */
typedef PaperSheetCanvasConfig = {
  final rootKey:String;
  final accessibilityLabel:String;
  final footerHeight:Float;
  final marginPx:Float;
  final selectedViewportId:String;
  final snapEnabled:Bool;
  final dragEnabled:Bool;
  final footerMessage:String;
  final footerIsError:Bool;
  final defaultHint:String;
  final onSelectViewport:Null<Viewport>->Void;
  final onMoveViewport:Viewport->Float->Float->Void;
  final ?onToolPointerDown:Float->Float->Void;
  final ?onEscape:Bool->Void;
}

/**
 * Shared interactive 2D paper sheet canvas (`drawingkit.Sheet`) with scroll-to-zoom,
 * middle-drag pan, `page.align(...)` magnetic viewport dragging, and footer validation feedback.
 * Used by both architectural `SheetView` and mechanical `MechanicalDrawingPanel`.
 */
class PaperSheetCanvas implements Stateful<PaperSheetCanvasState> {
  public static final Kind = new StyleType("paper-drawing-sheet");

  final page:Sheet;
  final camera:DrawingCamera;
  final config:PaperSheetCanvasConfig;

  public function new(page:Sheet, camera:DrawingCamera, config:PaperSheetCanvasConfig) {
    this.page = page;
    this.camera = camera;
    this.config = config;
  }

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):PaperSheetCanvasState return new PaperSheetCanvasState();

  public function body(context:BuildContext, state:PaperSheetCanvasState):ViewRoot {
    return buildNode(context, state, page, camera, config);
  }

  /** Build the interactive paper sheet `ViewRoot` using caller-owned `PaperSheetCanvasState`. */
  public static function buildNode(context:BuildContext, state:PaperSheetCanvasState, page:Sheet, camera:DrawingCamera,
      config:PaperSheetCanvasConfig):ViewRoot {
    final style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    final node = context.createNode(context.rootId(config.rootKey), LayoutVisualKind.Custom, style);
    node.focusable = true;
    node.semantics = new Semantics(AccessibilityRole.Image, config.accessibilityLabel);
    final tokens = context.theme.tokens;
    final fonts = context.fonts;
    final footerPx = config.footerHeight;
    final marginPx = config.marginPx;
    function frame(w:Float, h:Float) return camera.frame(0, -page.height, page.width, 0, w, h - footerPx, marginPx);

    node.onPaint((canvas, bounds) -> {
      final w = bounds.width, h = bounds.height - footerPx;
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
        if (active || config.selectedViewportId == v.id)
          canvas.drawRectBorder(new Rect(x, y, v.width * s, v.height * s), 1.5, tokens.accent);
      }
      canvas.restore();
      final issue = config.footerMessage != "" ? config.footerMessage : page.problem();
      final isError = config.footerMessage != "" ? config.footerIsError : issue != "";
      final footerText = issue != "" ? issue : config.defaultHint;
      surface.label(canvas, fonts, footerText, w * 0.5, h + footerPx * 0.5, w - 12.0,
        isError ? tokens.danger : tokens.textSecondary, 11.5);
    });

    node.on(UiEventKind.Scroll, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null || state.drag != null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      camera.zoomAt(p.x - bounds.x - bounds.width * 0.5, p.y - bounds.y - (bounds.height - footerPx) * 0.5,
        Math.pow(2, -event.deltaY * 0.002));
      event.preventDefault();
      event.stopPropagation();
    });

    node.on(UiEventKind.PointerDown, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      if (p.y - bounds.y >= bounds.height - footerPx) return;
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
      if (!config.dragEnabled) {
        final handler = config.onToolPointerDown;
        if (handler != null) handler(paperX, paperY);
        return;
      }
      state.drag = page.pick(paperX, paperY);
      config.onSelectViewport(state.drag);
      if (state.drag != null) {
        state.dx = 0.0;
        state.dy = 0.0;
        state.startX = p.x;
        state.startY = p.y;
        event.capturePointer();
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
        if (!config.snapEnabled || event.modifiers.contains(UiModifier.Alt)) {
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
      state.cancel();
      if (v != null && page.views.contains(v) && (Math.abs(dx) > 0.25 || Math.abs(dy) > 0.25)) {
        config.onMoveViewport(v, dx, dy);
      }
    });

    node.on(UiEventKind.PointerCancel, _ -> state.cancel());
    node.on(UiEventKind.Blur, _ -> state.cancel());
    node.on(UiEventKind.KeyDown, event -> {
      if (event.key == UiKey.Escape) {
        final wasDragging = state.drag != null;
        state.cancel();
        final onEsc = config.onEscape;
        if (onEsc != null) onEsc(wasDragging);
      }
    });

    return node;
  }
}
