import materia.bim.ui.BimWorkspaceLayout;
import haxeon.ui.docking.DockNode;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockNode.DockSplitAxis;
import haxeon.ui.docking.DockWorkspaceModel;
import std.test.Expect;

function workspaceOf(layout:DockNode):DockWorkspaceModel {
  final workspace = DockWorkspaceModel();
  for (id in ["hierarchy", "perspective", "floor-plan", "hxon-source"]) workspace.register(DockPanelDescriptor(id, id));
  workspace.setRoot(layout);
  return workspace;
}

function plain():DockNode return DockNode.Split(DockSplitAxis.Horizontal, 0.2, DockNode.Panel("hierarchy"),
  DockNode.Panel("perspective"));

@:test function drawingPanelsShareThe3DViewsHalf():Void {
  final workspace = workspaceOf(plain());
  BimWorkspaceLayout.syncDrawingPanels(workspace, true);
  final expected = DockNode.Split(DockSplitAxis.Horizontal, 0.2, DockNode.Panel("hierarchy"),
    DockNode.Split(DockSplitAxis.Horizontal, 0.5, DockNode.Tabs(["floor-plan", "hxon-source"], "floor-plan"),
    DockNode.Panel("perspective")));
  Expect.that(workspace.root.same(expected));
  BimWorkspaceLayout.syncDrawingPanels(workspace, true);
  Expect.that(workspace.root.same(expected));
  BimWorkspaceLayout.syncDrawingPanels(workspace, false);
  Expect.that(workspace.root.same(plain()));
}

@:test function reopenedPlanLeavesTheCodePanelInPlace():Void {
  final undocked = DockNode.Split(DockSplitAxis.Vertical, 0.6, plain(), DockNode.Panel("hxon-source"));
  final reopened = BimWorkspaceLayout.withPlan(undocked);
  Expect.that(reopened.panelIds().join(",") == "hierarchy,floor-plan,perspective,hxon-source");
}

@:test function planNeedsThe3DView():Void {
  final node = DockNode.Panel("hierarchy");
  Expect.that(BimWorkspaceLayout.withPlan(node).same(node));
}
