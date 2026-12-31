package tests;

import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import materia.process.session.RobotSessionProvider;
import app.Present;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.sim.ui.SensorConfiguration;
import app.EditorApp;
import app.core.editor.ObjectKindProvider;
import app.core.editor.ObjectKindProvider.ObjectKindContributor;
import app.core.editor.ObjectKindProvider.WorkbenchObjectKinds;
import app.core.editor.ObjectKindRegistry;
import app.core.editor.chrome.RibbonBar.RibbonTab;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportParameters;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import app.core.workbench.WorkbenchRegistry;
import app.project.ProjectDocumentSession;
import app.scene.EditorScene;
import materia.machine.sim.ui.ApplicationSimulation;
import app.desktop.BuiltinWorkbenches;
import materia.bim.ui.ArchitectureGeometry;
import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.ArchitectureWorkbenchHooks.ArchitectureProjector;
import materia.bim.ui.BimWorkbench;
import materia.cad.ui.CadHostService.CadHostServices;
import materia.cad.ui.CadWorkbench;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.text.Text;
import materia.human.sim.WorkforceSessionProvider;
import materia.machine.ui.CncWorkbench;
import materia.process.session.AssemblyRobot;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionKey;
import materia.sim.runtime.SessionProvider;
import materia.process.session.SimulatedToolsSessionProvider;
import materia.project.scene.SceneObjectData;
import materia.robot.world.RobotWorld;
import materia.sim.blueprint.ui.AssemblyWorkbench;
import materia.sim.blueprint.ui.BlueprintAssemblyCommands;
import materia.sim.blueprint.ui.BlueprintHostService.BlueprintHostServices;
import materia.machine.sim.runtime.RuntimeSessionProviders;
import materia.sim.ui.SessionProviderCapability.SessionProviderContributor;
import materia.sim.ui.SessionProviderCapability.WorkbenchSessionProviders;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationWorkbench;
import std.collections.ReadonlyArray;
import std.fs.Files;

/** The workbench registry, the built-in workbenches, and the architecture workbenches reached through it. */
class WorkbenchRegistryTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function refused(action:() -> Void):Bool {
    try action() catch (_:Exception) return true;
    return false;
  }

  static function ids(workbenches:ReadonlyArray<Workbench>):String
    return [for (w in workbenches) w.descriptor().id].join(",");

  public static function run():Void {
    final directory = "build/workbench-registry-tests";
    Files.createDirectory(directory).unwrap();
    final editor = EditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();
    simCommandsRegisteredOnFreshHost(editor);
    registration();
    domains();
    collections(editor);
    objectKinds();
    simulation();
    building(editor);
    builtins();
    hostServices(editor);
    commands(editor);
    extensionHooks();
    extensionSlots();
  }

  /** Ensures `onHostInit` runs before workbench commands install so simulation transport commands register. */
  static function simCommandsRegisteredOnFreshHost(editor:EditorApp):Void {
    for (id in ["sim.play", "sim.preview", "sim.step", "sim.reset", "sim.stop", "sim.rebuild"]) {
      check(editor.commands.get(id) != null, 'Fresh EditorApp is missing command: $id');
    }
  }

  static function registration():Void {
    final registry = WorkbenchRegistry();
    for (id in ["c", "a", "b"]) registry.register(PlainWorkbench(id, Cad));
    check(ids(registry.all()) == "c,a,b", "Registration order lost");
    check([for (d in registry.descriptors()) d.title].join(",") == "C,A,B",
      "Descriptors do not follow the workbenches");
    check(refused(() -> registry.register(PlainWorkbench("a", Sketch))), "Duplicate id accepted");
    check(refused(() -> registry.register(PlainWorkbench("", Cad))), "Empty id accepted");
    check(ids(registry.all()) == "c,a,b" && registry.byId("a")?.descriptor()?.domain == Cad,
      "A refused workbench changed the registry");
    check(registry.unregister("a") && !registry.unregister("a") && registry.byId("a") == null, "Unregister failed");
    registry.register(PlainWorkbench("a", Cad));
    check(ids(registry.all()) == "c,b,a", "A workbench registered again keeps its old place");
  }

  static function domains():Void {
    final registry = WorkbenchRegistry();
    registry.register(PlainWorkbench("cad", Cad));
    registry.register(PlainWorkbench("any", All));
    registry.register(PlainWorkbench("arch", Architecture));
    registry.register(PlainWorkbench("asm", Assembly));
    registry.register(PlainWorkbench("sim", Simulation));
    check(ids(registry.forDomain(Cad)) == "cad,any", "Cad documents");
    check(ids(registry.forDomain(Architecture)) == "any,arch", "Architecture documents");
    check(ids(registry.forDomain(Assembly)) == "any,asm", "Assembly documents");
    check(ids(registry.forDomain(Simulation)) == "any,sim", "Simulation documents");
    check(ids(registry.forDomain(Sketch)) == "any", "Sketch documents");
    check(ids(registry.forDomain(All)) == "cad,any,arch,asm,sim", "Every workbench");
    check(registry.activeForDomain(All).length == 0, "Workbenches start inactive here");
    registry.byId("arch")?.setActive(true);
    registry.byId("cad")?.setActive(true);
    check(ids(registry.activeForDomain(All)) == "cad,arch" && ids(registry.activeForDomain(Architecture)) == "arch",
      "Active workbenches");
    registry.byId("arch")?.setActive(false);
    check(ids(registry.activeForDomain(Architecture)) == "", "Deactivated workbench is still active");
  }

  static function collections(host:WorkbenchHost):Void {
    final registry = WorkbenchRegistry();
    final first = FullWorkbench("first", Cad);
    final second = FullWorkbench("second", All);
    registry.register(first);
    registry.register(PlainWorkbench("plain", All));
    registry.register(second);
    final cad = WorkbenchContext(Cad);
    check([for (tab in registry.collectRibbonTabs(cad)) tab.id].join(",") == "first,second", "Ribbon tabs");
    check([for (tab in registry.collectRibbonTabs(WorkbenchContext(Sketch))) tab.id].join(",") == "second",
      "A tab of another domain was collected");
    final rows:Array<PropertyDescriptor> = [];
    registry.collectInspectorProperties(cad, "object", rows);
    check([for (row in rows) row.id].join(",") == "first.object,second.object", "Inspector properties");
    check([for (h in registry.collectViewportHandles(cad)) h.key()].join(",") == "first,second", "Viewport handles");
    check(registry.byId("plain")?.ribbonControls(cad)?.length == 0, "Default controls are not empty");

    final commands = CommandRegistry();
    commands.register(Command("editor.own", "Own", () -> {}));
    check(registry.registerCommands(commands, host).join(",") == "first.run,second.run"
      && commands.ids().join(",") == "editor.own,first.run,second.run", "Commands");

    check(WorkbenchSessionProviders.collect(registry).length == 0, "An inactive workbench joined the simulation");
    second.setActive(true);
    final one = WorkbenchSessionProviders.collect(registry);
    check(one.length == 1 && one[0] == second.provider, "Active session provider");
    first.setActive(true);
    final both = WorkbenchSessionProviders.collect(registry);
    check(both.length == 2 && both[0] == first.provider && both[1] == second.provider, "Session provider order");
    first.setActive(false);
    check([for (kind in WorkbenchObjectKinds.collect(registry)) kind.id()].join(",") == "rectangle,rectangle",
      "Object kinds depend on the active state");
  }

  static function objectKinds():Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    final count = session.objectKinds.all().length;
    session.objectKinds.contribute([session.objectKinds.require("rectangle")]);
    check(refused(() -> session.objectKinds.contribute([StubKind("stub-kind"), StubKind("rectangle")]))
      && session.objectKinds.all().length == count, "A workbench replaced one of the editor's kinds");

    // Every building has workbenches of its own, and the first one's kind serves them all within the session.
    session.newBuilding("House");
    final firstState = session.extensions.get(ArchitectureSession.DOC_KEY) ?? throw Exception("No building session");
    final first = StubArchitectureWorkbench(firstState);
    firstState.registerWorkbench(first);
    check(session.objectKinds.find("stub-kind") == first.kind
      && session.scene.objectKinds.find("stub-kind") == first.kind,
      "The building's kind is unknown to the editor");
    session.newBuilding("House");
    final secondState = session.extensions.get(ArchitectureSession.DOC_KEY) ?? throw Exception("No building session");
    secondState.registerWorkbench(StubArchitectureWorkbench(secondState));
    check(session.objectKinds.find("stub-kind") == first.kind && session.objectKinds.all().length == count + 1,
      "A second building added the kind again");

    // A separate session does not inherit dynamic kinds registered on another session.
    final isolated = ProjectDocumentSession(false);
    defer isolated.dispose();
    check(isolated.objectKinds.find("stub-kind") == null,
      "Dynamic object kind leaked across independent sessions");
  }

  /** The editor builds a simulation with the providers of the open document's active workbenches. */
  static function simulation():Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    final bench = FullWorkbench("bench", All);
    final recorder = RecordingProvider();
    bench.provider = recorder;
    session.workbenches().register(bench);
    final worker = session.objectKinds.require("human-worker").createDefaultRecord("worker");
    final scene = EditorScene([worker]);
    defer scene.dispose();
    final simulation = ApplicationSimulation(RobotWorld(), plugins: BuiltinWorkbenches.defaultBundle());
    defer simulation.dispose();
    _ = simulation.rebuild(SensorConfiguration.of(session), scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)));
    check(recorder.phases == "", "An inactive workbench joined the simulation");
    bench.setActive(true);
    _ = simulation.rebuild(SensorConfiguration.of(session), scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)));
    check(recorder.phases == "environment,session,", 'The active workbench missed a phase: ${recorder.phases}');
    check(recorder.typedKeysVerified, "Typed SessionKey round-trip or type-mismatch guard failed");
  }

  static function building(host:WorkbenchHost):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    final standard = session.workbenches();
    check(session.workbenchContext().documentDomain == Cad && standard.byId("lgs") == null,
      "A scene document has building workbenches");
    session.newBuilding("House");
    final state = session.extensions.get(ArchitectureSession.DOC_KEY) ?? throw Exception("No building session");
    final registry = session.workbenches();
    final context = session.workbenchContext();
    check(registry == state.workbenches && registry != standard, "The building's workbenches are not the document's");
    check(context.documentDomain == Architecture && context.scene == session.scene
      && context.documentOwner == state, "Building context");
    check(ids(registry.forDomain(Architecture)) == "bim,lgs", "Building workbenches");

    final lgs = registry.byId("lgs") ?? throw Exception("LGS is not registered");
    check(lgs.descriptor().title == "LGS" && lgs.descriptor().domain == Architecture
      && !lgs.descriptor().defaultEnabled,
      "LGS descriptor");
    final commands = CommandRegistry();
    lgs.registerCommands(commands, host);
    final named = commands.ids();
    check(named.contains("lgs.toggle") && named.contains("lgs.view-steel")
      && named.join(",") == lgs.descriptor().commandIds.join(","), "LGS commands are not those it names");
    check(commands.execute("lgs.toggle") && lgs.active() && commands.execute("lgs.toggle") && !lgs.active(),
      "The LGS command does not turn it on and off");
    check(!commands.execute("lgs.mark-wall"), "A wall was marked with none selected");
    check(registry.collectRibbonTabs(context).length == 1, "The inactive LGS tab is missing");
    lgs.setActive(false);
    check(!lgs.active(), "Turning off an inactive workbench toggled it");
    lgs.setActive(true);
    lgs.setActive(true);
    check(lgs.active() && ids(registry.activeForDomain(Architecture)) == "bim,lgs", "LGS did not turn on");
    check(lgs.ribbonControls(context).length > 0, "Active LGS has no controls");
    final handles = registry.collectViewportHandles(context);
    check(handles.length == 1, "LGS handles");
    for (tool in handles) tool.dispose();
    lgs.setActive(false);
    check(!lgs.active(), "LGS did not turn off");

    final stub = StubArchitectureWorkbench(state);
    state.registerWorkbench(stub);
    check(refused(() -> state.registerWorkbench(StubArchitectureWorkbench(state))), "Duplicate building workbench");
    check(ids(registry.forDomain(Architecture)) == "bim,lgs,stub", "The stub is not a workbench");
    final bench = registry.byId("stub") ?? throw Exception("Missing stub");
    check(bench == stub, "The stub was wrapped unnecessarily");
    final tabs = registry.collectRibbonTabs(context);
    check(tabs.length == 2 && tabs[1].id == "stub-tab", "Stub tab");
    check(bench.ribbonControls(context).length == 1, "Stub controls");
    check(bench.viewportHandles(context)?.key() == "stub", "Stub handles");
    final rows:Array<PropertyDescriptor> = [];
    bench.inspectorProperties(context, "wall", rows);
    check(rows.length == 1 && rows[0].id == "stub.wall", "Stub properties");
    bench.setActive(true);
    check(stub.enabled && bench.active(), "Stub toggle");
    final providers = WorkbenchSessionProviders.collect(registry);
    check(providers[providers.length - 1] == stub.provider, "Stub session provider");
    check(bench.descriptor().commandIds.join(",") == "stub.run", "Stub commands");
    check(state.refreshView() && stub.projections == 1, "The scene projection skipped the workbench");
    check(registry.unregister("stub") && state.refreshView() && stub.projections == 1,
      "An unregistered workbench still projects");

    final elsewhere = WorkbenchContext(Architecture, session.scene);
    final none:Array<PropertyDescriptor> = [];
    bench.inspectorProperties(elsewhere, "wall", none);
    check(bench.ribbonTabs(elsewhere).length == 0 && bench.ribbonControls(elsewhere).length == 0
      && bench.viewportHandles(elsewhere) == null && none.length == 0, "A workbench served another document");

    session.newDocument();
    check(session.workbenches() == standard && session.workbenchContext().documentDomain == Cad,
      "The building's workbenches outlived it");
  }

  static function builtins():Void {
    final registry = BuiltinWorkbenches.standard();
    check(ids(registry.all()) == "cad,sketch,assembly,cnc,simulation,bim"
      && ids(BuiltinWorkbenches.standard().all()) == ids(registry.all()), "Built-in workbenches");
    check(refused(() -> BuiltinWorkbenches.registerDefaults(registry)) && registry.all().length == 6,
      "A built-in workbench was registered twice");
    for (domain => expected in [
      Cad => "cad,cnc,simulation",
      Sketch => "sketch",
      Assembly => "assembly,cnc,simulation",
      Machining => "cnc",
      Simulation => "simulation",
      Architecture => "bim"
    ]) {
      check(ids(registry.forDomain(domain)) == expected, 'Built-in workbenches for $domain');
    }
    // Paint material is layered by Assembly over CAD so `B` answers for both open parts and assemblies.
    final shared = [BlueprintAssemblyCommands.PAINT_BUCKET];
    final named = Map<String, String>();
    for (about in registry.descriptors()) {
      for (id in about.commandIds) {
        check(!named.exists(id) || shared.contains(id),
          'Command $id is in the workbenches ${named.get(id)} and ${about.id}');
        named.set(id, about.id);
      }
    }

    final kinds = [for (kind in WorkbenchObjectKinds.collect(registry)) kind];
    check([for (kind in kinds) kind.id()].join(",")
      == "cad-part,cad-plate,cad-bracket,cad-step,cad-preview,cad-extrusion-library,stock-simulation,human-worker",
      'Built-in object kinds: ${[for (kind in kinds) kind.id()]}');
    final objectKinds = BuiltinWorkbenches.defaultBundle().createObjectKinds(registry);
    for (kind in kinds) check(objectKinds.find(kind.id()) == kind, 'A second ${kind.id()} kind');
    // Every kind the user can add belongs to a workbench but the plain rectangle, and so does its command.
    for (kind in objectKinds.all()) {
      if (kind.addCommand() != "" && kind.id() != "rectangle")
        check(kinds.contains(kind) && named.exists(kind.addCommand()), 'No workbench has the kind ${kind.id()}');
    }

    final providers = WorkbenchSessionProviders.collect(registry);
    check([for (provider in providers) provider.id()].join(",")
      == "sheet-stocks,cnc,press-brake,print,wire-cutting,machine-program,machine-digital-program,"
      + "hobbing,enclosure-guard,robot-motions,tools,missions,laser-profiles,workforce",
      'Built-in session providers: ${[for (provider in providers) provider.id()]}');
    check(WorkbenchSessionProviders.collect(registry)[0] == providers[0], "The providers are made anew at each start");
    registry.byId("cnc")?.setActive(false);
    check([for (provider in WorkbenchSessionProviders.collect(registry)) provider.id()][0] == "robot-motions",
      "An inactive CNC workbench still joins the simulation");
    registry.byId("cnc")?.setActive(true);
    final buildingSession = ProjectDocumentSession(false);
    defer buildingSession.dispose();
    buildingSession.newBuilding("House");
    final buildingState = buildingSession.extensions.get(ArchitectureSession.DOC_KEY)
      ?? throw Exception("No building session");
    check([for (bench in BuiltinWorkbenches.architecture(buildingState)) bench.descriptor().id].join(",") == "lgs",
      "Built-in building workbenches");
    for (bench in registry.all()) {
      final about = bench.descriptor();
      check(about.title != "" && about.description != "" && about.commandIds.length > 0,
        'Incomplete descriptor ${about.id}');
      check(bench.active() == about.defaultEnabled, 'Workbench ${about.id} ignores its default');
    }
  }

  /** The ids in one order, to compare what two places name. */
  static function sorted(ids:Array<String>):String {
    final copy = ids.copy();
    copy.sort((a, b) -> std.Comparison.compare(a, b));
    return copy.join(",");
  }

  /** Each built-in workbench brings the commands it names, and the editor has them for as long as the document is open. */
  static function commands(editor:EditorApp):Void {
    final registry = BuiltinWorkbenches.standard();
    final owners = Map<String, String>();
    for (bench in registry.all()) {
      final about = bench.descriptor();
      final own = CommandRegistry();
      bench.registerCommands(own, editor);
      check(sorted(own.ids()) == sorted(about.commandIds),
        'Workbench ${about.id} names ${sorted(about.commandIds)} but registers ${sorted(own.ids())}');
      for (id in about.commandIds) {
        owners.set(id, about.id);
        check(editor.commands.get(id) != null, 'The editor has no command $id of workbench ${about.id}');
      }
      check(refused(() -> bench.registerCommands(own, editor)), 'Workbench ${about.id} registered its commands twice');
      // Turning a workbench off leaves its commands: a document may hold what they act on.
      bench.setActive(false);
      final inactive = CommandRegistry();
      bench.registerCommands(inactive, editor);
      check(inactive.ids().join(",") == own.ids().join(","), 'Workbench ${about.id} lost commands when turned off');
      bench.setActive(true);
    }
    final prefixes = [
      "sketch." => "sketch",
      "assembly." => "assembly",
      "extrusion." => "assembly",
      "printer." => "cnc",
      "sim." => "simulation"
    ];
    for (id in editor.commands.ids()) {
      for (prefix => bench in prefixes) {
        if (id.startsWith(prefix))
          check(owners.get(id) == bench, 'The $bench workbench does not name $id');
      }
    }
    final shared = CommandRegistry();
    check(sorted(registry.registerCommands(shared, editor)) == sorted([for (id in owners.keys()) id]),
      "The registry registers other commands than its workbenches name");

    // Each document has workbenches of its own: theirs replace those of the one before, and act on what is open now.
    final standard = editor.commands.ids();
    final play = editor.commands.get("sim.play");
    final rebound = Shortcut(UiKey.F9);
    editor.commands.setShortcuts("sim.play", [rebound]);
    editor.session.newBuilding("House");
    editor.documentChanged();
    check(editor.commands.get("lgs.toggle") != null, "An open building has no LGS commands");
    final again = editor.commands.get("sim.play");
    check(again != null && again != play, "The building kept the commands of the document before it");
    check(editor.commands.commandsBoundTo(rebound).join(",") == "sim.play", "The user's shortcut was lost");
    editor.commands.resetShortcuts("sim.play");
    editor.session.newDocument();
    editor.documentChanged();
    check(editor.commands.ids().join(",") == standard.join(","), "The building's commands outlived it");
    final before = editor.scene.records().length;
    check(editor.commands.get("view.toggleProjectVariants") != null
      && editor.commands.get("project.switchVariant") != null,
      "Assembly workbench exposes view.toggleProjectVariants and project.switchVariant commands");
    check(editor.workspace.get("project-variants") != null,
      "DockWorkspaceModel registers project-variants panel descriptor cleanly");
    check(editor.commands.execute("scene.create-worker") && editor.scene.records().length == before + 1,
      "A command does not act on the open document");
    cadCommandsFollowScene(editor);
  }

  /** A new document in the same tab replaces the scene but keeps the commands, which must act on the new one. */
  static function cadCommandsFollowScene(editor:EditorApp):Void {
    final own = CommandRegistry();
    CadWorkbench.create().registerCommands(own, editor);
    final old = editor.scene;
    final oldCount = old.records().length;
    editor.session.newDocument();
    check(editor.scene != old, "A new document kept the scene");
    final count = editor.scene.records().length;
    check(own.execute("scene.create-plate"), "The CAD commands are disabled in a new document");
    check(editor.scene.records().length == count + 1 && old.records().length == oldCount,
      "A CAD command acts on the scene it was registered with");
    editor.documentChanged();
  }

  /** The editor offers its services in typed slots, which a workbench made without contributions reads. */
  static function hostServices(editor:EditorApp):Void {
    final host:WorkbenchHost = editor;
    final slots = host.extensions;
    check(slots.has(HostServices.PANELS) && slots.has(HostServices.PROJECT_BROWSER)
      && slots.has(HostServices.PLAN_TOOL) && slots.has(HostServices.INSPECTOR)
      && slots.get(HostServices.CATALOG) == editor.catalogBrowser, "The editor lacks a shell service");
    check(slots.get(HostServices.VIEWPORT)?.isViewportDragging() == false, "An editor without a window drags");
    check(slots.has(CadHostServices.HOST) && slots.has(BlueprintHostServices.HOST) && slots.has(HostServices.TABS)
      && slots.has(SimulationHostServices.TRANSPORT), "The editor lacks a domain service");
    final machine = slots.get(MachineSimulationServices.HOST)
      ?? throw Exception("The editor lacks a simulation service");
    check(machine.machineSimulation == ApplicationSimulation.of(editor)
      && machine.machineDocument == EditorMachineDocument.of(editor.session)
      && !machine.isGeometryPreviewOpen(), "The simulation service is not the editor's");

    // Without contributions a workbench has its own commands and names no others.
    for (bench in [
      CadWorkbench.create(),
      AssemblyWorkbench.create(),
      CncWorkbench.create(),
      SimulationWorkbench.create(),
      BimWorkbench.create()
    ]) {
      final about = bench.descriptor();
      final own = CommandRegistry();
      bench.registerCommands(own, host);
      check(sorted(own.ids()) == sorted(about.commandIds),
        'Workbench ${about.id} by itself names ${sorted(about.commandIds)} but registers ${sorted(own.ids())}');
    }
    final transport = CommandRegistry();
    SimulationWorkbench.create().registerCommands(transport, host);
    check(transport.get("sim.play") != null && transport.get("scene.create-worker") == null,
      "The simulation workbench does not register its transport by itself");
    final exports = CommandRegistry();
    AssemblyWorkbench.create().registerCommands(exports, host);
    check(exports.get("assembly.export-step") != null && exports.get("extrusion.browse") == null,
      "The assembly workbench does not register its exports by itself");
  }

  static function extensionHooks():Void {
    final withPlugin = BuiltinWorkbenches.defaultBundle().withWorkbench(() -> PlainWorkbench("plugin-bench", All));
    check(withPlugin.createWorkbenches().byId("plugin-bench") != null,
      "Registered plugin workbench factory missing from bundle");
    check(BuiltinWorkbenches.defaultBundle().createWorkbenches().byId("plugin-bench") == null,
      "Custom bundle plugin workbench must not leak into defaultBundle()");

    final opener = StubDocumentOpener();
    final lowPrio = LowPriorityStubOpener();
    final customBundle = BuiltinWorkbenches.defaultBundle()
      .withHxonOpener(opener)
      .withHxonOpener(lowPrio);
    final session = ProjectDocumentSession(false, customBundle);
    defer session.dispose();
    final allOpeners = customBundle.hxonOpeners();
    final customIdx = allOpeners.findIndex(o -> o.id() == "stub-doc");
    final lowIdx = allOpeners.findIndex(o -> o.id() == "stub-doc-low");
    final bldgIdx = allOpeners.findIndex(o -> o.id() == "building");
    check(customIdx >= 0 && lowIdx > customIdx && bldgIdx > lowIdx,
      "Custom HxonDocumentOpeners must precede built-in openers in registration order");
    final parsed = std.document.Document.parse('StubCustom "Demo" {}').unwrap();
    customBundle.openHxon(app.core.project.HxonDocumentOpener.HxonOpenContext(session, null, 'StubCustom "Demo" {}',
      parsed, "StubCustom", null, null, null));
    check(opener.openedRoot == "StubCustom" && lowPrio.openedRoot == "",
      "First registered custom HxonDocumentOpener did not take priority");
    check(BuiltinWorkbenches.defaultBundle().hxonOpeners().findIndex(o -> o.id() == "stub-doc") < 0,
      "Custom bundle opener must not leak into defaultBundle()");

    final workerActions = session.objectKinds.require("human-worker").commandActions(session.scene, "worker");
    check(workerActions.length == 4 && workerActions[0].group == "worker-steps",
      "HumanWorkerKind did not return grouped ObjectKindActions");
  }

  static function extensionSlots():Void {
    final map = ExtensionMap();
    defer map.dispose();
    final nameKey = ExtensionKey<String>("demo.name", raw -> (raw as? ExtensionNameSlot)?.value,
      value -> ExtensionNameSlot(value));
    final countKey = ExtensionKey<Int>("demo.name", raw -> (raw as? WrongTypeSlot)?.value,
      value -> WrongTypeSlot(value));
    final resourceKey = ExtensionKey<TrackedDisposableExtension>("demo.resource",
      raw -> raw as? TrackedDisposableExtension);
    final secondaryKey = ExtensionKey<TrackedDisposableExtension>("demo.secondary",
      raw -> raw as? TrackedDisposableExtension);

    check(map.revision == 0 && !map.has(nameKey) && map.get(nameKey) == null,
      "Empty ExtensionMap should report revision 0 and absent slots");

    // Round-trip set/get/has and same-id type-mismatch guard.
    map.set(nameKey, "alpha");
    check(map.revision == 1 && map.has(nameKey) && map.get(nameKey) == "alpha",
      "ExtensionMap set/get/has round-trip failed");
    check(!map.has(countKey) && map.get(countKey) == null,
      "ExtensionMap leaked value across mismatched key unpackers sharing an id");

    // getOrCreate returns existing value without invoking factory, creates when absent, and does NOT bump revision.
    var createdCount = 0;
    final log:Array<String> = [];
    final revBeforeGetOrCreate = map.revision;
    final first = map.getOrCreate(resourceKey, () -> {
      createdCount++;
      return TrackedDisposableExtension("first", log);
    });
    final cached = map.getOrCreate(resourceKey, () -> {
      createdCount++;
      return TrackedDisposableExtension("unexpected", log);
    });
    check(createdCount == 1 && cached == first && map.has(resourceKey) && map.revision == revBeforeGetOrCreate,
      "ExtensionMap.getOrCreate should create once, reuse existing value, and not bump revision");

    // Setting the exact same instance must not dispose it or bump revision.
    final revBeforeSame = map.revision;
    map.set(resourceKey, first);
    check(first.disposed == 0 && map.revision == revBeforeSame,
      "ExtensionMap.set with identical instance should not dispose or invalidate");

    // Overwriting with a new instance disposes the previous Disposable and bumps revision.
    final second = TrackedDisposableExtension("second", log);
    map.set(resourceKey, second);
    check(first.disposed == 1 && second.disposed == 0 && map.get(resourceKey) == second
      && map.revision == revBeforeSame + 1, "ExtensionMap overwrite did not dispose previous Disposable");

    // Setting null removes the slot and disposes the previous Disposable.
    map.set(resourceKey, null);
    check(second.disposed == 1 && !map.has(resourceKey) && map.get(resourceKey) == null,
      "ExtensionMap.set(key, null) did not remove and dispose previous value");

    // remove() returns false when absent, true and disposes when present.
    check(!map.remove(resourceKey), "ExtensionMap.remove on absent key should return false");
    final third = TrackedDisposableExtension("third", log);
    map.set(resourceKey, third);
    check(map.remove(resourceKey) && third.disposed == 1 && !map.has(resourceKey),
      "ExtensionMap.remove did not dispose stored Disposable");

    // clear() disposes all Disposables in reverse insertion order and bumps revision.
    log.truncate(0);
    final a = TrackedDisposableExtension("a", log);
    final b = TrackedDisposableExtension("b", log);
    map.set(resourceKey, a);
    map.set(secondaryKey, b);
    final revBeforeClear = map.revision;
    map.clear();
    check(a.disposed == 1 && b.disposed == 1 && log.join(",") == "b,a"
      && !map.has(resourceKey) && !map.has(secondaryKey) && map.revision == revBeforeClear + 1,
      'ExtensionMap.clear disposal order or invalidation failed: ${log.join(",")}');

    // ProjectDocumentSession.extensions clears and disposes on newDocument(), and disposes on dispose().
    final session = ProjectDocumentSession(false);
    final sessionSurface:DocumentSessionSurface = session;
    final sessionExt1 = TrackedDisposableExtension("session-1", log);
    sessionSurface.extensions.set(resourceKey, sessionExt1);
    check(session.extensions.get(resourceKey) == sessionExt1,
      "DocumentSessionSurface.extensions did not expose session extension");
    session.newDocument();
    check(sessionExt1.disposed == 1 && !session.extensions.has(resourceKey),
      "ProjectDocumentSession.newDocument() did not clear and dispose extensions");
    final sessionExt2 = TrackedDisposableExtension("session-2", log);
    session.extensions.set(resourceKey, sessionExt2);
    session.dispose();
    check(sessionExt2.disposed == 1 && !session.extensions.has(resourceKey),
      "ProjectDocumentSession.dispose() did not dispose extensions");

    // EditorScene.extensions disposes on EditorScene.dispose().
    final scene = EditorScene([]);
    final sceneSurface:SceneSurface = scene;
    final sceneExt = TrackedDisposableExtension("scene-1", log);
    sceneSurface.extensions.set(resourceKey, sceneExt);
    check(scene.extensions.get(resourceKey) == sceneExt,
      "SceneSurface.extensions did not expose scene extension");
    scene.dispose();
    check(sceneExt.disposed == 1 && !scene.extensions.has(resourceKey),
      "EditorScene.dispose() did not dispose extensions");

    // WorkbenchHost.extensions disposes on EditorApp.dispose(), and notifyDocumentChanged dispatches.
    final hostEditor = EditorApp(null, "build/workbench-registry-test/host-extensions.json");
    final hostSurface:WorkbenchHost = hostEditor;
    final hostExt = TrackedDisposableExtension("host-1", log);
    hostSurface.extensions.set(resourceKey, hostExt);
    check(hostEditor.extensions.get(resourceKey) == hostExt,
      "WorkbenchHost.extensions did not expose host extension");
    var documentChanges = 0;
    final docRegistry = WorkbenchRegistry();
    docRegistry.register(DeclaredWorkbench(WorkbenchDescriptor("doc-hook", "Doc Hook", Cad, "", true, []),
      (_, _) -> {}, {onDocumentChanged: notified -> {
        if (notified == hostSurface) documentChanges++;
      }
    }));
    docRegistry.notifyDocumentChanged(hostSurface);
    check(documentChanges == 1, "WorkbenchRegistry.notifyDocumentChanged did not invoke onDocumentChanged");
    hostEditor.dispose();
    check(hostExt.disposed == 1 && !hostEditor.extensions.has(resourceKey),
      "EditorApp.dispose() did not dispose host extensions");
  }
}

/** Implements only what a workbench must. */
private class PlainWorkbench implements Workbench {
  final description:WorkbenchDescriptor;
  var enabled = false;

  public function new(id:String, domain:WorkbenchDomain)
    description = WorkbenchDescriptor(id, id.toUpperCase(), domain, "", false, []);

  public function descriptor():WorkbenchDescriptor return description;
  public function active():Bool return enabled;
  public function setActive(enabled:Bool):Void this.enabled = enabled;
}

/** Contributes through every hook. */
private class FullWorkbench implements Workbench implements ObjectKindContributor implements SessionProviderContributor {
  public var provider:SessionProvider = SimulatedToolsSessionProvider();
  var enabled = false;

  public function new(final id:String, final domain:WorkbenchDomain) {}

  public function descriptor():WorkbenchDescriptor
    return WorkbenchDescriptor(id, id, domain, "", false, [id + ".run"]);
  public function active():Bool return enabled;
  public function setActive(enabled:Bool):Void this.enabled = enabled;
  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void
    commands.register(Command(id + ".run", id, () -> {}));
  public function ribbonTabs(context:WorkbenchContext):Array<RibbonTab> return [{id: id, label: id, groups: []}];
  public function inspectorProperties(context:WorkbenchContext, selectedId:String,
      rows:Array<PropertyDescriptor>):Void rows.push(StubHandles.reading(id + "." + selectedId));
  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters> return StubHandles(id);
  public function sessionProviders():ReadonlyArray<SessionProvider> return [provider];
  public function objectKindProviders():Array<ObjectKindProvider> return [ObjectKindRegistry.rectangle()];
}

private class StubArchitectureWorkbench implements Workbench implements ArchitectureProjector implements ObjectKindContributor implements SessionProviderContributor {
  final description:WorkbenchDescriptor;
  public var enabled = false;
  public var projections = 0;
  public final provider = RecordingProvider();
  public final kind = StubKind("stub-kind");

  public function new(final owner:ArchitectureSession) {
    description = WorkbenchDescriptor("stub", "Stub", Architecture, "Stub tools for building documents", false,
      ["stub.run"]);
  }

  public function descriptor():WorkbenchDescriptor return description;
  public function active():Bool return enabled;
  public function setActive(next:Bool):Void enabled = next;

  public function registerCommands(commands:CommandRegistry, _host:WorkbenchHost):Void
    commands.register(Command("stub.run", "Run the stub", () -> {}));

  public function ribbonTabs(context:WorkbenchContext):Array<RibbonTab>
    return context.scene == null || context.documentOwner != owner ? [] : [{
      id: "stub-tab",
      label: "Stub",
      groups: []
    }];

  public function ribbonControls(context:WorkbenchContext):Array<Array<Keyed>>
    return context.scene == null || context.documentOwner != owner ? [] : [[Keyed("stub", Text("Stub"))]];

  public function inspectorProperties(context:WorkbenchContext, selected:String, rows:Array<PropertyDescriptor>):Void {
    if (context.documentOwner == owner) rows.push(StubHandles.reading("stub." + selected));
  }

  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters>
    return context.scene == null || context.documentOwner != owner ? null : StubHandles("stub");

  public function projectArchitecture(_geometry:ArchitectureGeometry, _records:Array<SceneObjectData>):Void
    projections++;

  public function sessionProviders():ReadonlyArray<SessionProvider> return [provider];
  public function objectKindProviders():Array<ObjectKindProvider> return [kind];
}

private final class ExtensionNameSlot {
  public function new(public final value:String) {}
}

private final class TrackedDisposableExtension implements std.Disposable {
  public var disposed:Int = 0;

  public function new(public final label:String, final log:Array<String>) {}

  public function dispose():Void {
    disposed++;
    log.push(label);
  }
}

private final class RecordedTagsSlot {
  public final value:Array<String>;

  public function new(value:Array<String>) this.value = value;
}

private final class WrongTypeSlot {
  public final value:Int;

  public function new(value:Int) this.value = value;
}

/** Writes down the phases it is asked in, and verifies typed `SessionKey` round-trips on `SessionBuild`. */
private class RecordingProvider implements RobotSessionProvider {
  static final TAGS = SessionKey<Array<String>>("recorder.tags", raw -> (raw as? RecordedTagsSlot)?.value,
    value -> RecordedTagsSlot(value));
  static final WRONG_TYPE = SessionKey<Int>("recorder.tags", raw -> (raw as? WrongTypeSlot)?.value,
    value -> WrongTypeSlot(value));
  public var phases = "";
  public var typedKeysVerified = false;

  public function new() {}
  public function id():String return "recorder";
  public function channels(build:SessionBuild, controller:SessionController):Void phases += "channels,";
  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void
    phases += "controller,";
  public function environmentBuilt(build:SessionBuild):Void {
    phases += "environment,";
    build.put(TAGS, ["env"]);
  }
  public function sessionBuilt(build:SessionBuild):Void {
    phases += "session,";
    final tags = build.get(TAGS);
    final wrong = build.get(WRONG_TYPE);
    final workforce = build.get(WorkforceSessionProvider.INPUT);
    final attached = build.get(RuntimeSessionProviders.ATTACHED_CONTRIBUTORS);
    typedKeysVerified = tags != null && tags.length == 1 && tags[0] == "env" && wrong == null
      && workforce != null && attached != null;
  }
}

private class StubKind implements ObjectKindProvider {
  final kind:String;

  public function new(kind:String) this.kind = kind;
  public function id():String return kind;
  public function addSection():String return "";
  public function addLabel():String return kind;
  public function addCommand():String return "";
  public function createDefaultRecord(id:String):SceneObjectData throw Exception("A stub has no records");
  public function properties(scene:SceneSurface, id:String, prefix:String):Array<PropertyDescriptor> return [];
  public function commands(scene:SceneSurface, id:String):Array<String> return [];
  public function isCad():Bool return false;
  public function supportsFaceHover():Bool return false;
  public function supportsEdgeHover():Bool return false;
  public function hasGeneratedGeometry():Bool return false;
  public function supportsSketchEdit():Bool return false;
  public function isPrimitive():Bool return false;
}

private class StubHandles implements ViewportParameters implements std.Disposable {
  final name:String;

  /** A read-only inspector row. */
  public static function reading(id:String):PropertyDescriptor
    return PropertyDescriptor(id, id, PropertyType.Text, () -> PropertyValue.Text(id), (_, _) -> {});

  public function new(name:String) this.name = name;
  public function key():String return name;
  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {}
  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool return false;
  public function move(dx:Float, dy:Float):Void {}
  public function finish(commit:Bool):Void {}
  public function dispose():Void {}
}

private class StubDocumentOpener implements app.core.project.HxonDocumentOpener {
  public var openedRoot:String = "";
  public function new() {}
  public function id():String return "stub-doc";
  public function matches(context:app.core.project.HxonDocumentOpener.HxonOpenContext):Bool
    return context.rootKind == "StubCustom";
  public function open(context:app.core.project.HxonDocumentOpener.HxonOpenContext):Void
    openedRoot = context.rootKind;
}

private class LowPriorityStubOpener implements app.core.project.HxonDocumentOpener {
  public var openedRoot:String = "";
  public function new() {}
  public function id():String return "stub-doc-low";
  public function matches(context:app.core.project.HxonDocumentOpener.HxonOpenContext):Bool
    return context.rootKind == "StubCustom";
  public function open(context:app.core.project.HxonDocumentOpener.HxonOpenContext):Void
    openedRoot = context.rootKind;
}
