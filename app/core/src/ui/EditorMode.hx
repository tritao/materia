package app.core.ui;

import haxeon.ui.docking.DockNode;
import haxeon.ui.icons.IconName;

/** Task-focused presets for the editor's dock layout and command surface. */
class EditorMode {
  public static final Design = EditorMode("design", "Design", IconName.Cube);
  public static final Simulate = EditorMode("simulate", "Simulate", IconName.Radar);

  public static function all():Array<EditorMode> return [Design, Simulate];

  function new(public final id:String, public final label:String, public final icon:IconName) {}

  public function layout():DockNode return this
    == Simulate ? EditorWorkspaceLayout.simulateLayout() : EditorWorkspaceLayout.defaultLayout();
}
