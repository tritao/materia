package simkit.blueprint.ui;

import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiModifier;

/**
 * Hover, paint bucket and in-context key routing adapter for `BlueprintViewportHandles` plugged into `EditorPerspectiveViewport`
 * via `ViewportInputHandlers`. Returns `false` from `onHover` so underlying scene object hover
 * continues alongside handle/port highlight updates.
 */
class BlueprintViewportInputHandler implements ViewportInputHandler {
  public static inline final ID:String = "simkit.blueprint.handles";

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_HANDLES;

  public function isActive(host:ViewportInputHost):Bool
    return host.activeParameters() is BlueprintViewportHandles;

  static function painting(host:ViewportInputHost):Bool
    return (host.activeParameters() as? BlueprintViewportHandles)?.painting() == true;

  public function blocksParameterDrag(host:ViewportInputHost):Bool return painting(host);

  /** Alt-click is the eyedropper of the paint bucket. */
  public function claimsAltPress(host:ViewportInputHost):Bool return painting(host);

  public function onPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    final bpHandles = host.activeParameters() as? BlueprintViewportHandles;
    if (bpHandles == null || !bpHandles.painting() || event.button != 0 || !host.editingEnabled()) return false;
    _ = bpHandles.paintObject(host.hoveredObjectId(), event.modifiers.contains(UiModifier.Alt));
    host.markInteractionDirty();
    event.preventDefault();
    event.stopPropagation();
    host.requestFrame();
    return true;
  }

  public function onHover(host:ViewportInputHost, localX:Float, localY:Float, inside:Bool):Bool {
    final bpHandles = host.activeParameters() as? BlueprintViewportHandles;
    if (bpHandles == null) return false;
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
    event.preventDefault();
    event.stopPropagation();
    host.requestFrame();
    return true;
  }
}
