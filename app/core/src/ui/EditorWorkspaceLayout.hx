package app.core.ui;

import haxeon.ui.docking.DockNode;
import haxeon.ui.docking.DockNode.DockDropZone;
import haxeon.ui.docking.DockNode.DockSplitAxis;
import haxeon.ui.docking.DockWorkspaceModel;
import std.collections.ReadonlyArray;

/** Default editor dock layout. */
class EditorWorkspaceLayout {
  /** The panels every document has, in menu order: the name their `workspace.show.` command ends in, and their ID. */
  public static final GENERAL_PANELS:ReadonlyArray<{final name:String, final panel:String}> = [
    {name: "hierarchy", panel: "hierarchy"},
    {name: "inspector", panel: "inspector"},
    {name: "project-variants", panel: "project-variants"},
    {name: "drawing", panel: "drawing"},
    {name: "cutting-plan", panel: "cutting-plan"},
    {name: "sensors", panel: "sensors"},
    {name: "machine", panel: "machine-control"},
    {name: "cnc", panel: "cnc"},
    {name: "console", panel: "console"},
    {name: "telemetry", panel: "telemetry"}
  ];

  /**
   * Brings a general panel forward. A closed one opens as a tab beside a panel it usually sits with, or along the
   * edge of the 3D view it usually sits at when none of those is open; every other panel stays where it is.
   */
  public static function showPanel(workspace:DockWorkspaceModel, id:String):Void {
    if (workspace.isOpen(id)) {
      workspace.activate(id);
      return;
    }
    final neighbours = switch id {
      case "console": ["telemetry"];
      case "telemetry": ["console"];
      case "hierarchy": ["bim", "sensors", "inspector"];
      case "sensors": ["hierarchy", "inspector", "machine-control"];
      case "machine-control" | "cutting-plan": ["inspector", "sensors"];
      case "project-variants": ["inspector", "machine-control", "design-documents"];
      case "drawing": ["perspective"];
      case "cnc": ["mission", "machine-control", "inspector", "sensors"];
      default: ["machine-control", "sensors"];
    };
    for (neighbour in neighbours) {
      if (workspace.isOpen(neighbour)) {
        workspace.open(id, neighbour);
        return;
      }
    }
    final edge = switch id {
      case "console" | "telemetry": DockDropZone.Bottom;
      case "hierarchy" | "sensors": DockDropZone.Left;
      default: DockDropZone.Right;
    };
    workspace.dock(id, "perspective", edge);
  }

  /** Hidden dock tabs do not count as inspection, even though they remain open. */
  public static function panelVisible(node:DockNode, id:String):Bool
    return switch node {
      case Empty: false;
      case Panel(panel): panel == id;
      case Tabs(_, active): active == id;
      case Split(_, _, first, second): panelVisible(first, id) || panelVisible(second, id);
    };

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
    if (!node.contains("perspective") || node.contains("floor-plan")) return node;
    // Reopening the plan must leave a previously undocked Code panel in place.
    final drawing = node.contains("hxon-source") ? DockNode.Panel("floor-plan")
      : DockNode.Tabs(["floor-plan", "hxon-source"], "floor-plan");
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
    final upper = DockNode.Split(DockSplitAxis.Horizontal,
      0.725,
      DockNode.Panel("perspective"),
      DockNode.Tabs(["inspector", "machine-control"], "inspector"));
    final main = DockNode.Split(DockSplitAxis.Vertical, 0.76, upper,
      DockNode.Tabs(["console", "telemetry"], "console"));
    return DockNode.Split(DockSplitAxis.Horizontal,
      0.20,
      DockNode.Tabs(["hierarchy", "bim", "sensors"], "hierarchy"),
      main);
  }

  /** Simulation focus: a wide viewport with telemetry below and runtime controls (sensors, CNC) beside it. */
  public static function simulateLayout(hasMission:Bool = false, hasMachine:Bool = false):DockNode {
    final main = DockNode.Split(DockSplitAxis.Vertical,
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
      if (hasMachine) "machine-control" else if (hasMission) "mission" else "sensors"));
  }
}
