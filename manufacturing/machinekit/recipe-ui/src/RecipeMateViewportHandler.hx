package machinekit.recipe.ui;

import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiKey;
import machinekit.recipe.ui.RecipeHostSurface.RecipeViewportSurface;

/**
 * Modal face/cylinder mate picking handler for linked recipe assemblies, plugged into
 * `EditorPerspectiveViewport` via `ViewportInputHandlers`.
 */
class RecipeMateViewportHandler implements ViewportInputHandler {
  public static inline final ID:String = "machinekit.recipe.mate-pick";

  /** Extension slot on `ViewportSurface.extensions` holding a host-provided `RecipeViewportSurface` adapter. */
  public static final SURFACE_KEY:ExtensionKey<RecipeViewportSurface> =
    ExtensionKey("machinekit.recipe.viewport-surface", raw -> raw as? RecipeViewportSurface);

  static final TOOL_KEY:ExtensionKey<MatePickTool> = ExtensionKey("machinekit.recipe.mate-pick-tool",
    raw -> raw as? MatePickTool);

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_MODAL;

  /** Starts picking faces/cylinders with `tool` on `host` until it finishes or is cancelled. */
  public static function begin(host:ViewportInputHost, tool:MatePickTool):Void {
    host.extensions.set(TOOL_KEY, tool);
    host.markInteractionDirty();
    host.requestFrame();
  }

  /** Clears any active mate pick on `host`. */
  public static function clear(host:ViewportInputHost):Void {
    if (host.extensions.remove(TOOL_KEY)) {
      host.markInteractionDirty();
      host.requestFrame();
    }
  }

  /** Returns the active mate pick tool on `host`, or `null` if none or stale. */
  @:borrowed public static function active(host:ViewportInputHost):Null<MatePickTool> {
    final tool = host.extensions.get(TOOL_KEY);
    return tool?.current() == true ? tool : null;
  }

  /** Hands a picked face to the active mate tool; clears it once finished. */
  public static function pickFace(host:ViewportInputHost, sceneId:Null<String>, faceIndex:Int):Void {
    final tool = active(host);
    if (tool == null) return;
    tool.pick(sceneId, faceIndex);
    if (tool.finished) host.extensions.remove(TOOL_KEY);
    host.markInteractionDirty();
    host.requestFrame();
  }

  public function isActive(host:ViewportInputHost):Bool return active(host) != null;

  public function blocksContextMenu(host:ViewportInputHost):Bool return active(host) != null;

  public function blocksParameterDrag(host:ViewportInputHost):Bool return active(host) != null;

  public function isDragging(host:ViewportInputHost):Bool return active(host) != null;

  public function statusMessage(host:ViewportInputHost):Null<String> return active(host)?.message;

  public function onPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    if (event.button != 0 || active(host) == null) return false;
    pickFace(host, host.hoveredObjectId(), host.hoveredFaceIndex());
    event.preventDefault();
    event.stopPropagation();
    return true;
  }

  public function onKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    if (event.key != UiKey.Escape || active(host) == null || host.pointerCaptured()) return false;
    clear(host);
    event.preventDefault();
    event.stopPropagation();
    return true;
  }

  public function onCancel(host:ViewportInputHost, commit:Bool):Bool {
    if (commit || active(host) == null || host.pointerCaptured()) return false;
    clear(host);
    return true;
  }

  public function onDispose(host:ViewportInputHost):Void {
    host.extensions.remove(TOOL_KEY);
  }
}
