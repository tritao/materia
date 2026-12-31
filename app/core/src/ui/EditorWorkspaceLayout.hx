package app.core.ui;

import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.RegisteredPanelPlacement;
import haxeon.ui.docking.DockNode;
import haxeon.ui.docking.DockNode.DockDropZone;
import haxeon.ui.docking.DockNode.DockSplitAxis;
import haxeon.ui.docking.DockWorkspaceModel;
import std.collections.ReadonlyArray;

/** A panel with an entry in the Panels menu: what its `workspace.show.` command ends in, its id, and its place there. */
struct GeneralPanel {
  public final name:String;
  public final panel:String;
  public final order:Int;
}

/** What the open document changes in the Simulate layout. */
struct SimulateLayoutOptions {
  /** Panels with a place in the layout that the document has no use for. */
  public final hidden:ReadonlyArray<String> = [];
  /** The tab in front of the control strip, or null for the first one. */
  public final activePanel:Null<String> = null;
}

/**
 * The editor's dock layouts. They know the panels of the editor itself, and place those of extensions by the
 * `PanelDockPlacement` each declares.
 */
class EditorWorkspaceLayout {
  /** The editor's own panels that every document has in the Panels menu. Extensions add theirs with `generalPanels`. */
  public static final GENERAL_PANELS:ReadonlyArray<GeneralPanel> = [
    GeneralPanel("hierarchy", "hierarchy", 10),
    GeneralPanel("inspector", "inspector", 20),
    GeneralPanel("console", "console", 90)
  ];

  /** The panels every document has, in menu order. */
  public static function generalPanels(placements:ReadonlyArray<RegisteredPanelPlacement>):Array<GeneralPanel> {
    final all = [for (entry in GENERAL_PANELS) entry];
    for (entry in placements) {
      final name = entry.placement.menuCommandName;
      if (name != null) all.push(GeneralPanel(name, entry.id, entry.placement.menuOrder));
    }
    all.sort((a, b) -> std.Comparison.compare(a.order, b.order));
    return all;
  }

  /** The placements `workspace` was made with; none for a workspace that is not the editor's. */
  public static function placementsOf(workspace:DockWorkspaceModel):ReadonlyArray<RegisteredPanelPlacement>
    return (workspace as? EditorDockWorkspace)?.placements ?? [];

  /**
   * Brings a panel forward. A closed one opens as a tab beside a panel it usually sits with, or along the edge of the
   * 3D view it usually sits at when none of those is open; every other panel stays where it is.
   *
   * @param placements Where the panels of extensions go, by default what `placementsOf` finds.
   */
  public static function showPanel(workspace:DockWorkspaceModel, id:String,
      ?placements:ReadonlyArray<RegisteredPanelPlacement>):Void {
    if (workspace.get(id) == null) return;
    if (workspace.isOpen(id)) {
      workspace.activate(id);
      return;
    }
    final placement = placementOf(id, placements ?? placementsOf(workspace));
    for (neighbour in placement.showNeighbours) {
      if (workspace.isOpen(neighbour)) {
        workspace.open(id, neighbour);
        return;
      }
    }
    workspace.dock(id, "perspective", placement.fallbackEdge);
  }

  /** The editor's own panels sit with whatever extensions put in their group. */
  static function placementOf(id:String, placements:ReadonlyArray<RegisteredPanelPlacement>):PanelDockPlacement
    return switch id {
      case "hierarchy": PanelDockPlacement(showNeighbours: groupOf(id, Left, placements).concat(["inspector"]),
        fallbackEdge: DockDropZone.Left);
      case "inspector": PanelDockPlacement(showNeighbours: groupOf(id, Right, placements));
      case "console": PanelDockPlacement(showNeighbours: groupOf(id, Bottom, placements),
        fallbackEdge: DockDropZone.Bottom);
      default: placements.find(entry -> entry.id == id)?.placement ?? PanelDockPlacement();
    };

  /** The panels of the group in `region`, then those of other groups that name `id`, the editor's panel there. */
  static function groupOf(id:String, region:DockRegion,
      placements:ReadonlyArray<RegisteredPanelPlacement>):Array<String> {
    final group = inRegion(placements, region);
    for (entry in placements) {
      final placement = entry.placement;
      if (placement.defaultRegion != null && placement.defaultRegion != region && placement.showNeighbours.contains(id))
        group.push(entry.id);
    }
    return group;
  }

  /** Hidden dock tabs do not count as inspection, even though they remain open. */
  public static function panelVisible(node:DockNode, id:String):Bool
    return switch node {
      case Empty: false;
      case Panel(panel): panel == id;
      case Tabs(_, active): active == id;
      case Split(_, _, first, second): panelVisible(first, id) || panelVisible(second, id);
    };

  /** Splits only the group that holds `targetId`, with `pane` in its left half. Closing `pane` recovers the layout. */
  public static function splitBesidePanel(node:DockNode, targetId:String, pane:DockNode):DockNode {
    if (!node.contains(targetId)) return node;
    return switch node {
      case Split(axis, ratio, a, b): DockNode.Split(axis, ratio, splitBesidePanel(a, targetId, pane),
        splitBesidePanel(b, targetId, pane));
      default: DockNode.Split(DockSplitAxis.Horizontal, 0.5, pane, node);
    };
  }

  /**
   * Removes panel IDs not registered in the current workspace, collapsing empty splits and single-tab groups
   * so custom extension bundles that omit optional workbenches still produce a valid dock layout.
   */
  public static function pruneUnregistered(node:DockNode, hasPanel:(String) -> Bool):DockNode
    return switch node {
      case Empty:
        DockNode.Empty;
      case Panel(id):
        hasPanel(id) ? node : DockNode.Empty;
      case Tabs(ids, active):
        final kept = ids.filter(hasPanel);
        if (kept.length == 0) DockNode.Empty else if (kept.length == 1) DockNode.Panel(kept[0])
        else DockNode.Tabs(kept, kept.contains(active) ? active : kept[0]);
      case Split(axis, ratio, first, second):
        final left = pruneUnregistered(first, hasPanel);
        final right = pruneUnregistered(second, hasPanel);
        switch [left, right] {
          case [Empty, Empty]: DockNode.Empty;
          case [Empty, _]: right;
          case [_, Empty]: left;
          default: DockNode.Split(axis, ratio, left, right);
        }
    };

  /** Prunes `layout` to only panels registered on `workspace`. */
  public static function layoutForWorkspace(workspace:DockWorkspaceModel, layout:DockNode):DockNode
    return pruneUnregistered(layout, id -> workspace.get(id) != null);

  /**
   * The 3D view with the hierarchy and inspector around it, each in a group with the panels placed there.
   * The Console/Telemetry bottom dock starts closed to maximize canvas height and opens on demand from the status bar
   * or Panels menu.
   */
  public static function buildDefaultLayout(placements:ReadonlyArray<RegisteredPanelPlacement>):DockNode {
    final upper = DockNode.Split(DockSplitAxis.Horizontal,
      0.725,
      DockNode.Panel("perspective"),
      group(["inspector"].concat(inRegion(placements, Right))));
    return DockNode.Split(DockSplitAxis.Horizontal,
      0.20,
      group(["hierarchy"].concat(inRegion(placements, Left))),
      upper);
  }

  /** Simulation focus: a wide viewport with the bottom panels below and a strip of runtime controls beside it. */
  public static function buildSimulateLayout(placements:ReadonlyArray<RegisteredPanelPlacement>,
      ?options:SimulateLayoutOptions):DockNode {
    final chosen = options ?? SimulateLayoutOptions();
    final shown = placements.filter(entry -> !chosen.hidden.contains(entry.id));
    final below = inRegion(shown.filter(entry -> entry.placement.simulateOrder == null), Bottom);
    final main = DockNode.Split(DockSplitAxis.Vertical,
      0.68,
      DockNode.Panel("perspective"),
      group(["console"].concat(below)));
    final strip = inOrder(shown, placement -> placement.simulateOrder).concat(["inspector", "hierarchy"]);
    return DockNode.Split(DockSplitAxis.Horizontal, 0.74, main, group(strip, chosen.activePanel));
  }

  /** The panels that extensions put in `region` of the default layout, in tab order. */
  static function inRegion(placements:ReadonlyArray<RegisteredPanelPlacement>, region:DockRegion):Array<String>
    return inOrder(placements, placement -> placement.defaultRegion == region ? placement.defaultOrder : null);

  /** The panels `order` gives a place, by that place and then as they were registered. */
  static function inOrder(placements:ReadonlyArray<RegisteredPanelPlacement>,
      order:(PanelDockPlacement) -> Null<Int>):Array<String> {
    final placed:Array<{id:String, at:Int}> = [];
    for (entry in placements) {
      final at = order(entry.placement);
      if (at != null) placed.push({id: entry.id, at: at});
    }
    placed.sort((a, b) -> std.Comparison.compare(a.at, b.at));
    return [for (entry in placed) entry.id];
  }

  /** A tab group with `active` in front, or its first panel when `active` is not in it. */
  static function group(ids:Array<String>, ?active:String):DockNode {
    if (ids.length == 1) return DockNode.Panel(ids[0]);
    return DockNode.Tabs(ids, active != null && ids.contains(active) ? active : ids[0]);
  }
}
