package simkit.blueprint.ui;

import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import haxeon.ui.core.UiEvent;

/**
 * Hover and in-context key routing adapter for `BlueprintViewportHandles` plugged into `EditorPerspectiveViewport`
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
