package tests;

import app.core.ui.EditorWorkspaceLayout;
import haxeon.ui.docking.DockNode;
import haxeon.ui.docking.DockNode.DockSplitAxis;

class EditorWorkspaceLayoutTests {
  public static function main():Int {
    final layoutValid = switch (EditorWorkspaceLayout.defaultLayout()) {
      case DockNode.Split(DockSplitAxis.Horizontal,
        leftRatio,
        DockNode.Tabs(left, "hierarchy"),
        DockNode.Split(DockSplitAxis.Vertical,
        upperRatio,
        DockNode.Split(DockSplitAxis.Horizontal,
        centerRatio,
        DockNode.Panel("perspective"),
        DockNode.Tabs(right, "inspector")),
        DockNode.Tabs(bottom, "console"))):
        if (Math.abs(leftRatio - 0.20) > 0.001 || Math.abs((1.0 - leftRatio) * centerRatio - 0.58) > 0.001
          || Math.abs((1.0 - leftRatio) * (1.0 - centerRatio) - 0.22) > 0.001
          || upperRatio < 0.70 || upperRatio > 0.85 || left.join(",") != "hierarchy,bim,sensors"
          || right.join(",") != "inspector,machine-control" || bottom.join(",") != "console,telemetry") 1 else 0;
      default:
        1;
    };
    if (layoutValid != 0) return 1;

    for (hasMission in [false, true]) {
      for (hasMachine in [false, true]) {
        switch (EditorWorkspaceLayout.simulateLayout(hasMission, hasMachine)) {
          case DockNode.Split(DockSplitAxis.Horizontal, _, _, DockNode.Tabs(tabs, active)):
            if (hasMission && tabs[0] != "mission") return 1;
            if (!hasMission && tabs.contains("mission")) return 1;
            if (active != (if (hasMachine) "machine-control" else if (hasMission) "mission" else "sensors")) return 1;
          default:
            return 1;
        }
      }
    }

    // Every document can bring the CNC panel, which also holds the real printer's controls, back after closing it.
    if ([for (entry in EditorWorkspaceLayout.GENERAL_PANELS) if (entry.panel == "cnc") entry].length != 1) return 1;

    // So can every document reach the cutting plan, which no default layout opens.
    if ([for (entry in EditorWorkspaceLayout.GENERAL_PANELS) if (entry.panel == "cutting-plan") entry].length != 1)
      return 1;

    return 0;
  }
}
