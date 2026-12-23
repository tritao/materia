package app;

import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.docking.DockNode;
import haxeon.ui.docking.DockNode.DockSplitAxis;

/** Default editor dock layout. */
class EditorWorkspaceLayout {
  public static function syncDrawingPanels(workspace:DockWorkspaceModel, enabled:Bool):Void {
    if (!enabled) {
      workspace.close("floor-plan");
      workspace.close("hxd-source");
      return;
    }
    if (!workspace.isOpen("floor-plan")) workspace.setRoot(withPlan(workspace.root));
  }

  /** Split only the existing perspective group. Removing the plan recovers the user's layout. */
  public static function withPlan(node:DockNode):DockNode {
    if (!node.contains("perspective") || node.contains("floor-plan")) return node;
    // Reopening the plan must leave a previously undocked Code panel in place.
    final drawing = node.contains("hxd-source") ? DockNode.Panel("floor-plan")
      : DockNode.Tabs(["floor-plan", "hxd-source"], "floor-plan");
    return splitPerspective(node, drawing);
  }

  static function splitPerspective(node:DockNode, drawing:DockNode):DockNode {
    if (!node.contains("perspective")) return node;
    return switch node {
      case Split(axis, ratio, a, b): DockNode.Split(axis, ratio, splitPerspective(a, drawing),
        splitPerspective(b, drawing));
      default: DockNode.Split(DockSplitAxis.Horizontal, 0.5, drawing, node);
    };
  }

  public static function defaultLayout():DockNode {
    var upper = DockNode.Split(DockSplitAxis.Horizontal,
      0.725,
      DockNode.Panel("perspective"),
      DockNode.Tabs(["inspector", "machine-control"], "inspector"));
    var main = DockNode.Split(DockSplitAxis.Vertical, 0.76, upper, DockNode.Tabs(["console", "telemetry"], "console"));
    return DockNode.Split(DockSplitAxis.Horizontal,
      0.20,
      DockNode.Tabs(["hierarchy", "bim", "sensors"], "hierarchy"),
      main);
  }

  /** Simulation focus: a wide viewport with telemetry below and runtime controls (sensors, CNC) beside it. */
  public static function simulateLayout(hasMission:Bool = false, hasMachine:Bool = false):DockNode {
    var main = DockNode.Split(DockSplitAxis.Vertical,
      0.68,
      DockNode.Panel("perspective"),
      DockNode.Tabs(["console", "telemetry"], "console"));
    return DockNode.Split(DockSplitAxis.Horizontal,
      0.74,
      main,
      DockNode.Tabs(hasMission ? ["mission", "sensors", "cnc", "machine-control", "inspector", "hierarchy"] : [
        "sensors",
        "cnc",
        "machine-control",
        "inspector",
        "hierarchy"
      ],
      hasMachine ? "machine-control" : hasMission ? "mission" : "sensors"));
  }
}
