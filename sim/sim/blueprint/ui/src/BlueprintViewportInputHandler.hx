package materia.sim.blueprint.ui;

import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import materia.cad.ui.ModelessFaceSketchController.FacePointer;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/**
 * Hover, paint bucket, and in-context key and face sketch routing adapter for `BlueprintViewportHandles` plugged into `EditorPerspectiveViewport`
 * via `ViewportInputHandlers`. Returns `false` from `onHover` so underlying scene object hover
 * continues alongside handle/port highlight updates.
 */
class BlueprintViewportInputHandler implements ViewportInputHandler {
  public static inline final ID:String = "materia.sim.blueprint.handles";
  var lastPressTime:Float = -1.0;
  var lastPressX:Float = 0.0;
  var lastPressY:Float = 0.0;
  var dragging:Bool = false;

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_HANDLES;

  public function isActive(host:ViewportInputHost):Bool
    return host.activeParameters() is BlueprintViewportHandles;

  static function painting(host:ViewportInputHost):Bool
    return (host.activeParameters() as? BlueprintViewportHandles)?.painting() == true;

  @:borrowed static function sketch(host:ViewportInputHost):Null<BlueprintInContextSketch>
    return (host.activeParameters() as? BlueprintViewportHandles)?.inContextSketch();

  /** A face sketch takes drags for its own; an unused press still orbits. */
  public function blocksParameterDrag(host:ViewportInputHost):Bool return painting(host) || sketch(host) != null;

  public function blocksContextMenu(host:ViewportInputHost):Bool return sketch(host) != null;

  /** Alt-click is the eyedropper of the paint bucket. */
  public function claimsAltPress(host:ViewportInputHost):Bool return painting(host);

  public function isDragging(_host:ViewportInputHost):Bool return dragging;

  static function pointer(host:ViewportInputHost, event:UiEvent):FacePointer
    return FacePointer(camera: host.camera(),
      x: event.localX,
      y: event.localY,
      width: host.width(),
      height: host.height(),
      shift: event.modifiers.contains(UiModifier.Shift),
      ctrl: event.modifiers.contains(UiModifier.Control),
      grid: host.gridSnapEnabled() ? host.gridStep() : 0.0);

  static function consume(host:ViewportInputHost, event:UiEvent):Void {
    host.markInteractionDirty();
    event.preventDefault();
    event.stopPropagation();
    host.requestFrame();
  }

  public function onPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    final bpHandles = host.activeParameters() as? BlueprintViewportHandles;
    if (bpHandles == null || event.button != 0 || !host.editingEnabled()) return false;
    if (bpHandles.painting()) {
      _ = bpHandles.paintObject(host.hoveredObjectId(), event.modifiers.contains(UiModifier.Alt));
      consume(host, event);
      return true;
    }
    final drawing = bpHandles.inContextSketch();
    if (drawing == null) return false;
    final now = std.time.Clock.unixTime();
    final again = now - lastPressTime <= ViewportInputHandlers.DOUBLE_CLICK_SECONDS
      && Math.abs(event.localX - lastPressX) <= ViewportInputHandlers.DOUBLE_CLICK_PIXELS
      && Math.abs(event.localY - lastPressY) <= ViewportInputHandlers.DOUBLE_CLICK_PIXELS;
    lastPressTime = again ? -1.0 : now;
    lastPressX = event.localX;
    lastPressY = event.localY;
    host.updatePointerLocal(event.localX, event.localY);
    if (!drawing.pointerDown(pointer(host, event), again ? 2 : 1)) return false;
    dragging = true;
    host.capturePointer(ID, event);
    consume(host, event);
    return true;
  }

  public function onPointerMove(host:ViewportInputHost, event:UiEvent):Bool {
    final drawing = sketch(host);
    if (drawing == null) return false;
    host.updatePointerLocal(event.localX, event.localY);
    final used = drawing.pointerMove(pointer(host, event));
    host.markInteractionDirty();
    host.requestFrame();
    return used;
  }

  public function onPointerUp(host:ViewportInputHost, event:UiEvent):Bool {
    dragging = false;
    final drawing = sketch(host);
    if (drawing == null) return false;
    drawing.pointerUp(pointer(host, event), event.kind == UiEventKind.PointerUp);
    host.markInteractionDirty();
    return true;
  }

  public function onCancel(host:ViewportInputHost, _commit:Bool):Bool {
    if (!dragging) return false;
    dragging = false;
    final drawing = sketch(host);
    if (drawing == null) return false;
    _ = drawing.key(UiKey.Escape, UiModifier.empty());
    host.markInteractionDirty();
    return true;
  }

  public function onHover(host:ViewportInputHost, localX:Float, localY:Float, inside:Bool):Bool {
    final bpHandles = host.activeParameters() as? BlueprintViewportHandles;
    if (bpHandles == null) return false;
    // The drawing highlights what is under the pointer itself.
    if (bpHandles.inContextSketch() != null) return inside;
    final beforeKey = bpHandles.key();
    if (inside) {
      _ = bpHandles.hoverAt(host.camera(), host.width(), host.height(), localX, localY);
    } else {
      bpHandles.clearHover();
    }
    if (bpHandles.key() != beforeKey) host.requestFrame();
    return false;
  }

  public function onKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    final bpHandles = host.activeParameters() as? BlueprintViewportHandles;
    if (bpHandles == null || !host.editingEnabled() || !bpHandles.inContextKey(event.key, event.modifiers))
      return false;
    // Escape and Enter can end the drag that holds the pointer.
    if (dragging && (event.key == UiKey.Escape || event.key == UiKey.Enter || event.key == UiKey.KpEnter)) {
      dragging = false;
      host.clearHandlerCapture();
      event.releasePointer();
    }
    consume(host, event);
    return true;
  }
}
