package app.core.editor.viewport;

import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiKey;

/**
 * Per-scene modal single-point surface pick tool coordinated through `ActiveViewportTool`.
 * Any workbench can call `begin(...)` to capture the next primary viewport click as `(objectId, [x, y, z])`,
 * with Escape and competing modal tools cancelling cleanly.
 */
class ModalPointPickTool implements ViewportToolHandle {
  public static inline final ID:String = "app.modal-point-pick";
  public static final KEY = ExtensionKey<ModalPointPickTool>(ID, raw -> raw as? ModalPointPickTool);

  var active:Bool = false;
  var prompt:String = "";
  var pick:Null<(String, Array<Float>) -> Bool> = null;
  var onCancel:Null<() -> Void> = null;

  public function new(final coordinator:ActiveViewportTool) {}

  /** Returns the scene's pick tool, creating it on first use. */
  @:borrowed public static function of(scene:SceneSurface):ModalPointPickTool
    return scene.extensions.getOrCreate(KEY, () -> ModalPointPickTool(ActiveViewportTool.of(scene)));

  /** Returns the scene's existing pick tool, or `null` if none has been created yet. */
  @:borrowed public static function existing(scene:SceneSurface):Null<ModalPointPickTool>
    return scene.extensions.get(KEY);

  public function id():String return ID;

  public function isActive():Bool return active;

  public function statusSummary():Null<String> return active && prompt != "" ? prompt : null;

  /**
   * Starts a modal pick session with `prompt`. Any active pick or competing `ActiveViewportTool` is cancelled first.
   * Returning `true` from `pick` completes and closes the session; `false` leaves it active for another click.
   */
  public function begin(prompt:String, escaping pick:(String, Array<Float>) -> Bool,
      escaping cancelled:() -> Void):Void {
    _ = cancel();
    this.prompt = prompt;
    this.pick = pick;
    this.onCancel = cancelled;
    active = true;
    coordinator.activate(this);
  }

  /** Delivers a surface hit to the active pick callback, ending the session when it returns `true`. */
  public function handlePick(objectId:String, point:Array<Float>):Void {
    final handler = pick;
    if (!active || handler == null) return;
    if (handler(objectId, point)) _ = cancel();
  }

  /** Cancels the active pick session, invoking its cancel callback once. Returns whether a pick was active. */
  public function cancel():Bool {
    if (!active) return false;
    final deactivated = coordinator.deactivateIf(ID, false);
    if (!deactivated && active) deactivate(false);
    return true;
  }

  public function deactivate(_commit:Bool):Void {
    if (!active) return;
    active = false;
    prompt = "";
    final cancelled = onCancel;
    pick = null;
    onCancel = null;
    if (cancelled != null) cancelled();
  }
}

/**
 * Generic `ViewportInputHandler` routing primary clicks and Escape to the scene's `ModalPointPickTool`
 * at modal priority (`PRIORITY_MODAL = 300`).
 */
class ModalPointPickInput implements ViewportInputHandler {
  public static inline final ID:String = ModalPointPickTool.ID;

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_MODAL;

  public function isActive(host:ViewportInputHost):Bool
    return ModalPointPickTool.existing(host.sceneSurface())?.isActive() == true;

  public function blocksContextMenu(host:ViewportInputHost):Bool return isActive(host);

  public function blocksParameterDrag(host:ViewportInputHost):Bool return isActive(host);

  public function isDragging(host:ViewportInputHost):Bool return isActive(host);

  public function statusMessage(host:ViewportInputHost):Null<String>
    return ModalPointPickTool.existing(host.sceneSurface())?.statusSummary();

  public function onPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    final tool = ModalPointPickTool.existing(host.sceneSurface());
    if (tool == null || !tool.isActive() || event.button != 0 || !host.editingEnabled()) return false;
    final hit = host.pickSurfacePoint(event.localX, event.localY);
    if (hit == null) return false;
    tool.handlePick(hit.id, [hit.x, hit.y, hit.z]);
    host.markInteractionDirty();
    host.requestFrame();
    event.preventDefault();
    event.stopPropagation();
    return true;
  }

  public function onKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    if (event.key != UiKey.Escape) return false;
    final tool = ModalPointPickTool.existing(host.sceneSurface());
    if (tool == null || !tool.isActive()) return false;
    _ = tool.cancel();
    host.markInteractionDirty();
    host.requestFrame();
    event.preventDefault();
    event.stopPropagation();
    return true;
  }

  public function onCancel(host:ViewportInputHost, _commit:Bool):Bool {
    final tool = ModalPointPickTool.existing(host.sceneSurface());
    if (tool == null || !tool.cancel()) return false;
    host.markInteractionDirty();
    host.requestFrame();
    return true;
  }

  public function onDispose(host:ViewportInputHost):Void {
    _ = ModalPointPickTool.existing(host.sceneSurface())?.cancel();
  }
}
