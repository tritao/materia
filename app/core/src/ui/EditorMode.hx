package app.core.ui;

import app.core.ui.EditorWorkspaceLayout.SimulateLayoutOptions;
import app.core.workbench.WorkbenchContribution.RegisteredPanelPlacement;
import haxeon.ui.docking.DockNode;
import haxeon.ui.icons.IconName;
import std.collections.ReadonlyArray;

/** Task-focused presets for the editor's dock layout and command surface. */
class EditorMode {
  public static final Design = EditorMode("design", "Design", IconName.Cube);
  public static final Simulate = EditorMode("simulate", "Simulate", IconName.Radar);

  public static function all():Array<EditorMode> return [Design, Simulate];

  function new(public final id:String, public final label:String, public final icon:IconName) {}

  /** The mode's default layout. `simulate` applies only to Simulate mode. */
  public function layout(placements:ReadonlyArray<RegisteredPanelPlacement>, ?simulate:SimulateLayoutOptions):DockNode
    return this == Simulate ? EditorWorkspaceLayout.buildSimulateLayout(placements, simulate)
      : EditorWorkspaceLayout.buildDefaultLayout(placements);
}
