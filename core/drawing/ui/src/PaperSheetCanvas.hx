package materia.drawing.ui;

import app.core.editor.viewport.DrawingSurface;
import materia.drawing.Sheet;
import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.Viewport;
import haxeon.ui.Color;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Path.PathBuilder;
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
import materia.project.drawing.DrawingCamera;
import std.Observable;

/** Visual snap target reticle drawn over a 2D sheet before clicking. */
typedef PaperSnapReticle = {
  /** `"vertex"`, `"midpoint"`, `"circle"`, or `"detail"`. */
  final kind:String;
  final paperX:Float;
  final paperY:Float;
  final label:String;
}

/** Transient interaction state for a pan/zoom/drag 2D paper sheet canvas. */
class PaperSheetCanvasState implements Observable implements Disposable {
  public final surface = DrawingSurface();
  public var drag:Null<Viewport> = null;
  public var dx:Float = 0.0;
  public var dy:Float = 0.0;
  public var panning:Bool = false;
  /** Whether the pointer holds an annotation. Its position is the hooks' own state. */
  public var annotating:Bool = false;
  public var startX:Float = 0.0;
  public var startY:Float = 0.0;
  public var hoverReticle:Null<PaperSnapReticle> = null;

  public function new() {}

  public function dispose():Void surface.dispose();

  public function cancel():Void {
    drag = null;
    panning = false;
    annotating = false;
    dx = 0.0;
    dy = 0.0;
    hoverReticle = null;
  }
}

/** Selecting and dragging annotations while `dragEnabled` is set. Points are in paper millimetres. */
typedef PaperAnnotationHooks = {
  /** Takes a press that lands on an annotation. False leaves it to the viewport below. */
  final press:(Float, Float) -> Bool;
  /** The last argument is whether Alt asks for free movement. */
  final drag:(Float, Float, Bool) -> Void;
  final release:() -> Void;
  final cancel:() -> Void;
  final hover:(Float, Float) -> Void;
  /** Deletes the selected annotation. False when there is none. */
  final remove:() -> Bool;
  /** What to paint above the sheet, such as the selection and the annotation being dragged. */
  final overlay:() -> Array<Mark>;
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
  final onSelectViewport:(Null<Viewport>) -> Void;
  final onMoveViewport:(Viewport, Float, Float) -> Void;
  final ?onToolPointerDown:(Float, Float) -> Void;
  final ?resolveHoverSnap:(Float, Float) -> Null<PaperSnapReticle>;
  final ?onEscape:(Bool) -> Void;
  final ?annotations:PaperAnnotationHooks;
}

/**
 * Shared interactive 2D paper sheet canvas (`materia.drawing.Sheet`) with scroll-to-zoom,
 * middle-drag pan, `page.align(...)` magnetic viewport dragging, and footer validation feedback.
 * Used by both architectural `SheetView` and mechanical `MechanicalDrawingPanel`.
 */
struct PaperSheetCanvas implements Stateful<PaperSheetCanvasState> {
  public static final Kind = StyleType("paper-drawing-sheet");

  public function new(final page:Sheet, final camera:DrawingCamera, final config:PaperSheetCanvasConfig) {}

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):PaperSheetCanvasState return PaperSheetCanvasState();

  public function body(context:BuildContext, state:PaperSheetCanvasState):ViewRoot {
    return buildNode(context, state, page, camera, config);
  }

  /** Build the interactive paper sheet `ViewRoot` using caller-owned `PaperSheetCanvasState`. */
  public static function buildNode(context:BuildContext, state:PaperSheetCanvasState, page:Sheet, camera:DrawingCamera,
      config:PaperSheetCanvasConfig):ViewRoot {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    final node = context.createNode(context.rootId(config.rootKey), LayoutVisualKind.Custom, style);
    node.focusable = true;
    node.semantics = Semantics(AccessibilityRole.Image, config.accessibilityLabel);
    final tokens = context.theme.tokens;
    final fonts = context.fonts;
    final footerPx = config.footerHeight;
    final marginPx = config.marginPx;
    final annotations = config.annotations;
    // Every way a gesture can end early goes through here, so the hooks never keep a drag the canvas dropped.
    function cancel():Void {
      final held = state.annotating;
      state.cancel();
      if (held && annotations != null) annotations.cancel();
    }
    function frame(w:Float, h:Float) return camera.frame(0, -page.height, page.width, 0, w, h - footerPx, marginPx);

    node.onPaint((canvas, bounds) -> {
      final w = bounds.width, h = bounds.height - footerPx;
      if (w <= 0 || h <= 0) return;
      final f = frame(w, bounds.height);
      final s = f.scale;
      final surface = state.surface;
      surface.beginPaint();
      canvas.save();
      canvas.clip(Rect(0, 0, w, h));
      canvas.fillRect(Rect(0, 0, w, h), tokens.surfaceSunken);
      canvas.fillRect(Rect(f.x(0), f.y(0), page.width * s, page.height * s), Color.rgba(1, 1, 1));
      SheetRenderer.drawMarks(canvas, fonts, surface, page.marks, {left: f.x(0), top: f.y(0), scale: s},
        page.markStyles);
      for (v in page.views) {
        final active = state.drag == v;
        final x = f.x(v.x + (active ? state.dx : 0.0));
        final y = f.y(-v.y - (active ? state.dy : 0.0));
        SheetRenderer.drawMarks(canvas, fonts, surface, v.marks, {left: x, top: y, scale: s}, v.markStyles);
        if (active || config.selectedViewportId == v.id)
          canvas.drawRectBorder(Rect(x, y, v.width * s, v.height * s), 1.5, tokens.accent);
      }
      if (annotations != null) {
        SheetRenderer.drawMarks(canvas, fonts, surface, annotations.overlay(), {left: f.x(0), top: f.y(0), scale: s});
      }
      final reticle = state.hoverReticle;
      if (reticle != null) {
        final rx = f.x(reticle.paperX);
        final ry = f.y(-reticle.paperY);
        final accent = Color.rgba(0.06, 0.65, 0.85, 1.0);
        final path = PathBuilder();
        switch reticle.kind {
          case "circle":
            // Circle + crosshair reticle for circular bore/arc snaps
            final r = 7.0;
            for (k in 0...16) {
              final a = (k / 16.0) * Math.PI * 2.0;
              final cx = rx + Math.cos(a) * r, cy = ry + Math.sin(a) * r;
              if (k == 0) path.moveTo(cx, cy) else path.lineTo(cx, cy);
            }
            path.close();
            path.moveTo(rx - 4.0, ry).lineTo(rx + 4.0, ry);
            path.moveTo(rx, ry - 4.0).lineTo(rx, ry + 4.0);
          case "midpoint":
            // Diamond reticle for edge midpoint snaps
            path.moveTo(rx, ry - 6.0).lineTo(rx + 6.0, ry).lineTo(rx, ry + 6.0).lineTo(rx - 6.0, ry).close();
          default:
            // Square reticle for vertex/detail snaps
            path.moveTo(rx - 5.0, ry - 5.0).lineTo(rx + 5.0, ry - 5.0).lineTo(rx + 5.0, ry + 5.0)
              .lineTo(rx - 5.0, ry + 5.0).close();
        }
        canvas.strokeTransient(path.build(), accent, 1.8);
        if (reticle.label != "") {
          final lw = Math.max(32.0, reticle.label.codePointCount() * 6.4 + 10.0);
          canvas.fillRect(Rect(rx + 10.0, ry - 18.0, lw, 16.0), Color.rgba(0.10, 0.14, 0.20, 0.90));
          surface.label(canvas, fonts, reticle.label, {
            cx: rx + 10.0 + lw * 0.5,
            cy: ry - 10.0,
            max: lw,
            color: Color.rgba(0.95, 0.98, 1.0, 1.0),
            size: 10.5
          });
        }
      }
      canvas.restore();
      final issue = config.footerMessage != "" ? config.footerMessage : page.problem();
      final isError = config.footerMessage != "" ? config.footerIsError : issue != "";
      final footerText = issue != "" ? issue : config.defaultHint;
      surface.label(canvas, fonts, footerText, {
        cx: w * 0.5,
        cy: h + footerPx * 0.5,
        max: w - 12.0,
        color: isError ? tokens.danger : tokens.textSecondary,
        size: 11.5
      });
    });

    node.on(UiEventKind.Scroll, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null || state.drag != null || state.annotating) return;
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
      if (annotations != null && annotations.press(paperX, paperY)) {
        state.annotating = true;
        event.capturePointer();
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
      } else if (state.annotating) {
        final f = frame(bounds.width, bounds.height);
        if (annotations != null) {
          annotations.drag(f.worldX(p.x - bounds.x), -f.worldY(p.y - bounds.y),
            event.modifiers.contains(UiModifier.Alt));
        }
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
      } else {
        if (annotations != null && config.dragEnabled) {
          final f = frame(bounds.width, bounds.height);
          annotations.hover(f.worldX(p.x - bounds.x), -f.worldY(p.y - bounds.y));
        }
        final snapFn = config.resolveHoverSnap;
        if (snapFn != null && p.y - bounds.y < bounds.height - footerPx) {
          final f = frame(bounds.width, bounds.height);
          state.hoverReticle = snapFn(f.worldX(p.x - bounds.x), -f.worldY(p.y - bounds.y));
        } else {
          state.hoverReticle = null;
        }
      }
    });

    node.on(UiEventKind.PointerUp, _ -> {
      final v = state.drag;
      final dx = state.dx, dy = state.dy;
      final annotating = state.annotating;
      state.cancel();
      if (annotating) {
        annotations?.release();
        return;
      }
      if (v != null && page.views.contains(v) && (Math.abs(dx) > 0.25 || Math.abs(dy) > 0.25)) {
        config.onMoveViewport(v, dx, dy);
      }
    });

    node.on(UiEventKind.PointerCancel, _ -> cancel());
    node.on(UiEventKind.Blur, _ -> cancel());
    node.on(UiEventKind.KeyDown, event -> {
      if (event.key == UiKey.Escape) {
        final wasDragging = state.drag != null || state.annotating;
        cancel();
        final onEsc = config.onEscape;
        if (onEsc != null) onEsc(wasDragging);
      } else if (event.key == UiKey.Delete || event.key == UiKey.Backspace) {
        if (annotations == null || !config.dragEnabled || state.drag != null || state.annotating) return;
        if (!annotations.remove()) return;
        event.preventDefault();
        event.stopPropagation();
      }
    });

    return node;
  }
}
