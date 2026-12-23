package tests;

import app.ArchitectureGeometry;
import app.ArchitectureSession;
import app.ArchitectureWorkbench;
import app.EditorScene;
import app.Main.ReferenceEditorApp;
import app.PerspectiveCamera;
import app.ProjectDocumentSession;
import app.SceneFileDialogs;
import app.SceneObjectData;
import app.ViewportParameters;
import app.editor.ObjectKindProvider;
import app.editor.ObjectKindRegistry;
import app.editor.RibbonBar.RibbonTab;
import app.workbench.ArchitectureWorkbenchAdapter;
import app.workbench.BuiltinWorkbenches;
import app.workbench.Workbench;
import app.workbench.Workbench.WorkbenchContext;
import app.workbench.WorkbenchDescriptor;
import app.workbench.WorkbenchDescriptor.WorkbenchDomain;
import app.workbench.WorkbenchRegistry;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.text.Text;
import processkit.session.SessionProvider;
import processkit.session.SimulatedToolsSessionProvider;
import std.fs.Files;

/** The workbench registry, the built-in workbenches, and the architecture workbenches reached through it. */
class WorkbenchRegistryTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function refused(action:Void->Void):Bool {
    try action() catch (_:Exception) return true;
    return false;
  }

  static function ids(workbenches:Array<Workbench>):String
    return [for (w in workbenches) w.descriptor().id].join(",");

  public static function run():Void {
    registration();
    domains();
    collections();
    building();
    builtins();
  }

  static function registration():Void {
    final registry = new WorkbenchRegistry();
    for (id in ["c", "a", "b"]) registry.register(new PlainWorkbench(id, Cad));
    check(ids(registry.all()) == "c,a,b", "Registration order lost");
    check([for (d in registry.descriptors()) d.title].join(",") == "C,A,B",
      "Descriptors do not follow the workbenches");
    check(refused(() -> registry.register(new PlainWorkbench("a", Sketch))), "Duplicate id accepted");
    check(refused(() -> registry.register(new PlainWorkbench("", Cad))), "Empty id accepted");
    check(ids(registry.all()) == "c,a,b" && registry.byId("a")?.descriptor()?.domain == Cad,
      "A refused workbench changed the registry");
    registry.all().truncate(0);
    check(registry.all().length == 3, "all() exposes the registry's own list");
    check(registry.unregister("a") && !registry.unregister("a") && registry.byId("a") == null, "Unregister failed");
    registry.register(new PlainWorkbench("a", Cad));
    check(ids(registry.all()) == "c,b,a", "A workbench registered again keeps its old place");
  }

  static function domains():Void {
    final registry = new WorkbenchRegistry();
    registry.register(new PlainWorkbench("cad", Cad));
    registry.register(new PlainWorkbench("any", All));
    registry.register(new PlainWorkbench("arch", Architecture));
    registry.register(new PlainWorkbench("asm", Assembly));
    registry.register(new PlainWorkbench("sim", Simulation));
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

  static function collections():Void {
    final registry = new WorkbenchRegistry();
    final first = new FullWorkbench("first", Cad), second = new FullWorkbench("second", All);
    registry.register(first);
    registry.register(new PlainWorkbench("plain", All));
    registry.register(second);
    final cad = new WorkbenchContext(Cad);
    check([for (tab in registry.collectRibbonTabs(cad)) tab.id].join(",") == "first,second", "Ribbon tabs");
    check([for (tab in registry.collectRibbonTabs(new WorkbenchContext(Sketch))) tab.id].join(",") == "second",
      "A tab of another domain was collected");
    final rows:Array<PropertyDescriptor> = [];
    registry.collectInspectorProperties(cad, "object", rows);
    check([for (row in rows) row.id].join(",") == "first.object,second.object", "Inspector properties");
    check([for (h in registry.collectViewportHandles(cad)) h.key()].join(",") == "first,second", "Viewport handles");
    check(registry.byId("plain")?.ribbonControls(cad)?.length == 0, "Default controls are not empty");

    final commands = new CommandRegistry();
    registry.registerCommands(commands);
    check(commands.ids().join(",") == "first.run,second.run", "Commands");

    check(registry.collectSessionProviders().length == 0, "An inactive workbench joined the simulation");
    second.setActive(true);
    final one = registry.collectSessionProviders();
    check(one.length == 1 && one[0] == second.provider, "Active session provider");
    first.setActive(true);
    final both = registry.collectSessionProviders();
    check(both.length == 2 && both[0] == first.provider && both[1] == second.provider, "Session provider order");
    first.setActive(false);
    check([for (kind in registry.collectObjectKindProviders()) kind.id()].join(",") == "rectangle,rectangle",
      "Object kinds depend on the active state");
  }

  static function building():Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    final standard = session.workbenches();
    check(session.workbenchContext().documentDomain == Cad && standard.byId("lgs") == null,
      "A scene document has building workbenches");
    session.newBuilding("House");
    final state = session.architecture ?? throw new Exception("No building session");
    final registry = session.workbenches(), context = session.workbenchContext();
    check(registry == state.workbenches && registry != standard, "The building's workbenches are not the document's");
    check(context.documentDomain == Architecture && context.scene == session.scene
      && context.architectureSession == state, "Building context");
    check(ids(registry.forDomain(Architecture)) == "lgs", "Building workbenches");

    final lgs = registry.byId("lgs") ?? throw new Exception("LGS is not registered");
    check(lgs.descriptor().title == "LGS" && lgs.descriptor().domain == Architecture
      && !lgs.descriptor().defaultEnabled,
      "LGS descriptor");
    check(registry.collectRibbonTabs(context).length == 1, "The inactive LGS tab is missing");
    lgs.setActive(false);
    check(!lgs.active(), "Turning off an inactive workbench toggled it");
    lgs.setActive(true);
    lgs.setActive(true);
    check(lgs.active() && ids(registry.activeForDomain(Architecture)) == "lgs", "LGS did not turn on");
    check(lgs.ribbonControls(context).length > 0, "Active LGS has no controls");
    final handles = registry.collectViewportHandles(context);
    check(handles.length == 1, "LGS handles");
    for (tool in handles) tool.dispose();
    lgs.setActive(false);
    check(!lgs.active(), "LGS did not turn off");

    final stub = new StubArchitectureWorkbench();
    state.registerWorkbench(stub);
    check(refused(() -> state.registerWorkbench(new StubArchitectureWorkbench())), "Duplicate building workbench");
    check(ids(registry.forDomain(Architecture)) == "lgs,stub", "The stub is not a workbench");
    final bench = registry.byId("stub") ?? throw new Exception("Missing stub");
    check((bench is ArchitectureWorkbenchAdapter), "The stub is not adapted");
    final tabs = registry.collectRibbonTabs(context);
    check(tabs.length == 2 && tabs[1].id == "stub-tab", "Stub tab");
    check(bench.ribbonControls(context).length == 1, "Stub controls");
    check(bench.viewportHandles(context)?.key() == "stub", "Stub handles");
    final rows:Array<PropertyDescriptor> = [];
    bench.inspectorProperties(context, "wall", rows);
    check(rows.length == 1 && rows[0].id == "stub.wall", "Stub properties");
    bench.setActive(true);
    check(stub.enabled && bench.active(), "Stub toggle");
    check(state.refreshView() && stub.projections == 1, "The scene projection skipped the workbench");
    check(registry.unregister("stub") && state.refreshView() && stub.projections == 1,
      "An unregistered workbench still projects");

    final elsewhere = new WorkbenchContext(Architecture, session.scene);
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
    check(ids(registry.all()) == "cad,sketch,assembly,simulation", "Built-in workbenches");
    for (domain in [Cad, Sketch, Assembly, Simulation])
      check(registry.forDomain(domain).length == 1, 'No single built-in workbench for $domain');
    check([for (bench in BuiltinWorkbenches.architecture()) bench.id()].join(",") == "lgs",
      "Built-in building workbenches");

    final directory = "build/workbench-registry-tests";
    Files.createDirectory(directory).unwrap();
    final editor = new ReferenceEditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();
    for (bench in registry.all()) {
      final about = bench.descriptor();
      check(about.title != "" && about.description != "" && about.commandIds.length > 0,
        'Incomplete descriptor ${about.id}');
      check(bench.active() == about.defaultEnabled, 'Workbench ${about.id} ignores its default');
      for (id in about.commandIds)
        check(editor.commands.get(id) != null, 'Workbench ${about.id} names an unknown command $id');
    }
    final named = registry.byId("sketch")?.descriptor()?.commandIds ?? [];
    for (id in editor.commands.ids()) if (id.startsWith("sketch."))
      check(named.contains(id), 'The sketch workbench does not name $id');
  }
}

/** Implements only what a workbench must. */
private class PlainWorkbench implements Workbench {
  final description:WorkbenchDescriptor;
  var enabled = false;

  public function new(id:String, domain:WorkbenchDomain)
    description = new WorkbenchDescriptor(id, id.toUpperCase(), domain, "", false, []);

  public function descriptor():WorkbenchDescriptor return description;
  public function active():Bool return enabled;
  public function setActive(enabled:Bool):Void this.enabled = enabled;
}

/** Contributes through every hook. */
private class FullWorkbench implements Workbench {
  public final provider:SessionProvider = new SimulatedToolsSessionProvider();
  final id:String;
  final domain:WorkbenchDomain;
  var enabled = false;

  public function new(id:String, domain:WorkbenchDomain) {
    this.id = id;
    this.domain = domain;
  }

  public function descriptor():WorkbenchDescriptor
    return new WorkbenchDescriptor(id, id, domain, "", false, [id + ".run"]);
  public function active():Bool return enabled;
  public function setActive(enabled:Bool):Void this.enabled = enabled;
  public function registerCommands(commands:CommandRegistry):Void
    commands.register(new Command(id + ".run", id, () -> {}));
  public function ribbonTabs(context:WorkbenchContext):Array<RibbonTab> return [{id: id, label: id, groups: []}];
  public function inspectorProperties(context:WorkbenchContext, selectedId:String,
      rows:Array<PropertyDescriptor>):Void rows.push(StubHandles.reading(id + "." + selectedId));
  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters> return new StubHandles(id);
  public function sessionProviders():Array<SessionProvider> return [provider];
  public function objectKindProviders():Array<ObjectKindProvider> return [ObjectKindRegistry.require("rectangle")];
}

private class StubArchitectureWorkbench implements ArchitectureWorkbench {
  public var enabled = false;
  public var projections = 0;

  public function new() {}
  public function id():String return "stub";
  public function title():String return "Stub";
  public function active():Bool return enabled;
  public function handles(state:ArchitectureSession, scene:EditorScene):Null<ViewportParameters>
    return new StubHandles("stub");
  public function toggle(state:ArchitectureSession, scene:EditorScene):Void enabled = !enabled;
  public function tab(state:ArchitectureSession, scene:EditorScene):RibbonTab
    return {id: "stub-tab", label: "Stub", groups: []};
  public function controls(state:ArchitectureSession, scene:EditorScene,
      files:Null<SceneFileDialogs>):Array<Array<Keyed>> return [[new Keyed("stub", new Text("Stub"))]];
  public function properties(state:ArchitectureSession, selected:String, rows:Array<PropertyDescriptor>):Void
    rows.push(StubHandles.reading("stub." + selected));
  public function project(geometry:ArchitectureGeometry, records:Array<SceneObjectData>):Void projections++;
}

private class StubHandles implements ViewportParameters {
  final name:String;

  /** A read-only inspector row. */
  public static function reading(id:String):PropertyDescriptor
    return new PropertyDescriptor(id, id, PropertyType.Text, () -> PropertyValue.Text(id), (_, _) -> {});

  public function new(name:String) this.name = name;
  public function key():String return name;
  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {}
  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool return false;
  public function move(dx:Float, dy:Float):Void {}
  public function finish(commit:Bool):Void {}
  public function dispose():Void {}
}
