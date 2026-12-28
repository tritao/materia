package app.core.editor.viewport;

import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;

/** A modal viewport tool as `ActiveViewportTool` sees it. The tool itself keeps its state; a handle only reads and ends it. */
interface ViewportToolHandle {
  /** Names the tool, not the handle: two handles with one ID stand for the same tool. */
  public function id():String;
  public function isActive():Bool;

  /** Put the tool away, keeping its work when `commit` is set. A tool that cannot do so yet may stay active. */
  public function deactivate(commit:Bool):Void;

  /** What the tool shows or asks for now, or null when it has nothing to say. */
  public function statusSummary():Null<String>;
}

/**
 * The one modal tool that has a scene's pointer and keys. Tools of every kit announce themselves here when they start,
 * which puts away the tool that was out before.
 */
class ActiveViewportTool {
  /** The scene slot of the coordinator. */
  public static final KEY = ExtensionKey<ActiveViewportTool>("app.active-viewport-tool",
    raw -> raw as? ActiveViewportTool);

  var held:Null<ViewportToolHandle> = null;

  public function new() {}

  /** The coordinator of `scene`, made when first needed. */
  @:borrowed public static function of(scene:SceneSurface):ActiveViewportTool
    return scene.extensions.getOrCreate(KEY, () -> ActiveViewportTool());

  /** The held tool while it is really active: a tool may also end by itself. */
  function current():Null<ViewportToolHandle> {
    final tool = held;
    return tool != null && tool.isActive() ? tool : null;
  }

  /**
   * Give the scene to `tool`, dropping what another tool had in progress. Call it when the tool starts, just before or
   * after it turns active. A tool that already has the scene is left as it is.
   */
  public function activate(tool:ViewportToolHandle):Void {
    final previous = current();
    held = null;
    if (previous != null && previous.id() != tool.id()) previous.deactivate(false);
    held = tool;
  }

  /** Put the tool away if it is `id`. Returns whether it was. */
  public function deactivateIf(id:String, commit:Bool = false):Bool
    return current()?.id() == id && cancelActive(commit);

  /** Put away whichever tool is out, as `Esc` does. False when none was, which leaves the key to others. */
  public function cancelActive(commit:Bool = false):Bool {
    final tool = current();
    if (tool == null) return false;
    // Released first, so that a tool which ends others on its way out does not come back here.
    held = null;
    tool.deactivate(commit);
    if (held == null && tool.isActive()) held = tool;
    return true;
  }

  public function activeId():Null<String> return current()?.id();

  /** The status text of the tool that is out, or null when none is. */
  public function activeStatus():Null<String> return current()?.statusSummary();
}
