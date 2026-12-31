import app.core.editor.ObjectKindProvider.WorkbenchObjectKinds;
import app.core.editor.ObjectKindRegistry;
import app.core.project.DocumentSessionSurface;
import app.core.ui.CatalogBrowser;
import app.core.ui.CatalogBrowser.CatalogSource;
import app.core.ui.SceneSurface;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchContributions;
import app.core.workbench.WorkbenchContribution.WorkbenchPanel;
import app.core.workbench.WorkbenchDescriptor;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchRegistry;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Command;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import std.collections.ReadonlyArray;
import std.document.DocumentVariant;

/** Dependency order and immutability of composed `EditorExtension`s, and contributions to workbenches of others. */
class EditorExtensionTests {
  public static function run(check:(Bool, String) -> Void):Void {
    ordering(check);
    refusals(check);
    immutability(check);
    contributions(check);
    contributedOrder(check);
    contributionTargets(check);
    placements(check);
    freshness(check);
    lifecycleHooks(check);
  }

  /** The message `action` throws, or empty when it does not. */
  static function failure(action:() -> Void):String {
    try action() catch (error:Exception) return error.message;
    return "";
  }

  static function composed(bundle:EditorPluginBundle):String
    return [for (manifest in bundle.extensions()) manifest.id].join(",");

  static function ordering(check:(Bool, String) -> Void):Void {
    final log:Array<String> = [];
    function ext(id:String, ?dependsOn:Array<String>):EditorExtension return StubExtension(id, dependsOn ?? [], log);

    final given = EditorPluginBundle.empty().withExtensions([
      ext("cad"),
      ext("sim"),
      ext("hobber", ["cad", "sim"]),
      ext("bim")
    ]);
    check(composed(given) == "cad,sim,hobber,bim" && log.join(",") == "cad,sim,hobber,bim",
      'A list already in a valid order keeps it: ${composed(given)}');
    check(given.createWorkbenches().descriptors().map(d -> d.id).join(",") == "cad,sim,hobber,bim",
      "Workbenches follow the order of their extensions");

    log.truncate(0);
    final sorted = EditorPluginBundle.empty().withExtensions([
      ext("hobber", ["cnc", "sim"]),
      ext("bim"),
      ext("cnc", ["cad"]),
      ext("sim"),
      ext("cad")
    ]);
    check(composed(sorted) == "cad,cnc,sim,hobber,bim" && log.join(",") == composed(sorted),
      'Dependencies are composed right before what needs them: ${composed(sorted)}');

    final chained = EditorPluginBundle.empty().withExtension(ext("cad")).withExtension(ext("cnc", ["cad"]));
    check(composed(chained) == "cad,cnc", "A dependency may have been composed before");

    log.truncate(0);
    final repeated = chained.withExtensions([ext("cad"), ext("bim"), ext("bim")]);
    check(composed(repeated) == "cad,cnc,bim" && log.join(",") == "bim", "An extension is composed once");
    check(given.extensions()[2].dependsOn.join(",") == "cad,sim", "The bundle lost a manifest's dependencies");
  }

  static function refusals(check:(Bool, String) -> Void):Void {
    final log:Array<String> = [];
    function refusal(extensions:Array<EditorExtension>):String
      return failure(() -> EditorPluginBundle.empty().withExtensions(extensions));

    final missing = refusal([StubExtension("cnc", ["cad"], log)]);
    check(missing.contains('"cnc"') && missing.contains('"cad"'), 'A missing dependency names both ids: $missing');
    final cycle = refusal([
      StubExtension("root", ["a"], log),
      StubExtension("a", ["b"], log),
      StubExtension("b", ["c"], log),
      StubExtension("c", ["a"], log)
    ]);
    check(cycle.contains("a -> b -> c -> a") && !cycle.contains("root"), 'A cycle names its path alone: $cycle');
    check(refusal([StubExtension("self", ["self"], log)]).contains("self -> self"), "An extension depends on itself");
    check(refusal([StubExtension("", [], log)]) != "", "An extension without an id was composed");
    check(log.length == 0, "A refused list was composed in part");
  }

  static function immutability(check:(Bool, String) -> Void):Void {
    final base = EditorPluginBundle.empty().withExtensibleWorkbench("host", added -> hostBench(added));
    final extended = base.withExtension(StubExtension("ext", [], []));
    final contributed = base.withWorkbenchContribution("host", () -> WorkbenchContribution(commandIds: ["added.run"]));
    check(base.extensions().length == 0 && base.createWorkbenches().all().length == 1,
      "Composing an extension changed the bundle it started from");
    check(composed(extended) == "ext" && extended.createWorkbenches().all().length == 2,
      "The new bundle lacks the extension");
    check(base.createWorkbenches().byId("host")?.descriptor()?.commandIds?.join(",") == "host.run",
      "A contribution changed the bundle it started from");
    check(contributed.createWorkbenches().byId("host")?.descriptor()?.commandIds?.join(",") == "host.run,added.run",
      "The new bundle lacks the contribution");
  }

  /** An extension reaches every slot of a workbench it does not own. */
  static function contributions(check:(Bool, String) -> Void):Void {
    final log:Array<String> = [];
    final source = StubSource("added");
    final registry = EditorPluginBundle.empty()
      .withExtensibleWorkbench("host", added -> hostBench(added, log))
      .withWorkbench(() -> DeclaredWorkbench(WorkbenchDescriptor("other", "Other", Cad, "", true, []), (_, _) -> {}))
      .withWorkbenchContribution("host", () -> WorkbenchContribution(commandIds: ["added.run"],
      registerCommands: (commands, _) -> commands.register(Command("added.run", "Added", () -> {})),
      kinds: [ObjectKindRegistry.rectangle()],
      capabilities: [StubCapability("added")],
      panels: [
        WorkbenchPanel(DockPanelDescriptor("added", "Added"),
          _ -> DockPanelContent.observing("added", _ -> Text("added"))),
        WorkbenchPanel(DockPanelDescriptor("unsupported", "Unsupported"), _ -> null)
      ],
      catalogSources: _ -> [source],
      inspectorFooterSections: _ -> [{key: "added", view: Text("added")}],
      viewportHeader: (_, _) -> Text("added"),
      viewportHudLayers: (_, width) -> [StackChild("added", Text("added"), width, 0.0, 1)],
      onDocumentChanged: _ -> log.push("added.document"),
      onFrameUpdate: _ -> log.push("added.frame"),
      onPresentationTick: (_, _) -> log.push("added.tick"),
      onDispose: _ -> log.push("added.dispose")))
      .createWorkbenches();
    final host = StubWorkbenchHost();
    final catalog = CatalogBrowser();
    host.extensions.set(HostServices.CATALOG, catalog);
    defer host.extensions.dispose();
    final bench = registry.byId("host") ?? throw Exception("The host workbench is missing");

    check(bench.descriptor().commandIds.join(",") == "host.run,added.run",
      "The descriptor lacks a contributed command");
    check(registry.registerCommands(host.commands, host).join(",") == "added.run,host.run",
      'Contributed commands come first: ${host.commands.ids().join(",")}');
    check([for (kind in WorkbenchObjectKinds.collect(registry)) kind.id()].join(",") == "rectangle",
      "The contributed object kind is missing");
    check([for (cap in bench.capabilities())(cap as? StubCapability)?.name].join(",") == "own,added,closing",
      "Contributed capabilities go between the workbench's own and its closing ones");

    final contents:Array<DockPanelContent> = [];
    registry.registerPanelDescriptors(host.workspace);
    registry.registerPanels(host.workspace, contents, host);
    check(host.workspace.get("own") != null && host.workspace.get("added") != null,
      "The workspace does not know the contributed panel");
    check([for (content in contents) content.panelId].join(",") == "own,added",
      "Panels show what was contributed, except on a host that cannot show it");
    check([for (entry in catalog.all()) entry.id()].join(",") == "added,own",
      "Contributed catalog sources come before the workbench's own");

    check([for (section in registry.collectInspectorFooterSections(host)) section.key].join(",") == "own,added",
      "Inspector sections");
    check(registry.collectViewportHudLayers(host, 40.0).length == 2, "HUD layers");
    final headers = registry.collectViewportHeaders(host, 40.0);
    check(headers.length == 1, "A workbench has one header, whoever contributes to it");
    check(bench.viewportHeader(host, 40.0) is Column && bench.viewportHeader(host, 0.0) is Text,
      "Several headers are stacked, and one is shown as it is");

    registry.notifyDocumentChanged(host);
    registry.updateFrame(host);
    registry.tickPresentation(host, 0.1);
    registry.disposeWorkbenches(host);
    check(log.join(",") == "own.document,added.document,added.frame,added.tick,added.dispose",
      'Lifecycle: ${log.join(",")}');

    // Without a catalog, there is nothing to ask the sources for.
    final bare = StubWorkbenchHost();
    registry.registerPanels(bare.workspace, [], bare);
    check(bare.workspace.get("added") != null, "A host without a catalog has no contributed panel");
  }

  static function contributedOrder(check:(Bool, String) -> Void):Void {
    function adding(name:String):() -> WorkbenchContribution
      return () -> WorkbenchContribution(commandIds: [name], capabilities: [StubCapability(name)]);
    final registry = EditorPluginBundle.empty().withExtensions([
      StubExtension("second", ["first"], [], bundle -> bundle.withWorkbenchContribution("host", adding("second"))),
      StubExtension("first", ["owner"], [], bundle -> bundle.withWorkbenchContribution("host", adding("first"))),
      StubExtension("owner", [], [], bundle -> bundle.withExtensibleWorkbench("host", added -> hostBench(added)))
    ]).createWorkbenches();
    final bench = registry.byId("host") ?? throw Exception("The host workbench is missing");
    check(bench.descriptor().commandIds.join(",") == "host.run,first,second",
      "Contributions follow the dependencies of their extensions");

    final added = WorkbenchContributions([
      adding("a")(),
      WorkbenchContribution(capabilities: [OtherCapability()]),
      adding("b")()
    ]);
    check(added.capabilitiesMatching(cap -> cap as? StubCapability).map(cap -> cap.name).join(",") == "a,b"
      && added.capabilitiesMatching(cap -> cap as? OtherCapability).length == 1,
      "Capabilities are looked up by type, in order");
  }

  static function contributionTargets(check:(Bool, String) -> Void):Void {
    final nothing = () -> WorkbenchContribution();
    final early = EditorPluginBundle.empty().withWorkbenchContribution("host", nothing);
    check(failure(() -> early.createWorkbenches()).contains('"host"'),
      "A contribution to a missing workbench was lost");
    check(failure(() -> early.withExtensibleWorkbench("host", added -> hostBench(added)).createWorkbenches()) == "",
      "The workbench may be added after the contribution to it");
    check(failure(() -> early.withWorkbench(() -> hostBench(WorkbenchContributions([]))).createWorkbenches()) != "",
      "A workbench that takes no contributions lost one");
    check(failure(() -> EditorPluginBundle.empty().withExtensibleWorkbench("wrong", added -> hostBench(added))
      .createWorkbenches()).contains('"wrong"'), "A workbench was added under another id than its own");
  }

  /** A workbench places its own panels, and an extension those it adds. */
  static function placements(check:(Bool, String) -> Void):Void {
    final registry = EditorPluginBundle.empty()
      .withExtensibleWorkbench("host", added -> DeclaredWorkbench(WorkbenchDescriptor("host", "Host", Cad, "", true,
      []), (_, _) -> {}, {
        contributed: added,
        panels: [
          DockPanelDescriptor("first", "First"),
          DockPanelDescriptor("closed", "Closed"),
          DockPanelDescriptor("second", "Second")
        ],
        placements: ["second" => PanelDockPlacement(menuOrder: 2), "first" => PanelDockPlacement(menuOrder: 1)]
      }))
      .withWorkbench(() -> StubWorkbench())
      .withWorkbenchContribution("host", () -> WorkbenchContribution(panels: [
        WorkbenchPanel(DockPanelDescriptor("added", "Added"), _ -> null, PanelDockPlacement(menuOrder: 3)),
        WorkbenchPanel(DockPanelDescriptor("unplaced", "Unplaced"), _ -> null)
      ]))
      .createWorkbenches();
    final all = registry.collectPanelPlacements();
    check([for (entry in all) entry.id + ":" + entry.placement.menuOrder].join(",") == "first:1,second:2,added:3",
      'Placements follow the panels: ${[for (entry in all) entry.id]}');
    registry.byId("host")?.setActive(false);
    check(registry.collectPanelPlacements().length == 3, "Turning a workbench off moved its panels");

    final unknown = failure(() -> _ = DeclaredWorkbench(WorkbenchDescriptor("host", "Host", Cad, "", true, []),
      (_, _) -> {}, {panels: [DockPanelDescriptor("own", "Own")], placements: ["onw" => PanelDockPlacement()]}));
    check(unknown.contains('"host"') && unknown.contains('"onw"'), 'A misspelt placement was accepted: $unknown');
  }

  /** Editors that share a bundle must not share what it makes. */
  static function freshness(check:(Bool, String) -> Void):Void {
    var made = 0;
    final bundle = EditorPluginBundle.empty()
      .withExtensibleWorkbench("host", added -> hostBench(added))
      .withWorkbenchContribution("host", () -> {
        made++;
        return WorkbenchContribution(panels: [WorkbenchPanel(DockPanelDescriptor("added", "Added"), _ -> null)]);
      });
    check(made == 0, "A contribution was made before any workbench");
    final first = bundle.createWorkbenches().byId("host")?.panelDescriptors() ?? [];
    final second = bundle.createWorkbenches().byId("host")?.panelDescriptors() ?? [];
    check(made == 2 && first.length == 2 && first[1] != second[1], "Two editors share a contributed panel");
  }

  static function lifecycleHooks(check:(Bool, String) -> Void):Void {
    final log:Array<String> = [];
    final host = StubWorkbenchHost();
    final session = StubSession();
    final scene = StubScene();
    final base = EditorPluginBundle.empty();
    final bundle = base.withExtensions([
      LifecycleExtension("leaf", ["root"], log),
      LifecycleExtension("root", [], log)
    ])
      .withHostInit(_ -> log.push("direct.host"))
      .withSessionInit(_ -> log.push("direct.session"))
      .withSceneInit(_ -> log.push("direct.scene"));

    base.notifyHostInit(host);
    base.notifySessionInit(session);
    base.notifySceneInit(scene);
    check(log.length == 0, "Adding lifecycle hooks did not mutate base bundle");

    bundle.notifyHostInit(host);
    bundle.notifySessionInit(session);
    bundle.notifySceneInit(scene);
    check(log.join(",")
      == "root.host,leaf.host,direct.host,root.session,leaf.session,direct.session,root.scene,leaf.scene,direct.scene",
      'Lifecycle hooks run in dependency order: ${log.join(",")}');
  }

  static function hostBench(added:WorkbenchContributions, ?log:Array<String>):Workbench
    return DeclaredWorkbench(WorkbenchDescriptor("host", "Host", Cad, "", true, ["host.run"]),
      (commands, _) -> commands.register(Command("host.run", "Host", () -> {})), {contributed: added,
      capabilities: [StubCapability("own")],
      closingCapabilities: [StubCapability("closing")],
      panels: [DockPanelDescriptor("own", "Own")],
      registerPanels: (_, contents, host) -> {
        host.extensions.get(HostServices.CATALOG)?.register(StubSource("own"));
        contents.push(DockPanelContent.observing("own", _ -> Text("own")));
      },
        viewportHeader: (_, width) -> width > 0 ? Text("own") : null,
        viewportHudLayers: (_, _) -> [StackChild("own", Text("own"), 0.0, 0.0, 1)],
        inspectorFooterSections: _ -> [{
          key: "own",
          view: Text("own")
        }],
        onDocumentChanged: _ -> log?.push("own.document")});
}

/** Implements only what a workbench must, so it places no panels. */
private class StubWorkbench implements Workbench {
  public function new() {}
  public function descriptor():WorkbenchDescriptor
    return WorkbenchDescriptor("stub", "Stub", Cad, "", true, []);
  public function active():Bool return true;
  public function setActive(_enabled:Bool):Void {}
}

/** Adds a workbench under its own id unless told what to contribute. */
private class StubExtension implements EditorExtension {
  final action:Null<(EditorPluginBundle) -> EditorPluginBundle>;

  public function new(final id:String, final dependsOn:ReadonlyArray<String>, final log:Array<String>,
      ?action:(EditorPluginBundle) -> EditorPluginBundle) this.action = action;

  public function manifest():EditorExtensionManifest return EditorExtensionManifest(id, dependsOn:);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle {
    log.push(id);
    final run = action;
    return run != null ? run(bundle)
      : bundle.withWorkbench(() -> DeclaredWorkbench(WorkbenchDescriptor(id, id, Cad, "", true, []), (_, _) -> {}));
  }
}

private class StubCapability implements WorkbenchCapability {
  public function new(public final name:String) {}
}

private class OtherCapability implements WorkbenchCapability {
  public function new() {}
}

private class StubSource implements CatalogSource {
  public function new(final name:String) {}
  public function id():String return name;
  public function title():String return name;
  public function build(_context:BuildContext):View return Text(name);
}

private class LifecycleExtension implements EditorExtension {
  public function new(final id:String, final dependsOn:ReadonlyArray<String>, final log:Array<String>) {}
  public function manifest():EditorExtensionManifest return EditorExtensionManifest(id, dependsOn:);
  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle;
  public function onHostInit(_host:WorkbenchHost):Void log.push(id + ".host");
  public function onSessionInit(_session:DocumentSessionSurface):Void log.push(id + ".session");
  public function onSceneInit(_scene:SceneSurface):Void log.push(id + ".scene");
}

private class StubSession implements DocumentSessionSurface {
  public final extensions = ExtensionMap();
  public final resources:ExtensionMap = ExtensionMap();
  public final plugins = EditorPluginBundle.empty();
  public final objectKinds = ObjectKindRegistry();
  public var sceneSurface:SceneSurface {
    get throw Exception("No scene");
  }
  public var documentOwner:Null<WorkbenchDocumentOwner> {
    get return null;
  }
  public private(set) var document:EditorDocument = EditorDocument("lifecycle");
  public private(set) var path:Null<String> = null;
  public private(set) var projectReference:Null<String> = null;
  public private(set) var generation:Int = 0;
  public private(set) var variant:Null<DocumentVariant> = null;
  public private(set) var externalChangeNotice:Null<String> = null;

  public function new() {}
  public function label():String return "lifecycle";
  public function workbenches():WorkbenchRegistry throw Exception("No workbenches");
  public function variantProblem(_source:String):Null<String> return null;
  public function dismissExternalChangeNotice():Void {}
  public function pollFileWatch():Bool return false;
  public function reloadFromDisk():Bool return false;
  public function save(?_file:String):Void {}
}

private class StubScene implements SceneSurface {
  public final extensions = ExtensionMap();
  public final objectKinds = ObjectKindRegistry();
  public var selectedId:String {
    get return "";
  }
  public var highlightedObjects:Null<Array<String>> {
    get return null;
  }
  public var diagnosticHighlights:Null<Map<String, String>> {
    get return null;
  }

  public function new() {}
  public function select(_id:String):Bool return false;
  public function treeSelectionKey():String return "";
  public function isVisible(_id:String):Bool return false;
  public function sceneObject(_id:String):Null<app.core.ui.SceneSurface.SceneItemView> return null;
  public function sceneItems():Array<app.core.ui.SceneSurface.SceneItemView> return [];
  public function records():Array<SceneObjectData> return [];
  public function highlightObjects(_ids:Null<Array<String>>):Void {}
  public function setDiagnosticHighlights(_highlights:Null<Map<String, String>>):Void {}
  public function replaceGeneratedGeometry(_data:Array<SceneObjectData>, _geometry:Map<String, GeometryData>):Void {}
  public function commonProperties(_id:String, _prefix:String,
      kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor> return kindProperties;
}
