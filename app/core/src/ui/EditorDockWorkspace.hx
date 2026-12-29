package app.core.ui;

import app.core.workbench.WorkbenchContribution.RegisteredPanelPlacement;
import haxeon.ui.docking.DockWorkspaceModel;
import std.collections.ReadonlyArray;

/**
 * The editor's dock workspace, which knows where the panels of its workbenches go. `EditorWorkspaceLayout.showPanel`
 * finds them here, so that a workbench can show a panel with nothing but its host's workspace.
 */
class EditorDockWorkspace extends DockWorkspaceModel {
  public function new(public final placements:ReadonlyArray<RegisteredPanelPlacement>) super();
}
