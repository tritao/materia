import app.core.ui.EditorDockWorkspace;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.EditorWorkspaceLayout.SimulateLayoutOptions;
import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.RegisteredPanelPlacement;
import haxeon.ui.docking.DockNode;
import haxeon.ui.docking.DockNode.DockDropZone;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockNode.DockSplitAxis;
import haxeon.ui.docking.DockWorkspaceModel;
import std.collections.ReadonlyArray;

/** The layouts with panels that only extensions know. `PLACEMENTS` lists them out of order: the orders decide. */
class EditorWorkspaceLayoutTests {
  public static final PLACEMENTS:ReadonlyArray<RegisteredPanelPlacement> = [
    RegisteredPanelPlacement("cnc", PanelDockPlacement(simulateOrder: 30, showNeighbours: ["mission", "inspector"],
      menuCommandName: "cnc", menuOrder: 80)),
    RegisteredPanelPlacement("cutting-plan", PanelDockPlacement(showNeighbours: ["inspector"],
      menuCommandName: "cutting-plan", menuOrder: 50)),
    RegisteredPanelPlacement("machine-control", PanelDockPlacement(defaultRegion: DockRegion.Right, defaultOrder: 10,
      simulateOrder: 40, showNeighbours: ["inspector"], menuCommandName: "machine", menuOrder: 70)),
    RegisteredPanelPlacement("sensors", PanelDockPlacement(defaultRegion: DockRegion.Left, defaultOrder: 20,
      simulateOrder: 20, showNeighbours: ["hierarchy", "inspector"], fallbackEdge: DockDropZone.Left,
      menuCommandName: "sensors", menuOrder: 60)),
    RegisteredPanelPlacement("telemetry", PanelDockPlacement(defaultRegion: DockRegion.Bottom, defaultOrder: 10,
      showNeighbours: ["console"], fallbackEdge: DockDropZone.Bottom, menuCommandName: "telemetry", menuOrder: 100)),
    RegisteredPanelPlacement("mission", PanelDockPlacement(simulateOrder: 10)),
    RegisteredPanelPlacement("bim", PanelDockPlacement(defaultRegion: DockRegion.Left, defaultOrder: 10,
      showNeighbours: ["hierarchy"], fallbackEdge: DockDropZone.Left))
  ];

  public static function run(check:(Bool, String) -> Void):Void {
    defaultLayouts(check);
    simulateLayouts(check);
    equalOrders(check);
    menu(check);
    showing(check);
    coreNeighbours(check);
    besidePanel(check);
  }

  static function defaultLayouts(check:(Bool, String) -> Void):Void {
    function around(left:DockNode, right:DockNode, bottom:DockNode):DockNode
      return DockNode.Split(DockSplitAxis.Horizontal, 0.20, left,
        DockNode.Split(DockSplitAxis.Vertical, 0.76,
        DockNode.Split(DockSplitAxis.Horizontal, 0.725, DockNode.Panel("perspective"), right), bottom));

    final full = EditorWorkspaceLayout.buildDefaultLayout(PLACEMENTS);
    check(full.same(around(DockNode.Tabs(["hierarchy", "bim", "sensors"], "hierarchy"),
      DockNode.Tabs(["inspector", "machine-control"], "inspector"),
      DockNode.Tabs(["console", "telemetry"], "console"))), 'Default layout: $full');
    final bare = EditorWorkspaceLayout.buildDefaultLayout([]);
    check(bare.same(around(DockNode.Panel("hierarchy"), DockNode.Panel("inspector"), DockNode.Panel("console"))),
      'Default layout without extensions: $bare');
  }

  static function simulateLayouts(check:(Bool, String) -> Void):Void {
    function beside(bottom:DockNode, strip:DockNode):DockNode
      return DockNode.Split(DockSplitAxis.Horizontal, 0.74,
        DockNode.Split(DockSplitAxis.Vertical, 0.68, DockNode.Panel("perspective"), bottom), strip);
    final bottom = DockNode.Tabs(["console", "telemetry"], "console");
    final withoutMission = ["sensors", "cnc", "machine-control", "inspector", "hierarchy"];

    final all = EditorWorkspaceLayout.buildSimulateLayout(PLACEMENTS);
    check(all.same(beside(bottom, DockNode.Tabs(["mission"].concat(withoutMission), "mission"))),
      'Simulate layout: $all');
    final machine = EditorWorkspaceLayout.buildSimulateLayout(PLACEMENTS, SimulateLayoutOptions([], "machine-control"));
    check(machine.same(beside(bottom, DockNode.Tabs(["mission"].concat(withoutMission), "machine-control"))),
      'Simulate layout of a machine: $machine');
    final hidden = EditorWorkspaceLayout.buildSimulateLayout(PLACEMENTS, SimulateLayoutOptions(["mission"]));
    check(hidden.same(beside(bottom, DockNode.Tabs(withoutMission, "sensors"))),
      'Simulate layout without missions: $hidden');
    final gone = EditorWorkspaceLayout.buildSimulateLayout(PLACEMENTS, SimulateLayoutOptions(["mission"], "mission"));
    check(gone.same(hidden), "A hidden panel was put in front");

    final bare = EditorWorkspaceLayout.buildSimulateLayout([], SimulateLayoutOptions(["mission"], "machine-control"));
    check(bare.same(beside(DockNode.Panel("console"), DockNode.Tabs(["inspector", "hierarchy"], "inspector"))),
      'Simulate layout without extensions: $bare');

    // A panel in the strip is not also below the view, where the layout would hold it twice.
    final both = EditorWorkspaceLayout.buildSimulateLayout([
      RegisteredPanelPlacement("log", PanelDockPlacement(defaultRegion: DockRegion.Bottom, simulateOrder: 5))
    ]);
    check(both.validate(null) == null && both.panelIds().join(",") == "perspective,console,log,inspector,hierarchy",
      'A bottom panel in the control strip: $both');
  }

  /** Extensions that leave the orders alone, or pick the same ones, follow the order they were composed in. */
  static function equalOrders(check:(Bool, String) -> Void):Void {
    final same = [for (id in ["c", "a", "b"]) RegisteredPanelPlacement(id,
      PanelDockPlacement(defaultRegion: DockRegion.Right, simulateOrder: 1, menuCommandName: id))];
    final right = EditorWorkspaceLayout.buildDefaultLayout(same).subtreeFor("inspector")?.panelIds() ?? [];
    check(right.join(",") == "inspector,c,a,b", 'Equal default orders: ${right.join(",")}');
    final strip = EditorWorkspaceLayout.buildSimulateLayout(same).subtreeFor("inspector")?.panelIds() ?? [];
    check(strip.join(",") == "c,a,b,inspector,hierarchy", 'Equal simulate orders: ${strip.join(",")}');
    final names = EditorWorkspaceLayout.generalPanels(same).map(entry -> entry.name);
    check(names.join(",") == "hierarchy,inspector,console,c,a,b", 'Equal menu orders: ${names.join(",")}');
  }

  static function menu(check:(Bool, String) -> Void):Void {
    function entries(placements:ReadonlyArray<RegisteredPanelPlacement>):String
      return [for (entry in EditorWorkspaceLayout.generalPanels(placements)) entry.name + ":" + entry.panel].join(",");
    // The cutting plan and the CNC panel are in no default layout, so the menu is how every document reaches them.
    check(entries(PLACEMENTS) == "hierarchy:hierarchy,inspector:inspector,cutting-plan:cutting-plan,sensors:sensors,"
      + "machine:machine-control,cnc:cnc,console:console,telemetry:telemetry", 'Panels menu: ${entries(PLACEMENTS)}');
    check(entries([]) == "hierarchy:hierarchy,inspector:inspector,console:console",
      'Panels menu without extensions: ${entries([])}');
    check(EditorWorkspaceLayout.GENERAL_PANELS.length == 3, "Merging the menu changed the editor's own entries");
  }

  /** A workspace with every panel, showing only `layout`. */
  static function showingOnly(layout:DockNode, placements:ReadonlyArray<RegisteredPanelPlacement>):EditorDockWorkspace {
    final workspace = EditorDockWorkspace(placements);
    registerAll(workspace, placements);
    workspace.setRoot(layout);
    return workspace;
  }

  static function registerAll(workspace:DockWorkspaceModel, placements:ReadonlyArray<RegisteredPanelPlacement>):Void {
    for (id in ["hierarchy", "perspective", "inspector", "console", "undeclared"])
      workspace.register(DockPanelDescriptor(id, id));
    for (entry in placements) workspace.register(DockPanelDescriptor(entry.id, entry.id));
  }

  static function showing(check:(Bool, String) -> Void):Void {
    final view = DockNode.Panel("perspective");
    final inspected = DockNode.Split(DockSplitAxis.Horizontal, 0.7, view, DockNode.Panel("inspector"));

    // The workspace brings the placements, so a workbench needs no more than its host's workspace.
    final neighbour = showingOnly(inspected, PLACEMENTS);
    EditorWorkspaceLayout.showPanel(neighbour, "cnc");
    check(neighbour.root.same(DockNode.Split(DockSplitAxis.Horizontal, 0.7, view,
      DockNode.Tabs(["inspector", "cnc"], "cnc"))), 'A panel opens beside an open neighbour: ${neighbour.root}');
    EditorWorkspaceLayout.showPanel(neighbour, "inspector");
    check(neighbour.activePanelId == "inspector" && neighbour.panelIds().length == 3, "An open panel comes forward");

    for (id => expected in [
      "telemetry" => DockNode.Split(DockSplitAxis.Vertical, 0.7, view, DockNode.Panel("telemetry")),
      "sensors" => DockNode.Split(DockSplitAxis.Horizontal, 0.3, DockNode.Panel("sensors"), view),
      "undeclared" => DockNode.Split(DockSplitAxis.Horizontal, 0.7, view, DockNode.Panel("undeclared"))
    ]) {
      final alone = showingOnly(view, PLACEMENTS);
      EditorWorkspaceLayout.showPanel(alone, id);
      check(alone.root.same(expected), 'Without neighbours, $id opens along its edge: ${alone.root}');
    }

    // Placements given by the caller win over those of the workspace.
    final given = showingOnly(inspected, PLACEMENTS);
    EditorWorkspaceLayout.showPanel(given, "cnc", [
      RegisteredPanelPlacement("cnc", PanelDockPlacement(fallbackEdge: DockDropZone.Bottom))
    ]);
    check(given.root.same(DockNode.Split(DockSplitAxis.Horizontal, 0.7,
      DockNode.Split(DockSplitAxis.Vertical, 0.7, view, DockNode.Panel("cnc")), DockNode.Panel("inspector"))),
      'The given placement was ignored: ${given.root}');

    final plain = DockWorkspaceModel();
    registerAll(plain, PLACEMENTS);
    plain.setRoot(view);
    check(EditorWorkspaceLayout.placementsOf(plain).length == 0, "A plain workspace has placements");
    EditorWorkspaceLayout.showPanel(plain, "sensors");
    check(plain.isOpen("sensors"), "A plain workspace cannot show a panel");
  }

  /** The editor's own panels reopen with the extension panels of their group, though it names none of them. */
  static function coreNeighbours(check:(Bool, String) -> Void):Void {
    final view = DockNode.Panel("perspective");
    function reopened(id:String, open:String):Array<String> {
      final workspace = showingOnly(DockNode.Split(DockSplitAxis.Horizontal, 0.5, view, DockNode.Panel(open)),
        PLACEMENTS);
      EditorWorkspaceLayout.showPanel(workspace, id);
      return workspace.root.subtreeFor(id)?.panelIds() ?? [];
    }
    for (pair in [
      ["hierarchy", "bim"],
      ["hierarchy", "sensors"],
      ["hierarchy", "inspector"],
      ["inspector", "machine-control"],
      // Another group's panel, but one that opens beside the inspector.
      ["inspector", "sensors"],
      ["console", "telemetry"]
    ]) {
      check(reopened(pair[0], pair[1]).join(",") == '${pair[1]},${pair[0]}', '${pair[0]} reopens beside ${pair[1]}');
    }
    check(reopened("inspector", "bim").join(",") == "inspector" && reopened("console",
      "sensors").join(",") == "console",
      "A panel of the editor joined a group it does not belong to");
  }

  static function besidePanel(check:(Bool, String) -> Void):Void {
    final pane = DockNode.Tabs(["plan", "code"], "plan");
    final node = DockNode.Split(DockSplitAxis.Horizontal, 0.2, DockNode.Panel("hierarchy"),
      DockNode.Tabs(["perspective", "start"], "start"));
    final split = EditorWorkspaceLayout.splitBesidePanel(node, "perspective", pane);
    check(split.same(DockNode.Split(DockSplitAxis.Horizontal, 0.2, DockNode.Panel("hierarchy"),
      DockNode.Split(DockSplitAxis.Horizontal, 0.5, pane, DockNode.Tabs(["perspective", "start"], "start")))),
      'Only the group of the target is split: $split');
    check(EditorWorkspaceLayout.splitBesidePanel(node, "missing", pane).same(node),
      "A missing target changed the layout");
  }
}
