package app.core.editor.viewport;

import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/**
 * `K` switches X-ray. It runs ahead of every modal tool and drag and touches none of them, so what was in progress
 * carries on. Text fields are other nodes and keep the letter.
 */
class ViewportXrayInput implements ViewportInputHandler {
  public static inline final ID:String = "app.viewport-xray";

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_MODAL + 100;

  public function isActive(_host:ViewportInputHost):Bool return true;

  public function onKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    if (event.key != UiKey.K || event.modifiers.contains(UiModifier.Control)
      || event.modifiers.contains(UiModifier.Alt) || event.modifiers.contains(UiModifier.Super)) {
      return false;
    }
    _ = ViewportSectionState.of(host.sceneSurface()).toggleXray();
    host.markInteractionDirty();
    event.preventDefault();
    event.stopPropagation();
    host.requestFrame();
    return true;
  }
}
