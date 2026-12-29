package materia.bim.ui;

import app.core.ui.EditorWorkspaceLayout;
import haxeon.ui.docking.DockNode;
import haxeon.ui.docking.DockWorkspaceModel;

/** The drawing panels of a building document, the 2D plan and its code, which open to the left of the 3D view. */
class BimWorkspaceLayout {
  public static function syncDrawingPanels(workspace:DockWorkspaceModel, enabled:Bool):Void {
    if (!enabled) {
      workspace.close("floor-plan");
      workspace.close("hxon-source");
      return;
    }
    if (!workspace.isOpen("floor-plan")) workspace.setRoot(withPlan(workspace.root));
  }

  /** Split only the existing perspective group. Removing the plan recovers the user's layout. */
  public static function withPlan(node:DockNode):DockNode {
    if (node.contains("floor-plan")) return node;
    // Reopening the plan must leave a previously undocked Code panel in place.
    final drawing = node.contains("hxon-source") ? DockNode.Panel("floor-plan")
      : DockNode.Tabs(["floor-plan", "hxon-source"], "floor-plan");
    return EditorWorkspaceLayout.splitBesidePanel(node, "perspective", drawing);
  }
}
