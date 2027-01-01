package app.extensions.tests;

import app.core.editor.ObjectKindRegistry;
import app.core.editor.viewport.ModalPointPickInput.ModalPointPickTool;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.AppPreferences;
import app.core.ui.SceneEditSurface;
import app.core.ui.SceneEditSurface.SceneOccurrenceTransform;
import app.core.ui.SceneRenderContributor.SceneObjectPoseUpdate;
import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.HostServices;
import app.core.workbench.HostServices.DomainServicesHost;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import app.extensions.SourceEditorExtensionHost;
import app.extensions.SourceEditorExtensionHost.SourceEditorInstanceHost;
import app.extensions.SourceEditorExtensionLoader;
import app.extensions.SourceEditorExtensionManager;
import haxeon.plugins.SourcePlugin.RefreshOutcome;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import materia.extensions.contract.EditorExtensionContract.EditorOverlayColor;
import materia.extensions.contract.EditorExtensionContract.EditorOverlayPrimitive;
import materia.extensions.contract.EditorExtensionContract.EditorOverlayVec3;
import materia.project.scene.SceneObjectData;
import materia.scene.ChangeSet;
import materia.scene.GeometryData;
import materia.scene.NodeId;
import materia.scene.Scene;
import std.fs.Files;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;
import std.test.Expect;

private class MockSceneItem implements SceneItemView {
  public var x:Float = 0.0;
  public var y:Float = 0.0;
  public var z:Float = 0.0;
  public var rotation:Null<Array<Float>> = null;
  public var width:Float = 100.0;
  public var height:Float = 50.0;
  public var depth:Float = 25.0;
  public var red:Float = 0.5;
  public var green:Float = 0.5;
  public var blue:Float = 0.5;
  public var visible:Bool = true;
  public var hiddenBy:Array<String> = [];
  public var extensions:Null<Map<String, String>> = null;

  public function new(public final id:String, public var label:String, public var kind:String) {}
}

private class MockSceneSurface implements SceneSurface {
  public final extensions = ExtensionMap();
  public final objectKinds = ObjectKindRegistry();
  public var selectedId:String {
    get return currentSelected;
  }
  public var highlightedObjects:Null<Array<String>> {
    get return highlightedValue;
  }
  public var diagnosticHighlights:Null<Map<String, String>> {
    get return diagnosticValue;
  }

  var currentSelected:String = "";
  var highlightedValue:Null<Array<String>> = null;
  var diagnosticValue:Null<Map<String, String>> = null;

  public function new(final items:Array<SceneItemView>) {}

  public function select(id:String):Bool {
    if (sceneObject(id) == null) return false;
    currentSelected = id;
    return true;
  }

  public function treeSelectionKey():String return currentSelected;

  public function isVisible(id:String):Bool {
    final item = sceneObject(id);
    return item != null && item.visible;
  }

  public function sceneObject(id:String):Null<SceneItemView> {
    for (item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  public function sceneItems():Array<SceneItemView> return items.copy();

  public function records():Array<SceneObjectData> return [];

  public function highlightObjects(ids:Null<Array<String>>):Void highlightedValue = ids;

  public function setDiagnosticHighlights(highlights:Null<Map<String, String>>):Void diagnosticValue = highlights;

  public function replaceGeneratedGeometry(_data:Array<SceneObjectData>,
      _geometry:Map<String, GeometryData>):Void {}

  public function commonProperties(_id:String, _prefix:String,
      _kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor> return [];
}

private class MockEditorHost implements WorkbenchHost {
  public var documentSession:DocumentSessionSurface {
    get throw Exception("Mock host has no document");
  }
  public var sceneSurface:SceneSurface {
    get return attachedScene ?? throw Exception("Mock host has no scene");
  }
  public var attachedScene:Null<SceneSurface> = null;
  public final extensions = ExtensionMap();
  public final workspace = DockWorkspaceModel();
  public final commands = CommandRegistry();
  public var preferences:AppPreferences {
    get return preferencesValue;
  }
  var preferencesValue:AppPreferences = AppPreferences("build/app-extensions-tests/settings.json");
  @:borrowed public final files:Null<SceneFileDialogs> = null;
  public var settingsPanel:Null<SettingsPanelController> {
    get return null;
  }

  public final consoleLog:Array<String> = [];
  public final failures:Array<String> = [];
  public final openedUrls:Array<String> = [];
  public final recordedEdits:Array<String> = [];
  public var copiedText:String = "";
  public var selectedKey:Null<String> = "part-42";
  public var invalidations:Int = 0;
  public var blocked:Bool = false;
  public var editable:Bool = true;

  public function new() {}

  public function themeTokens():ThemeTokens throw Exception("Mock host has no theme");
  public function isDocumentBlocked():Bool return blocked;
  public function copyToClipboard(text:String):Void copiedText = text;
  public function openExternalUrl(url:String):Bool {
    openedUrls.push(url);
    return true;
  }
  public function cancelPointer(_pointerId:Int, _x:Float, _y:Float):Void {}
  public function hasViewport():Bool return false;
  public function lookAtSketch():Bool return false;
  public function toggleSketchSlice():Void {}
  public function isSketchSliced():Bool return false;
  public function isSectionActive():Bool return false;
  public function inspectSection(_sceneObjectId:String):Void {}
  public function flipSection():Void {}
  public function closeSection(_fitAll:Bool = false):Void {}
  public function lastFailureMessage():Null<String> return failures.length == 0 ? null : failures[failures.length - 1];
  public function viewportWidthPx():Float return 1280.0;
  public function shortcutHint(_commandId:String):String return "";
  public function selectedTreeKey():Null<String> {
    final scene = attachedScene;
    return scene != null ? scene.treeSelectionKey() : selectedKey;
  }
  public function canEditObjects():Bool return editable;
  public function isSimulationActive():Bool return false;
  public function isSimulationTransitioning():Bool return false;
  public function isSimulationStopping():Bool return false;
  public function canSimulate():Bool return true;
  public function runSceneEdit(label:String, action:() -> Bool):Void {
    recordedEdits.push(label);
    try {
      _ = action();
    } catch (error:Exception) {
      failures.push('$label: ${error.message}');
    }
  }
  public function documentChanged():Void {}
  public function openSettings():Void {}
  public function log(message:String):Void consoleLog.push(message);
  public function reportFailure(message:String):Void failures.push(message);
  public function clearFailure():Void {}
  public function invalidateView():Void invalidations++;
}

@:test function loadTomlEditorExtensionsWithTypedUiDslTargetsAndHotReload():Void {
  final root = Files.workingDirectory().join("app/extensions/tests/build/tmp-editor-extensions");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);

  final benchDir = root.join("custom-workbench");
  final contribDir = root.join("cad-contributor");
  final headlessDir = root.join("headless-only");
  _ = Files.createDirectory(benchDir);
  _ = Files.createDirectory(contribDir);
  _ = Files.createDirectory(headlessDir);

  // Headless-only plugin in the same directory must be skipped by SourceEditorExtensionLoader.
  _ = Files.writeText(headlessDir.join("plugin.toml"), [
    'id = "user.headless.only"',
    'apiVersion = 1',
    'source = "HeadlessOnly.hx"',
    'targets = ["headless"]',
  ].join("\n"));
  _ = Files.writeText(headlessDir.join("HeadlessOnly.hx"), "function main():Void {}\n");

  final benchSourcePath = benchDir.join("CustomWorkbenchExt.hx");
  final benchV1 = [
    'import materia.EditorHost;',
    'import haxeon.ui.PluginUi;',
    'import haxeon.ui.widgets.Keyed;',
    'import haxeon.ui.widgets.layout.Column;',
    'import haxeon.ui.widgets.text.Text;',
    'import haxeon.ui.widgets.layout.Row;',
    'import haxeon.ui.widgets.controls.Button;',
    'function inspectSelection():String {',
    '  final sel = EditorHost.selectedObjectId();',
    '  final extId = EditorHost.extensionId();',
    '  _ = EditorHost.log("v1:" + extId + ":" + sel);',
    '  _ = EditorHost.copyToClipboard(sel);',
    '  _ = EditorHost.invalidateView();',
    '  _ = EditorHost.executeCommand("host.ping");',
    '  return "ok";',
    '}',
    'function renderPanel():String {',
    '  final sel = EditorHost.selectedObjectId();',
    '  return PluginUi.render(Column([',
    '    Keyed("title", Text("v1-panel")),',
    '    Keyed("selection", Row([Keyed("label", Text("Selected")), Keyed("value", Text(sel))])),',
    '    Keyed("run", Button("Run", command: "custom.inspect"))',
    '  ]), "custom-panel");',
    '}',
    'function main():Void {}',
  ].join("\n");
  _ = Files.writeText(benchSourcePath, benchV1);
  _ = Files.writeText(benchDir.join("plugin.toml"), [
    'id = "user.custom.workbench"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'displayName = "Custom Workbench"',
    'source = "CustomWorkbenchExt.hx"',
    'targets = ["editor"]',
    'capabilities = ["scene.read", "commands.execute", "clipboard.write"]',
    '[workbench]',
    'id = "custom-wb"',
    'title = "Custom WB"',
    'domain = "cad"',
    'description = "Demo"',
    'defaultEnabled = true',
    '[[commands]]',
    'id = "custom.inspect"',
    'label = "Inspect Selection"',
    'handler = "inspectSelection"',
    '[[panels]]',
    'id = "custom-panel"',
    'title = "Custom Panel"',
    'handler = "renderPanel"',
    'region = "right"',
    'menuOrder = 12',
  ].join("\n"));

  final contribSourcePath = contribDir.join("CadContributorExt.hx");
  _ = Files.writeText(contribSourcePath, [
    'import materia.EditorHost;',
    'import haxeon.ui.PluginUi;',
    'import haxeon.ui.widgets.Keyed;',
    'import haxeon.ui.widgets.layout.Column;',
    'import haxeon.ui.widgets.text.Text;',
    'function tagSelection():String {',
    '  _ = EditorHost.log("contrib:" + EditorHost.extensionId() + ":" + EditorHost.selectedObjectId());',
    '  return "ok";',
    '}',
    'function renderContrib():String return PluginUi.render(Column([Keyed("body", Text("contrib-ok"))]), "contrib-panel");',
    'function main():Void {}',
  ].join("\n"));
  _ = Files.writeText(contribDir.join("haxeon.toml"), [
    '[package]',
    'name = "user.cad.contributor"',
    'version = "0.2.0"',
    '[plugin]',
    'apiVersion = 1',
    'source = "CadContributorExt.hx"',
    'dependsOn = ["user.custom.workbench"]',
    'capabilities = ["scene.read"]',
    'contributeTo = "host-cad"',
    '[[plugin.commands]]',
    'id = "contrib.tag"',
    'label = "Tag Selection"',
    'handler = "tagSelection"',
    '[[plugin.panels]]',
    'id = "contrib-panel"',
    'title = "Contrib Panel"',
    'handler = "renderContrib"',
    'region = "bottom"',
    'menuOrder = 20',
  ].join("\n"));

  final loaded = switch SourceEditorExtensionLoader.loadPath(root) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }
  Expect.equal(loaded.length, 2);
  // Dependency order: custom-workbench must precede cad-contributor (headless-only skipped).
  Expect.equal(loaded[0].manifest().id, "user.custom.workbench");
  Expect.equal(loaded[1].manifest().id, "user.cad.contributor");

  final baseBundle = EditorPluginBundle.empty().withExtensibleWorkbench("host-cad",
    added -> DeclaredWorkbench(WorkbenchDescriptor("host-cad", "Host CAD", Cad, "Built-in CAD", true, []),
    (_, _) -> {}, {contributed: added}));
  final composed = SourceEditorExtensionLoader.applyTo(baseBundle, loaded);
  final registry = composed.createWorkbenches();

  final customBench = registry.byId("custom-wb");
  final hostCadBench = registry.byId("host-cad");
  Expect.equal(customBench != null, true);
  Expect.equal(hostCadBench != null, true);
  Expect.equal(customBench?.descriptor()?.commandIds?.join(",") ?? "", "custom.inspect");
  Expect.equal(hostCadBench?.descriptor()?.commandIds?.join(",") ?? "", "contrib.tag");

  final host = MockEditorHost();
  defer host.extensions.dispose();
  var pingCount = 0;
  host.commands.register(Command("host.ping", "Ping", () -> pingCount++));
  _ = registry.registerCommands(host.commands, host);

  Expect.equal(host.commands.execute("custom.inspect"), true);
  Expect.equal(host.commands.execute("contrib.tag"), true);
  Expect.equal(pingCount, 1);
  Expect.equal(host.copiedText, "part-42");
  Expect.equal(host.invalidations, 1);
  Expect.equal(host.consoleLog.join("|"), "v1:user.custom.workbench:part-42|contrib:user.cad.contributor:part-42");
  Expect.equal(loaded[0].logs().join("|"), "v1:user.custom.workbench:part-42");
  Expect.equal(loaded[1].logs().join("|"), "contrib:user.cad.contributor:part-42");

  final contents:Array<DockPanelContent> = [];
  registry.registerPanelDescriptors(host.workspace);
  registry.registerPanels(host.workspace, contents, host);
  Expect.equal(host.workspace.get("custom-panel") != null, true);
  Expect.equal(host.workspace.get("contrib-panel") != null, true);
  Expect.equal([for (c in contents) c.panelId].join(","), "contrib-panel,custom-panel");
  Expect.equal(loaded[0].buildPanelView("custom-panel", host) is Column, true);

  // Live source hot-reload updates command behavior in place without losing token binding.
  final benchV2 = benchV1.replace('"v1:"', '"v2:"');
  _ = Files.writeText(benchSourcePath, benchV2);
  switch loaded[0].refresh() {
    case Ok(Patched(_)):
    case Ok(other): Expect.fail('expected Patched, got $other');
    case Err(err): Expect.fail('refresh failed: $err');
  }
  Expect.equal(host.commands.execute("custom.inspect"), true);
  Expect.equal(host.consoleLog[host.consoleLog.length - 1], "v2:user.custom.workbench:part-42");

  // Structural reload updates state and runtime behavior in place under the TOML-declared contract.
  final benchV3 = [
    'import materia.EditorHost;',
    'import haxeon.ui.PluginUi;',
    'import haxeon.ui.widgets.Keyed;',
    'import haxeon.ui.widgets.layout.Column;',
    'import haxeon.ui.widgets.text.Text;',
    'class ExtraState { public static var marker:Int = 7; }',
    'function inspectSelection():String { _ = EditorHost.log("v3:" + ExtraState.marker); return "ok"; }',
    'function renderPanel():String return PluginUi.render(Column([Keyed("body", Text("v3-panel-body"))]), "custom-panel");',
    'function main():Void {}',
  ].join("\n");
  _ = Files.writeText(benchSourcePath, benchV3);
  switch loaded[0].refresh() {
    case Ok(Reloaded(_, _)):
    case Ok(other): Expect.fail('expected Reloaded, got $other');
    case Err(err): Expect.fail('structural refresh failed: $err');
  }
  Expect.equal(host.commands.execute("custom.inspect"), true);
  Expect.equal(host.consoleLog[host.consoleLog.length - 1], "v3:7");
  Expect.equal(host.workspace.get("custom-panel") != null, true);
  Expect.equal(contents.any(c -> c.panelId == "custom-panel"), true);
  Expect.equal(loaded[0].buildPanelView("custom-panel", host) is Column, true);

  // Disposing cleanly unregisters all extension-owned commands and panels from the attached host.
  loaded[0].dispose();
  Expect.equal(host.commands.get("custom.inspect") == null, true);
  Expect.equal(host.workspace.get("custom-panel") == null, true);
  Expect.equal(contents.any(c -> c.panelId == "custom-panel"), false);
}

@:test function starterSceneInspectorExtensionUsesTypedSceneApis():Void {
  final cwd = Files.workingDirectory();
  final candidates = [cwd.join("app/examples/extensions"), cwd.join("../../examples/extensions")];
  var examplesRoot = candidates[0];
  for (candidate in candidates) {
    if (Files.metadata(candidate) is Ok(_)) {
      examplesRoot = candidate;
      break;
    }
  }
  final loaded = switch SourceEditorExtensionLoader.loadPath(examplesRoot) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(app/examples/extensions) failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }
  // Both editor-targeted starter extensions load; part-summary (targets=["headless"]) is skipped.
  Expect.equal(loaded.length, 2);
  var inspectorExt:Null<app.extensions.SourceEditorExtension> = null;
  var arrayExt:Null<app.extensions.SourceEditorExtension> = null;
  for (ext in loaded) {
    if (ext.manifest().id == "example.scene-inspector") inspectorExt = ext;
    if (ext.manifest().id == "example.array-builder") arrayExt = ext;
  }
  Expect.equal(inspectorExt != null, true);
  Expect.equal(arrayExt != null, true);
  if (inspectorExt == null || arrayExt == null) return;

  final bundle = SourceEditorExtensionLoader.applyTo(EditorPluginBundle.empty(), loaded);
  final registry = bundle.createWorkbenches();

  final bracket = MockSceneItem("obj-1", "Bracket", "cad-part");
  bracket.width = 120.0;
  final plate = MockSceneItem("obj-2", "Base Plate", "cad-plate");
  final scene = MockSceneSurface([bracket, plate]);
  defer scene.extensions.dispose();

  final host = MockEditorHost();
  defer host.extensions.dispose();
  host.attachedScene = scene;
  _ = registry.registerCommands(host.commands, host);

  Expect.equal(host.commands.execute("example.inspector.select-next"), true);
  Expect.equal(scene.selectedId, "obj-1");
  Expect.equal(host.commands.execute("example.inspector.select-next"), true);
  Expect.equal(scene.selectedId, "obj-2");

  Expect.equal(host.commands.execute("example.inspector.highlight-all"), true);
  Expect.equal(scene.highlightedObjects?.join(",") ?? "", "obj-1,obj-2");
  Expect.equal(host.commands.execute("example.inspector.clear-highlights"), true);
  Expect.equal(scene.highlightedObjects == null, true);

  final panelView = inspectorExt.buildPanelView("example-scene-inspector-panel", host);
  Expect.equal(panelView is Column, true);
  // Action IDs registered by renderPanel in order:
  // :1 TextField (searchQuery), :2 Select (kindFilter), :3 Toggle (visibleOnly),
  // :4 Button (Highlight Matches), :5 Button (Select Next), :6 Button (Clear Highlights).
  Expect.equal(inspectorExt.dispatchUiAction("example-scene-inspector-panel:1", '"plate"', host), true);
  Expect.equal(inspectorExt.dispatchUiAction("example-scene-inspector-panel:2", '"cad-plate"', host), true);
  Expect.equal(inspectorExt.dispatchUiAction("example-scene-inspector-panel:3", "true", host), true);
  Expect.equal(inspectorExt.dispatchUiAction("example-scene-inspector-panel:4", "null", host), true);
  Expect.equal(scene.highlightedObjects?.join(",") ?? "", "obj-2");

  // Dispatching the "Select Next" Button cycles selection back to obj-1.
  Expect.equal(inspectorExt.dispatchUiAction("example-scene-inspector-panel:5", "null", host), true);
  Expect.equal(scene.selectedId, "obj-1");

  // Exercise starter array-builder extension: 3D preview overlays, 1-step undoable batch build, rich haxeon.ui panel.
  final editScene = MockEditableSceneSurface([]);
  defer editScene.extensions.dispose();
  host.attachedScene = editScene;
  Expect.equal(host.commands.execute("example.array.preview"), true);
  Expect.equal(arrayExt.viewportOverlayLayer().count(), 4); // 3 wireframe boxes + 1 span line
  Expect.equal(host.commands.execute("example.array.build"), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(arrayExt.viewportOverlayLayer().count(), 0);
  Expect.equal(editScene.sceneItems().length, 3);
  Expect.equal(editScene.undoStack.length, 1);
  Expect.equal(editScene.undo(), true);
  Expect.equal(editScene.sceneItems().length, 0);
  Expect.equal(editScene.redo(), true);
  Expect.equal(editScene.sceneItems().length, 3);
  Expect.equal(arrayExt.buildPanelView("example-array-builder-panel", host) is ScrollView, true);
  Expect.equal(host.commands.execute("example.array.clear-built"), true);
  Expect.equal(editScene.sceneItems().length, 0);
  Expect.equal(editScene.undoStack.length, 2);
}

@:test function multiPathLoaderResolvesCrossDirectoryDependencies():Void {
  final rootA = Files.workingDirectory().join("build/tmp-multi-dir-a");
  final rootB = Files.workingDirectory().join("build/tmp-multi-dir-b");
  _ = Files.removeTree(rootA);
  _ = Files.removeTree(rootB);
  _ = Files.createDirectory(rootA);
  _ = Files.createDirectory(rootB);
  defer {
    _ = Files.removeTree(rootA);
    _ = Files.removeTree(rootB);
  }
  final appDir = rootA.join("dependent");
  final baseDir = rootB.join("base");
  _ = Files.createDirectory(appDir);
  _ = Files.createDirectory(baseDir);

  _ = Files.writeText(appDir.join("plugin.toml"), [
    'id = "multi.dependent"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'source = "Dependent.hx"',
    'dependsOn = ["multi.base"]',
    'targets = ["editor"]',
    '[[commands]]',
    'id = "multi.dep.ping"',
    'label = "Dependent Ping"',
    'handler = "ping"'
  ].join("\n"));
  _ = Files.writeText(appDir.join("Dependent.hx"), [
    'import materia.EditorHost;',
    'function ping():String {',
    '  _ = EditorHost.log("dependent-ok");',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n"));

  _ = Files.writeText(baseDir.join("plugin.toml"), [
    'id = "multi.base"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'source = "Base.hx"',
    'targets = ["editor"]',
    '[[commands]]',
    'id = "multi.base.ping"',
    'label = "Base Ping"',
    'handler = "ping"'
  ].join("\n"));
  _ = Files.writeText(baseDir.join("Base.hx"), [
    'import materia.EditorHost;',
    'function ping():String {',
    '  _ = EditorHost.log("base-ok");',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n"));

  final loaded = switch SourceEditorExtensionLoader.loadPaths([rootA, rootB]) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPaths across two directories failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }
  Expect.equal(loaded.length, 2);
  Expect.equal(loaded[0].manifest().id, "multi.base");
  Expect.equal(loaded[1].manifest().id, "multi.dependent");

  final host = MockEditorHost();
  defer host.extensions.dispose();
  Expect.equal(loaded[0].executeCommand("multi.base.ping", host), true);
  Expect.equal(loaded[1].executeCommand("multi.dep.ping", host), true);
  Expect.equal(host.consoleLog.join(","), "base-ok,dependent-ok");
}

@:test function loadTimeValidationAndCapabilityEnforcement():Void {
  final root = Files.workingDirectory().join("build/tmp-cap-and-validate");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  // 1. Missing declared handler must fail immediately at load time.
  final typoDir = root.join("missing-handler");
  _ = Files.createDirectory(typoDir);
  _ = Files.writeText(typoDir.join("plugin.toml"), [
    'id = "test.missing-handler"',
    'apiVersion = 1',
    'source = "Typo.hx"',
    'targets = ["editor"]',
    '[[commands]]',
    'id = "test.typo"',
    'label = "Typo"',
    'handler = "doesNotExist"'
  ].join("\n"));
  _ = Files.writeText(typoDir.join("Typo.hx"), "function main():Void {}\n");
  switch SourceEditorExtensionLoader.loadPath(typoDir) {
    case Err(msg): Expect.equal(msg.contains("doesNotExist"), true);
    case Ok(list):
      for (ext in list) ext.dispose();
      Expect.fail("expected missing declared handler to fail at load time");
  }

  // 2. Declared capabilities restrict mutating RPCs while allowing permitted read RPCs.
  final capDir = root.join("readonly-plugin");
  _ = Files.createDirectory(capDir);
  _ = Files.writeText(capDir.join("plugin.toml"), [
    'id = "test.readonly"',
    'apiVersion = 1',
    'source = "ReadOnly.hx"',
    'targets = ["editor"]',
    'capabilities = ["scene.read"]',
    '[[commands]]',
    'id = "test.ro.read"',
    'label = "Read Scene"',
    'handler = "readScene"',
    '[[commands]]',
    'id = "test.ro.write"',
    'label = "Mutate Scene"',
    'handler = "mutateScene"'
  ].join("\n"));
  _ = Files.writeText(capDir.join("ReadOnly.hx"), [
    'import materia.EditorHost;',
    'function readScene():String {',
    '  _ = EditorHost.log("count=" + EditorHost.sceneObjectCount());',
    '  return "ok";',
    '}',
    'function mutateScene():String {',
    '  _ = EditorHost.selectObject("obj-1");',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n"));
  final loaded = switch SourceEditorExtensionLoader.loadPath(capDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(readonly-plugin) failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }
  final item = MockSceneItem("obj-1", "Bolt", "cad-part");
  final scene = MockSceneSurface([item]);
  defer scene.extensions.dispose();
  final host = MockEditorHost();
  defer host.extensions.dispose();
  host.attachedScene = scene;

  Expect.equal(loaded[0].executeCommand("test.ro.read", host), true);
  Expect.equal(host.consoleLog[host.consoleLog.length - 1], "count=1");
  Expect.equal(host.lastFailureMessage() == null, true);

  Expect.equal(loaded[0].executeCommand("test.ro.write", host), true);
  Expect.equal(scene.selectedId, "");
  Expect.equal((host.lastFailureMessage() ?? "").contains("scene.write"), true);
}

@:test function omittedAndEmptyCapabilitiesFailClosedByDefault():Void {
  final root = Files.workingDirectory().join("build/tmp-cap-fail-closed");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final cases = [
    {name: "omitted", extraToml: ""},
    {name: "empty", extraToml: 'capabilities = []\n'}
  ];
  for (entry in cases) {
    final dir = root.join(entry.name);
    _ = Files.createDirectory(dir);
    _ = Files.writeText(dir.join("plugin.toml"), [
      'id = "test.failclosed.${entry.name}"',
      'apiVersion = 1',
      'source = "NoCaps.hx"',
      'targets = ["editor"]',
      entry.extraToml + '[[commands]]',
      'id = "test.fc.benign"',
      'label = "Benign Calls"',
      'handler = "benign"',
      '[[commands]]',
      'id = "test.fc.list"',
      'label = "List Objects"',
      'handler = "listObjects"',
      '[[commands]]',
      'id = "test.fc.select"',
      'label = "Select Object"',
      'handler = "selectObject"'
    ].join("\n"));
    _ = Files.writeText(dir.join("NoCaps.hx"), [
      'import materia.EditorHost;',
      'function benign():String {',
      '  final id = EditorHost.extensionId();',
      '  final doc = EditorHost.documentLabel();',
      '  _ = EditorHost.log("benign:" + id + ":" + doc);',
      '  return "ok";',
      '}',
      'function listObjects():String {',
      '  _ = EditorHost.listSceneObjects();',
      '  return "ok";',
      '}',
      'function selectObject():String {',
      '  _ = EditorHost.selectObject("obj-1");',
      '  return "ok";',
      '}',
      'function main():Void {}'
    ].join("\n"));

    final loaded = switch SourceEditorExtensionLoader.loadPath(dir) {
      case Ok(list): list;
      case Err(err):
        Expect.fail('loadPath(${entry.name}) failed: $err');
        [];
    };
    defer {
      for (ext in loaded) ext.dispose();
    }
    final item = MockSceneItem("obj-1", "Bolt", "cad-part");
    final scene = MockSceneSurface([item]);
    defer scene.extensions.dispose();
    final host = MockEditorHost();
    defer host.extensions.dispose();
    host.attachedScene = scene;

    // Benign calls remain allowed without capabilities.
    Expect.equal(loaded[0].executeCommand("test.fc.benign", host), true);
    Expect.equal(host.consoleLog[host.consoleLog.length - 1], 'benign:test.failclosed.${entry.name}:');
    Expect.equal(host.lastFailureMessage() == null, true);

    // Privileged scene read/write calls must be denied when capabilities are omitted or empty.
    Expect.equal(loaded[0].executeCommand("test.fc.list", host), true);
    Expect.equal((host.lastFailureMessage() ?? "").contains("scene.read"), true);

    Expect.equal(loaded[0].executeCommand("test.fc.select", host), true);
    Expect.equal(scene.selectedId, "");
    Expect.equal((host.lastFailureMessage() ?? "").contains("scene.write"), true);
  }
}

@:test function extensionManagerAutoDiscoversUserDirIsolatesBrokenAndDrivesCommandsAndPanel():Void {
  final userDir = Files.workingDirectory().join("build/tmp-user-ext-dir");
  _ = Files.removeTree(userDir);
  _ = Files.createDirectory(userDir);
  defer _ = Files.removeTree(userDir);

  final goodDir = userDir.join("good-ext");
  final brokenDir = userDir.join("broken-ext");
  final headlessDir = userDir.join("headless-only");
  _ = Files.createDirectory(goodDir);
  _ = Files.createDirectory(brokenDir);
  _ = Files.createDirectory(headlessDir);

  _ = Files.writeText(goodDir.join("plugin.toml"), [
    'id = "user.good"',
    'version = "1.2.0"',
    'apiVersion = 1',
    'displayName = "Good User Ext"',
    'source = "Good.hx"',
    'targets = ["editor"]',
    '[[commands]]',
    'id = "user.good.ping"',
    'label = "Good Ping"',
    'handler = "ping"'
  ].join("\n"));
  _ = Files.writeText(goodDir.join("Good.hx"), [
    'import materia.EditorHost;',
    'function ping():String {',
    '  _ = EditorHost.log("good-v1");',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n"));

  _ = Files.writeText(brokenDir.join("plugin.toml"), [
    'id = "user.broken"',
    'apiVersion = 1',
    'source = "Broken.hx"',
    'targets = ["editor"]'
  ].join("\n"));
  _ = Files.writeText(brokenDir.join("Broken.hx"), "function broken( { }\n");

  _ = Files.writeText(headlessDir.join("plugin.toml"), [
    'id = "user.headless"',
    'apiVersion = 1',
    'source = "Headless.hx"',
    'targets = ["headless"]'
  ].join("\n"));
  _ = Files.writeText(headlessDir.join("Headless.hx"), "function main():Void {}\n");

  final orphan = userDir.join("orphan");
  _ = Files.createDirectory(orphan);
  _ = Files.writeText(orphan.join("plugin.toml"), [
    'id = "user.orphan"',
    'apiVersion = 1',
    'source = "Orphan.hx"',
    'dependsOn = ["user.absent"]'
  ].join("\n"));
  _ = Files.writeText(orphan.join("Orphan.hx"), "function main():Void {}\n");

  // Auto-discovery isolates dependency and compile failures while skipping headless-only extensions.
  final manager = SourceEditorExtensionManager.open([], null, true, userDir);
  defer manager.dispose();
  Expect.equal(manager.extensions.length, 1);
  Expect.equal(manager.extensions[0].manifest().id, "user.good");
  Expect.equal(manager.diagnostics().length, 2);
  Expect.equal(manager.diagnostics().any(d -> d.contains("user.broken")), true);
  Expect.equal(manager.diagnostics().any(d -> d.contains("user.orphan") && d.contains("user.absent")), true);

  final bundle = manager.applyTo(EditorPluginBundle.empty());
  final registry = bundle.createWorkbenches();
  final host = MockEditorHost();
  defer host.extensions.dispose();
  _ = registry.registerCommands(host.commands, host);

  Expect.equal(host.commands.execute("user.good.ping"), true);
  Expect.equal(host.consoleLog[host.consoleLog.length - 1], "good-v1");

  // Edit source on disk and trigger Extensions: Reload All via the editor command registry.
  _ = Files.writeText(goodDir.join("Good.hx"), [
    'import materia.EditorHost;',
    'function ping():String {',
    '  _ = EditorHost.log("good-v2");',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n"));
  Expect.equal(host.commands.execute(SourceEditorExtensionManager.CMD_RELOAD_ALL), true);
  Expect.equal(host.commands.execute("user.good.ping"), true);
  Expect.equal(host.consoleLog[host.consoleLog.length - 1], "good-v2");

  Expect.equal(manager.autoHotReload, true);
  Expect.equal(host.commands.execute(SourceEditorExtensionManager.CMD_TOGGLE_AUTO_RELOAD), true);
  Expect.equal(manager.autoHotReload, false);
  Expect.equal(manager.extensions[0].autoHotReload, false);

  Expect.equal(host.commands.execute(SourceEditorExtensionManager.CMD_SHOW_DIAGNOSTICS), true);
  Expect.equal((host.lastFailureMessage() ?? "").contains("user.broken"), true);

  // Per-extension disable persists to AppPreferences.store and detaches commands live; re-enable restores them.
  Expect.equal(manager.setExtensionEnabled("user.good", false, host), true);
  Expect.equal(manager.isExtensionEnabled("user.good"), false);
  Expect.equal(host.commands.get("user.good.ping") == null, true);
  final savedDisabled = host.preferences.store.getState(SourceEditorExtensionManager.DISABLED_STATE_KEY)?.asList();
  Expect.equal(savedDisabled != null && savedDisabled.length == 1 && savedDisabled[0].asText() == "user.good", true);
  Expect.equal(manager.setExtensionEnabled("user.good", true, host), true);
  Expect.equal(host.commands.get("user.good.ping") != null, true);

  // Dropping a new extension into userDir and running extensions.rescan loads and attaches it live.
  final freshDir = userDir.join("fresh-ext");
  _ = Files.createDirectory(freshDir);
  _ = Files.writeText(freshDir.join("plugin.toml"), [
    'id = "user.fresh"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'source = "Fresh.hx"',
    'targets = ["editor"]',
    '[[commands]]',
    'id = "user.fresh.hello"',
    'label = "Fresh Hello"',
    'handler = "hello"'
  ].join("\n"));
  _ = Files.writeText(freshDir.join("Fresh.hx"), [
    'import materia.EditorHost;',
    'function hello():String {',
    '  _ = EditorHost.log("fresh-live");',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n"));
  Expect.equal(host.commands.execute(SourceEditorExtensionManager.CMD_RESCAN), true);
  Expect.equal(manager.extensions.length, 2);
  Expect.equal(host.commands.execute("user.fresh.hello"), true);
  Expect.equal(host.consoleLog[host.consoleLog.length - 1], "fresh-live");

  // extensions.open-folder ensures directory existence and opens it via host.openExternalUrl.
  Expect.equal(host.commands.execute(SourceEditorExtensionManager.CMD_OPEN_FOLDER), true);
  Expect.equal(host.openedUrls.length, 1);
  Expect.equal(host.openedUrls[0], userDir.toString());

  Expect.equal(manager.buildPanelView(host) is Column, true);
}

private typedef UndoSnapshot = {
  final label:String;
  final before:Array<SceneObjectData>;
  final beforeSelection:String;
  final after:Array<SceneObjectData>;
  final afterSelection:String;
}

private class MockEditableSceneSurface implements SceneEditSurface {
  public final extensions = ExtensionMap();
  public final objectKinds = ObjectKindRegistry();
  public var selectedId:String {
    get return currentSelected;
  }
  public var highlightedObjects:Null<Array<String>> {
    get return highlightedValue;
  }
  public var diagnosticHighlights:Null<Map<String, String>> {
    get return diagnosticValue;
  }

  public final undoStack:Array<UndoSnapshot> = [];
  public final redoStack:Array<UndoSnapshot> = [];
  public var allowCreate:Bool = true;

  var currentRecords:Array<SceneObjectData>;
  var currentSelected:String = "";
  var highlightedValue:Null<Array<String>> = null;
  var diagnosticValue:Null<Map<String, String>> = null;
  var nextId:Int = 1;

  public function new(initial:Array<SceneObjectData>) {
    currentRecords = cloneList(initial);
  }

  public function undo():Bool {
    final entry = undoStack.pop();
    if (entry == null) return false;
    redoStack.push(entry);
    currentRecords = cloneList(entry.before);
    currentSelected = entry.beforeSelection;
    return true;
  }

  public function redo():Bool {
    final entry = redoStack.pop();
    if (entry == null) return false;
    undoStack.push(entry);
    currentRecords = cloneList(entry.after);
    currentSelected = entry.afterSelection;
    return true;
  }

  public function select(id:String):Bool {
    if (sceneObject(id) == null) return false;
    currentSelected = id;
    return true;
  }

  public function treeSelectionKey():String return currentSelected;

  public function isVisible(id:String):Bool {
    final found = sceneObject(id);
    return found != null && found.visible;
  }

  public function sceneObject(id:String):Null<SceneItemView> {
    for (record in currentRecords) {
      if (record.id == id) return toView(record);
    }
    return null;
  }

  public function sceneItems():Array<SceneItemView> return [for (record in currentRecords) toView(record)];

  public function records():Array<SceneObjectData> return cloneList(currentRecords);

  public function highlightObjects(ids:Null<Array<String>>):Void highlightedValue = ids;

  public function setDiagnosticHighlights(highlights:Null<Map<String, String>>):Void diagnosticValue = highlights;

  public function replaceGeneratedGeometry(_data:Array<SceneObjectData>,
      _geometry:Map<String, GeometryData>):Void {}

  public function commonProperties(_id:String, _prefix:String,
      _kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor> return [];

  @:borrowed public function nativeScene():Scene throw Exception("Mock editable scene has no native scene");
  public function objectNode(_id:String):Null<NodeId> return null;
  public function setObjectGeometryData(_id:String, _data:GeometryData):Void {}
  public function mapRuntimeNode(_node:NodeId, _objectId:String):Void {}
  public function unmapRuntimeNode(_node:NodeId):Void {}
  public function publishRender(_updatedNodes:Null<Array<NodeId>>, _physicsChanged:Bool = false):Void {}
  public function publishRuntimeNodes(_nodes:Array<NodeId>, ?_changes:ChangeSet):Void {}
  public function applyObjectPoses(_updates:Array<SceneObjectPoseUpdate>):Void {}

  public function canCreate():Bool return allowCreate;

  public function createDefault(kind:String, prefix:String, label:String,
      ?configure:(SceneObjectData) -> Void):Bool {
    if (!allowCreate) return false;
    final id = allocateSceneId(prefix);
    final record = objectKinds.require(kind).createDefaultRecord(id);
    if (configure != null) configure(record);
    return addSceneRecord(label, record);
  }

  public function addSceneRecord(label:String, record:SceneObjectData):Bool {
    final after = cloneList(currentRecords);
    after.push(cloneOne(record));
    return replaceRecordsWithUndo(label, after, record.id, 1024);
  }

  public function allocateSceneId(prefix:String):String {
    final id = '$prefix-$nextId';
    nextId++;
    return id;
  }

  public function objectRecord(id:String):Null<SceneObjectData> {
    for (record in currentRecords) {
      if (record.id == id) return cloneOne(record);
    }
    return null;
  }

  public function replaceRecordsWithUndo(label:String, after:Array<SceneObjectData>, selection:String,
      _cost:Int):Bool {
    undoStack.push({
      label: label,
      before: cloneList(currentRecords),
      beforeSelection: currentSelected,
      after: cloneList(after),
      afterSelection: selection
    });
    redoStack.truncate(0);
    currentRecords = cloneList(after);
    currentSelected = selection;
    return true;
  }

  public function partCollisionBounds(_id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}> return null;
  public function setAssemblyOccurrenceTransforms(_transforms:Array<SceneOccurrenceTransform>):Void {}
  public function refreshSelectionRevision():Void {}

  static function toView(record:SceneObjectData):SceneItemView {
    final item = MockSceneItem(record.id, record.label, record.type);
    item.x = record.x;
    item.y = record.y;
    item.z = record.z;
    item.width = record.width;
    item.height = record.height;
    item.depth = record.depth;
    item.red = record.red;
    item.green = record.green;
    item.blue = record.blue;
    item.visible = record.visible;
    item.extensions = SceneObjectData.copyExtensions(record.extensions);
    return item;
  }

  static function cloneList(list:Array<SceneObjectData>):Array<SceneObjectData>
    return [for (record in list) record.clone()];

  static function cloneOne(source:SceneObjectData):SceneObjectData return source.clone();
}

@:service
private interface MockDomainCadService {
  @:readOnly
  @:name("cad.ping")
  function ping(tag:String):Result<String, String>;

  @:name("aec.check_tag")
  function checkTag(tag:String):Result<String, String>;

  @:readOnly
  @:name("fea.solve")
  function solveFea(mesh:String):Result<String, String>;
}

private class MockDomainCadHandler implements MockDomainCadService {
  public function new() {}

  public function ping(tag:String):Result<String, String> return Ok('cad-pong:$tag');

  public function checkTag(tag:String):Result<String, String> return Ok('aec-ok:$tag');

  public function solveFea(mesh:String):Result<String, String> return Ok('fea-solved:$mesh');
}

private class MockDomainServicesRegistry implements DomainServicesHost {
  final entries:Array<{domain:String, build:() -> Array<ServiceMethodInfo>}> = [];

  public function new() {}

  public function registerDomain(domain:String, escaping build:() -> Array<ServiceMethodInfo>):Void {
    entries.push({domain: domain, build: build});
  }

  public function methods():Array<ServiceMethodInfo> {
    final out:Array<ServiceMethodInfo> = [];
    for (entry in entries) {
      for (method in entry.build()) out.push(method);
    }
    return out;
  }

  public function domains():Array<String> return [for (entry in entries) entry.domain];
}

@:test function undoSafeSceneMutationsAndDomainServiceDispatch():Void {
  final root = Files.workingDirectory().join("build/tmp-scene-mutations-and-domains");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final extDir = root.join("authoring-ext");
  _ = Files.createDirectory(extDir);
  _ = Files.writeText(extDir.join("plugin.toml"), [
    'id = "test.scene.authoring"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'source = "Authoring.hx"',
    'targets = ["editor"]',
    'capabilities = ["scene.read", "scene.write", "cad.service"]',
    '[[commands]]',
    'id = "test.author.workflow"',
    'label = "Run Authoring Workflow"',
    'handler = "runWorkflow"',
    '[[commands]]',
    'id = "test.author.denied-aec"',
    'label = "Call Denied AEC Service"',
    'handler = "callDeniedAec"'
  ].join("\n"));
  _ = Files.writeText(extDir.join("Authoring.hx"), [
    'import materia.EditorHost;',
    'function runWorkflow():String {',
    '  final id = EditorHost.createObject("rectangle", "Base Plate", 1.5, 2.0, 0.25);',
    '  _ = EditorHost.renameObject(id, "Renamed Plate");',
    '  _ = EditorHost.setObjectTransform(id, 3.0, 4.0, 0.5);',
    '  _ = EditorHost.setObjectDimensions(id, 2.4, 1.8, 0.2);',
    '  _ = EditorHost.setObjectColor(id, 0.9, 0.2, 0.1);',
    '  _ = EditorHost.setObjectVisibility(id, false);',
    '  _ = EditorHost.setObjectMetadata(id, "ext.tag", "machined");',
    '  final meta = EditorHost.objectMetadata(id, "ext.tag") ?? "";',
    '  final dupId = EditorHost.duplicateObject(id);',
    '  _ = EditorHost.deleteObject(dupId);',
    '  final services = EditorHost.availableDomainServices();',
    '  final cadReply = EditorHost.callService("cad.ping", "{\\"tag\\":\\"plate\\"}");',
    '  _ = EditorHost.log("id=" + id + "|dup=" + dupId + "|meta=" + meta + "|services=" + services.join(",") + "|cad=" + cadReply);',
    '  return "ok";',
    '}',
    'function callDeniedAec():String {',
    '  _ = EditorHost.callService("aec.check_tag", "{\\"tag\\":\\"roof\\"}");',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n"));

  final loaded = switch SourceEditorExtensionLoader.loadPath(extDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(authoring-ext) failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }

  final scene = MockEditableSceneSurface([]);
  defer scene.extensions.dispose();
  final host = MockEditorHost();
  defer host.extensions.dispose();
  host.attachedScene = scene;

  final domainRegistry = MockDomainServicesRegistry();
  final domainHandler = MockDomainCadHandler();
  domainRegistry.registerDomain("mock", () -> ServiceDispatch.of<MockDomainCadService>(domainHandler));
  host.extensions.set<DomainServicesHost>(HostServices.DOMAIN_SERVICES, domainRegistry);

  // Full undoable authoring + CAD domain RPC workflow succeeds.
  Expect.equal(loaded[0].executeCommand("test.author.workflow", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(scene.sceneItems().length, 1);
  final created = scene.objectRecord("rectangle-1");
  Expect.equal(created != null, true);
  Expect.equal(created?.label ?? "", "Renamed Plate");
  Expect.equal(created?.x ?? 0.0, 3.0);
  Expect.equal(created?.y ?? 0.0, 4.0);
  Expect.equal(created?.z ?? 0.0, 0.5);
  Expect.equal(created?.width ?? 0.0, 2.4);
  Expect.equal(created?.height ?? 0.0, 1.8);
  Expect.equal(created?.depth ?? 0.0, 0.2);
  Expect.equal(created?.red ?? 0.0, 0.9);
  Expect.equal(created?.visible ?? true, false);
  Expect.equal(created?.extension("ext.tag") ?? "", "machined");
  Expect.equal(scene.undoStack.length, 9);
  Expect.equal(host.recordedEdits.length, 9);

  final summaryLog = host.consoleLog[host.consoleLog.length - 1];
  Expect.equal(summaryLog.contains("id=rectangle-1"), true);
  Expect.equal(summaryLog.contains("dup=rectangle-2"), true);
  Expect.equal(summaryLog.contains("meta=machined"), true);
  Expect.equal(summaryLog.contains("services=aec.check_tag,cad.ping,fea.solve"), true);
  Expect.equal(summaryLog.contains("cad-pong:plate"), true);

  // Undo/Redo walks back and reapplies every edit cleanly.
  Expect.equal(scene.undo(), true); // undo deleteObject(rectangle-2)
  Expect.equal(scene.sceneItems().length, 2);
  Expect.equal(scene.redo(), true); // redo deleteObject(rectangle-2)
  Expect.equal(scene.sceneItems().length, 1);
  while (scene.undo()) {}
  Expect.equal(scene.sceneItems().length, 0);
  while (scene.redo()) {}
  Expect.equal(scene.sceneItems().length, 1);
  Expect.equal(scene.objectRecord("rectangle-1")?.label ?? "", "Renamed Plate");

  // Unpermitted AEC domain service is denied fail-closed.
  Expect.equal(loaded[0].executeCommand("test.author.denied-aec", host), true);
  Expect.equal((host.lastFailureMessage() ?? "").contains("aec.service"), true);

  // Locked document prevents scene mutations without pushing undo entries.
  final editsBeforeLock = scene.undoStack.length;
  host.editable = false;
  Expect.equal(loaded[0].executeCommand("test.author.workflow", host), true);
  Expect.equal(scene.undoStack.length, editsBeforeLock);
  Expect.equal((host.lastFailureMessage() ?? "").contains("Scene cannot be edited"), true);
}

@:test function stagedSceneEditBatchCommitsSingleUndoStepAndRollsBackOnError():Void {
  final root = Files.workingDirectory().join("build/tmp-scene-edit-batch");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final extDir = root.join("batch-ext");
  _ = Files.createDirectory(extDir);
  _ = Files.writeText(extDir.join("plugin.toml"), [
    'id = "test.scene.batch"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'source = "Batch.hx"',
    'targets = ["editor"]',
    'capabilities = ["scene.read", "scene.write"]',
    '[[commands]]',
    'id = "test.batch.commit"',
    'label = "Build Array"',
    'handler = "buildArray"',
    '[[commands]]',
    'id = "test.batch.cancel"',
    'label = "Cancel Draft"',
    'handler = "cancelDraft"',
    '[[commands]]',
    'id = "test.batch.abort"',
    'label = "Abort Mid-Batch"',
    'handler = "abortMidBatch"',
    '[[commands]]',
    'id = "test.batch.denied-fea"',
    'label = "Denied FEA"',
    'handler = "deniedFea"'
  ].join("\n"));
  _ = Files.writeText(extDir.join("Batch.hx"), [
    'import materia.EditorHost;',
    'function buildArray():String {',
    '  _ = EditorHost.beginSceneEditBatch("Build Mounting Array");',
    '  final a = EditorHost.createObject("rectangle", "Mount A", 0.0, 0.0, 0.0);',
    '  _ = EditorHost.setObjectDimensions(a, 1.0, 0.5, 0.2);',
    '  _ = EditorHost.setObjectMetadata(a, "group", "mounts");',
    '  final b = EditorHost.createObject("rectangle", "Mount B", 2.0, 0.0, 0.0);',
    '  _ = EditorHost.setObjectColor(b, 0.1, 0.8, 0.2);',
    '  final stagedCount = EditorHost.sceneObjectCount();',
    '  final stagedTag = EditorHost.objectMetadata(a, "group") ?? "";',
    '  final committed = EditorHost.commitSceneEditBatch();',
    '  _ = EditorHost.log("staged=" + stagedCount + "|tag=" + stagedTag + "|committed=" + committed);',
    '  return "ok";',
    '}',
    'function cancelDraft():String {',
    '  _ = EditorHost.beginSceneEditBatch("Scratch");',
    '  _ = EditorHost.createObject("rectangle", "Temp", 5.0, 0.0, 0.0);',
    '  _ = EditorHost.cancelSceneEditBatch();',
    '  return "ok";',
    '}',
    'function abortMidBatch():String {',
    '  _ = EditorHost.beginSceneEditBatch("Failing Batch");',
    '  _ = EditorHost.createObject("rectangle", "Orphan", 9.0, 0.0, 0.0);',
    '  _ = EditorHost.renameObject("missing-id", "Boom");',
    '  return "ok";',
    '}',
    'function deniedFea():String {',
    '  _ = EditorHost.callService("fea.solve", "{\\"mesh\\":\\"beam\\"}");',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n"));

  final loaded = switch SourceEditorExtensionLoader.loadPath(extDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(batch-ext) failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }

  final scene = MockEditableSceneSurface([]);
  defer scene.extensions.dispose();
  final host = MockEditorHost();
  defer host.extensions.dispose();
  host.attachedScene = scene;

  final domainRegistry = MockDomainServicesRegistry();
  final domainHandler = MockDomainCadHandler();
  domainRegistry.registerDomain("mock", () -> ServiceDispatch.of<MockDomainCadService>(domainHandler));
  host.extensions.set<DomainServicesHost>(HostServices.DOMAIN_SERVICES, domainRegistry);

  // 1. Staged batch commits multiple creates and property edits as ONE single undo step.
  Expect.equal(loaded[0].executeCommand("test.batch.commit", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(scene.sceneItems().length, 2);
  Expect.equal(scene.undoStack.length, 1);
  Expect.equal(scene.undoStack[0].label, "Build Mounting Array");
  Expect.equal(host.consoleLog[host.consoleLog.length - 1], "staged=2|tag=mounts|committed=true");

  // Single undo removes both objects; single redo restores both with metadata & color.
  Expect.equal(scene.undo(), true);
  Expect.equal(scene.sceneItems().length, 0);
  Expect.equal(scene.redo(), true);
  Expect.equal(scene.sceneItems().length, 2);
  Expect.equal(scene.objectRecord("rectangle-1")?.extension("group") ?? "", "mounts");
  Expect.equal(scene.objectRecord("rectangle-2")?.green ?? 0.0, 0.8);

  // 2. Explicit cancel leaves scene and undo stack untouched.
  Expect.equal(loaded[0].executeCommand("test.batch.cancel", host), true);
  Expect.equal(scene.sceneItems().length, 2);
  Expect.equal(scene.undoStack.length, 1);

  // 3. Failure mid-batch auto-cancels the batch on callback exit so no staged state leaks.
  Expect.equal(loaded[0].executeCommand("test.batch.abort", host), true);
  Expect.equal(scene.sceneItems().length, 2);
  Expect.equal(scene.undoStack.length, 1);
  Expect.equal((host.lastFailureMessage() ?? "").contains("missing-id"), true);

  // Subsequent batch starts cleanly without "already active" error.
  host.failures.truncate(0);
  Expect.equal(loaded[0].executeCommand("test.batch.cancel", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);

  // 4. Unlisted dotted domain ("fea.solve" even though @:readOnly) fails closed requiring "fea.service".
  Expect.equal(loaded[0].executeCommand("test.batch.denied-fea", host), true);
  Expect.equal((host.lastFailureMessage() ?? "").contains("fea.service"), true);
}

@:test function viewportOverlaysEnforceCapabilityAndAutoClearOnDisable():Void {
  final root = Files.workingDirectory().join("build/tmp-viewport-overlays");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final deniedDir = root.join("no-overlay-cap");
  final allowedDir = root.join("with-overlay-cap");
  _ = Files.createDirectory(deniedDir);
  _ = Files.createDirectory(allowedDir);

  final overlaySrc = [
    'import materia.EditorHost;',
    'import materia.EditorHost.EditorOverlayPrimitive;',
    'function draw():String {',
    '  _ = EditorHost.setViewportOverlays([',
    '    Line({x: 0.0, y: 0.0, z: 0.0}, {x: 1.0, y: 0.0, z: 0.0}, "1.0m", {red: 0.2, green: 0.8, blue: 1.0, alpha: 1.0}, 2.0),',
    '    Box({x: 0.5, y: 0.5, z: 0.0}, {x: 1.0, y: 1.0, z: 0.5}, null, null, null),',
    '    Point({x: 1.0, y: 0.0, z: 0.0}, 4.0, "End", {red: 1.0, green: 0.4, blue: 0.2, alpha: 1.0}),',
    '    Label({x: 0.0, y: 1.0, z: 0.0}, "Origin", null)',
    '  ]);',
    '  return "ok";',
    '}',
    'function drawInvalid():String {',
    '  _ = EditorHost.setViewportOverlays([',
    '    Point({x: Math.NaN, y: 0.0, z: 0.0}, null, "Bad", null)',
    '  ]);',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n");

  _ = Files.writeText(deniedDir.join("plugin.toml"), [
    'id = "test.overlay.denied"',
    'apiVersion = 1',
    'source = "Overlay.hx"',
    'targets = ["editor"]',
    'capabilities = ["scene.read"]',
    '[[commands]]',
    'id = "test.overlay.denied.draw"',
    'label = "Draw"',
    'handler = "draw"'
  ].join("\n"));
  _ = Files.writeText(deniedDir.join("Overlay.hx"), overlaySrc);

  _ = Files.writeText(allowedDir.join("plugin.toml"), [
    'id = "test.overlay.allowed"',
    'apiVersion = 1',
    'source = "Overlay.hx"',
    'targets = ["editor"]',
    'capabilities = ["scene.overlay"]',
    '[[commands]]',
    'id = "test.overlay.allowed.draw"',
    'label = "Draw"',
    'handler = "draw"',
    '[[commands]]',
    'id = "test.overlay.allowed.invalid"',
    'label = "Draw Invalid"',
    'handler = "drawInvalid"'
  ].join("\n"));
  _ = Files.writeText(allowedDir.join("Overlay.hx"), overlaySrc);

  final deniedList = switch SourceEditorExtensionLoader.loadPath(deniedDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(denied) failed: $err');
      [];
  };
  final allowedList = switch SourceEditorExtensionLoader.loadPath(allowedDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(allowed) failed: $err');
      [];
  };
  defer {
    for (ext in deniedList) ext.dispose();
    for (ext in allowedList) ext.dispose();
  }

  final host = MockEditorHost();
  defer host.extensions.dispose();

  // Without scene.overlay capability, setViewportOverlays fails closed.
  Expect.equal(deniedList[0].executeCommand("test.overlay.denied.draw", host), true);
  Expect.equal((host.lastFailureMessage() ?? "").contains("scene.overlay"), true);
  Expect.equal(deniedList[0].viewportOverlayLayer().count(), 0);

  // With scene.overlay capability, typed enum primitives are stored and contributed via WorkbenchRegistry.
  host.failures.truncate(0);
  final keyBefore = allowedList[0].viewportOverlayLayer().key();
  Expect.equal(allowedList[0].executeCommand("test.overlay.allowed.draw", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(allowedList[0].viewportOverlayLayer().count(), 4);
  Expect.equal(allowedList[0].viewportOverlayLayer().key() != keyBefore, true);

  final snap = allowedList[0].viewportOverlayLayer().snapshot();
  switch snap[0] {
    case Line(start, end, label, color, thickness):
      Expect.equal(start.x, 0.0);
      Expect.equal(end.x, 1.0);
      Expect.equal(label ?? "", "1.0m");
      Expect.equal(color != null && color.green == 0.8, true);
      Expect.equal(thickness ?? 0.0, 2.0);
    default: Expect.fail("expected Line overlay primitive");
  }
  switch snap[1] {
    case Box(center, size, label, color, thickness):
      Expect.equal(center.x, 0.5);
      Expect.equal(size.z, 0.5);
      Expect.equal(label == null, true);
      Expect.equal(color == null, true);
      Expect.equal(thickness == null, true);
    default: Expect.fail("expected Box overlay primitive");
  }
  switch snap[2] {
    case Point(position, radius, label, color):
      Expect.equal(position.x, 1.0);
      Expect.equal(radius ?? 0.0, 4.0);
      Expect.equal(label ?? "", "End");
      Expect.equal(color != null && color.red == 1.0, true);
    default: Expect.fail("expected Point overlay primitive");
  }
  switch snap[3] {
    case Label(position, text, color):
      Expect.equal(position.y, 1.0);
      Expect.equal(text, "Origin");
      Expect.equal(color == null, true);
    default: Expect.fail("expected Label overlay primitive");
  }

  // Non-finite overlay coordinates are rejected cleanly on both guest JSON encoding and direct host validation.
  Expect.equal(allowedList[0].executeCommand("test.overlay.allowed.invalid", host), true);
  Expect.equal(host.lastFailureMessage() != null, true);
  Expect.equal(allowedList[0].viewportOverlayLayer().count(), 4);

  final directHost = SourceEditorInstanceHost("test.direct.overlay", []);
  defer directHost.dispose();
  switch directHost.setViewportOverlays([
    EditorOverlayPrimitive.Point(EditorOverlayVec3(Math.NaN, 0.0, 0.0), null, "Bad", null)
  ]) {
    case Err(msg): Expect.equal(msg.contains("finite"), true);
    case Ok(_): Expect.fail("expected non-finite Point position to fail validation");
  }
  switch directHost.setViewportOverlays([
    EditorOverlayPrimitive.Line(EditorOverlayVec3(0.0, 0.0, 0.0), EditorOverlayVec3(1.0, 0.0, 0.0), null,
      EditorOverlayColor(0.2, 0.8, 1.0, Math.POSITIVE_INFINITY), 2.0)
  ]) {
    case Err(msg): Expect.equal(msg.contains("finite"), true);
    case Ok(_): Expect.fail("expected non-finite color channel to fail validation");
  }
  switch directHost.setViewportOverlays([
    EditorOverlayPrimitive.Box(EditorOverlayVec3(0.0, 0.0, 0.0), EditorOverlayVec3(1.0, 1.0, 1.0), null, null,
      Math.NEGATIVE_INFINITY)
  ]) {
    case Err(msg): Expect.equal(msg.contains("finite"), true);
    case Ok(_): Expect.fail("expected non-finite thickness to fail validation");
  }
  Expect.equal(directHost.overlayLayer.count(), 0);

  // Generated guest SDK preserves original named types and deduplicates shared typedefs.
  final sdk = SourceEditorExtensionHost.generateSdkSource();
  Expect.equal(sdk.contains("enum EditorOverlayPrimitive {"), true);
  Expect.equal(sdk.contains("SetViewportOverlaysPrimitivesInputItem"), false);
  Expect.equal(sdk.split("typedef EditorOverlayVec3 =").length - 1, 1);
  Expect.equal(sdk.split("typedef EditorOverlayColor =").length - 1, 1);
  Expect.equal(sdk.split("typedef EditorSceneObjectSummary =").length - 1, 1);
  Expect.equal(sdk.contains('JsonField("kind", JsonValue.Text("line"))'), true);
  Expect.equal(sdk.contains('JsonField("kind", JsonValue.Text("box"))'), true);
  Expect.equal(sdk.contains('JsonField("kind", JsonValue.Text("point"))'), true);
  Expect.equal(sdk.contains('JsonField("kind", JsonValue.Text("label"))'), true);

  final bundle = SourceEditorExtensionLoader.applyTo(EditorPluginBundle.empty(), allowedList);
  final registry = bundle.createWorkbenches();
  final overlays = registry.collectViewportOverlays(app.core
    .workbench.Workbench.WorkbenchContext(WorkbenchDescriptor.WorkbenchDomain.All));
  Expect.equal(overlays.length, 1);

  // Disabling the extension automatically clears its 3D viewport overlays.
  allowedList[0].setEnabled(false);
  Expect.equal(allowedList[0].viewportOverlayLayer().count(), 0);
}

private class MockBuiltinExtension implements EditorExtension {
  public function new(final id:String) {}

  public function manifest():EditorExtensionManifest return EditorExtensionManifest(id, "1.0.0", "Built-in", []);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle;
}

@:test function liveRescannedExtensionsReceiveOverlaysLifecycleAndResolveBuiltinDeps():Void {
  final userDir = Files.workingDirectory().join("build/tmp-rescan-lifecycle-overlays");
  _ = Files.removeTree(userDir);
  _ = Files.createDirectory(userDir);
  defer _ = Files.removeTree(userDir);

  final startupDir = userDir.join("startup-ext");
  _ = Files.createDirectory(startupDir);
  _ = Files.writeText(startupDir.join("plugin.toml"), [
    'id = "user.startup.hooks"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'source = "Startup.hx"',
    'targets = ["editor"]',
    '[[commands]]',
    'id = "user.startup.ping"',
    'label = "Startup Ping"',
    'handler = "ping"'
  ].join("\n"));
  _ = Files.writeText(startupDir.join("Startup.hx"), [
    'import materia.EditorHost;',
    'function ping():String return "ok";',
    'function onFrameUpdate():Void { _ = EditorHost.log("startup:frame"); }',
    'function onDocumentChanged():Void { _ = EditorHost.log("startup:doc"); }',
    'function onDispose():Void { _ = EditorHost.log("startup:dispose"); }',
    'function main():Void {}'
  ].join("\n"));

  final baseBundle = EditorPluginBundle.empty().withExtension(MockBuiltinExtension("builtin.cad"));
  final manager = SourceEditorExtensionManager.open([], baseBundle, true, userDir);
  defer manager.dispose();
  Expect.equal(manager.extensions.length, 1);

  final composed = manager.applyTo(baseBundle);
  final registry = composed.createWorkbenches();
  final host = MockEditorHost();
  defer host.extensions.dispose();
  _ = registry.registerCommands(host.commands, host);

  // Collect viewport overlays ONCE at startup (same lifecycle as PresentationViewportController.configure).
  final collectedOverlays = registry.collectViewportOverlays(app.core
    .workbench.Workbench.WorkbenchContext(WorkbenchDescriptor.WorkbenchDomain.All));
  Expect.equal(collectedOverlays.length, 2); // manager live overlay group + startup extension overlay
  final startupKeySnapshot = [for (layer in collectedOverlays) layer.key()].join("||");

  // Drop a new extension depending on built-in "builtin.cad" with overlays and lifecycle hooks.
  final liveDir = userDir.join("live-ext");
  _ = Files.createDirectory(liveDir);
  _ = Files.writeText(liveDir.join("plugin.toml"), [
    'id = "user.live.hooks"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'source = "Live.hx"',
    'targets = ["editor"]',
    'dependsOn = ["builtin.cad"]',
    'capabilities = ["scene.overlay"]',
    '[[commands]]',
    'id = "user.live.draw"',
    'label = "Live Draw"',
    'handler = "draw"'
  ].join("\n"));
  _ = Files.writeText(liveDir.join("Live.hx"), [
    'import materia.EditorHost;',
    'import materia.EditorHost.EditorOverlayPrimitive;',
    'function draw():String {',
    '  _ = EditorHost.setViewportOverlays([',
    '    Point({x: 1.0, y: 2.0, z: 3.0}, 3.0, "Live", {red: 0.2, green: 0.9, blue: 0.4, alpha: 1.0})',
    '  ]);',
    '  return "ok";',
    '}',
    'function onFrameUpdate():Void { _ = EditorHost.log("live:frame"); }',
    'function onDocumentChanged():Void { _ = EditorHost.log("live:doc"); }',
    'function onDispose():Void { _ = EditorHost.log("live:dispose"); }',
    'function main():Void {}'
  ].join("\n"));

  Expect.equal(host.commands.execute(SourceEditorExtensionManager.CMD_RESCAN), true);
  Expect.equal(manager.extensions.length, 2);
  Expect.equal(manager.diagnostics().length, 0);

  // Live-rescanned extension overlays invalidate the already-collected startup overlay stack without reconfigure.
  final afterRescanKey = [for (layer in collectedOverlays) layer.key()].join("||");
  Expect.equal(afterRescanKey != startupKeySnapshot, true);
  Expect.equal(host.commands.execute("user.live.draw"), true);
  Expect.equal(manager.extensions[1].viewportOverlayLayer().count(), 1);
  final afterDrawKey = [for (layer in collectedOverlays) layer.key()].join("||");
  Expect.equal(afterDrawKey != afterRescanKey, true);

  // Frame, document, and dispose lifecycle hooks fire once for startup AND once for live-rescanned extensions.
  host.consoleLog.truncate(0);
  registry.updateFrame(host);
  registry.notifyDocumentChanged(host);
  registry.disposeWorkbenches(host);
  Expect.equal(host.consoleLog.count(entry -> entry == "startup:frame"), 1);
  Expect.equal(host.consoleLog.count(entry -> entry == "startup:doc"), 1);
  Expect.equal(host.consoleLog.count(entry -> entry == "startup:dispose"), 1);
  Expect.equal(host.consoleLog.count(entry -> entry == "live:frame"), 1);
  Expect.equal(host.consoleLog.count(entry -> entry == "live:doc"), 1);
  Expect.equal(host.consoleLog.count(entry -> entry == "live:dispose"), 1);
}

@:test function dockPanelsAvoidDoubleScrollViewWrapping():Void {
  final root = Files.workingDirectory().join("build/tmp-panel-scroll-wrap");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final extDir = root.join("scroll-check");
  _ = Files.createDirectory(extDir);
  _ = Files.writeText(extDir.join("plugin.toml"), [
    'id = "test.panel.scroll"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'source = "ScrollPanels.hx"',
    'targets = ["editor"]',
    '[[panels]]',
    'id = "col-panel"',
    'title = "Column Panel"',
    'handler = "renderCol"',
    '[[panels]]',
    'id = "scroll-panel"',
    'title = "Scroll Panel"',
    'handler = "renderScroll"'
  ].join("\n"));
  _ = Files.writeText(extDir.join("ScrollPanels.hx"), [
    'import haxeon.ui.PluginUi;',
    'import haxeon.ui.widgets.Keyed;',
    'import haxeon.ui.widgets.layout.Column;',
    'import haxeon.ui.widgets.scroll.ScrollView;',
    'import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;',
    'import haxeon.ui.widgets.text.Text;',
    'function renderCol():String {',
    '  return PluginUi.render(Column([Keyed("t", Text("plain column"))]), "col-panel");',
    '}',
    'function renderScroll():String {',
    '  return PluginUi.render(ScrollView(Column([Keyed("t", Text("inner scroll"))]), null, ScrollAxis.Vertical), "scroll-panel");',
    '}',
    'function main():Void {}'
  ].join("\n"));

  final loaded = switch SourceEditorExtensionLoader.loadPath(extDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(scroll-check) failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }
  final host = MockEditorHost();
  defer host.extensions.dispose();

  final colDockView = loaded[0].buildDockPanelView("col-panel", host);
  final colScroll = colDockView as? ScrollView;
  Expect.equal(colScroll != null, true);
  Expect.equal(colScroll?.child?.view is Column, true);

  final scrollDockView = loaded[0].buildDockPanelView("scroll-panel", host);
  final outerScroll = scrollDockView as? ScrollView;
  Expect.equal(outerScroll != null, true);
  Expect.equal(outerScroll?.child?.view is ScrollView, false);
  Expect.equal(outerScroll?.child?.view is Column, true);
}

@:test function dualTargetExtensionUsesSharedMateriaHostInDesktop():Void {
  final root = Files.workingDirectory().join("build/tmp-dual-host-desktop");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final extDir = root.join("dual-ext");
  _ = Files.createDirectory(extDir);
  _ = Files.writeText(extDir.join("plugin.toml"), [
    'id = "acme.dual-shared"',
    'version = "0.1.0"',
    'apiVersion = 1',
    'displayName = "Dual Shared"',
    'source = "DualShared.hx"',
    'targets = ["editor", "headless"]',
    'capabilities = ["cad.service"]',
    'commandDomain = "acme"',
    '[[commands]]',
    'id = "acme.dual-shared.run"',
    'name = "acme.run"',
    'label = "Dual Shared: Run"',
    'handler = "runCommand"',
    '[[panels]]',
    'id = "dual-shared-panel"',
    'title = "Dual Shared"',
    'handler = "renderPanel"'
  ].join("\n"));
  _ = Files.writeText(extDir.join("DualShared.hx"), [
    'import materia.Host;',
    'function runCommand():String {',
    '  final extId = Host.extensionId();',
    '  final reply = Host.callService("cad.ping", "{\\"tag\\":\\"dual\\"}");',
    '  _ = Host.log("dual:" + extId + ":" + reply);',
    '  return \'{"ok":true,"id":"\' + extId + \'"}\';',
    '}',
    'function renderPanel():String {',
    '  return "Dual Shared ready (" + Host.extensionId() + ")";',
    '}',
    'function main():Void {}'
  ].join("\n"));

  final loaded = switch SourceEditorExtensionLoader.loadPath(extDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(dual-ext) failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }
  final host = MockEditorHost();
  defer host.extensions.dispose();
  final domainRegistry = MockDomainServicesRegistry();
  final domainHandler = MockDomainCadHandler();
  domainRegistry.registerDomain("mock", () -> ServiceDispatch.of<MockDomainCadService>(domainHandler));
  host.extensions.set<DomainServicesHost>(HostServices.DOMAIN_SERVICES, domainRegistry);

  Expect.equal(loaded[0].executeCommand("acme.dual-shared.run", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(loaded[0].logs().length, 1);
  Expect.equal(loaded[0].logs()[0].contains("dual:acme.dual-shared:"), true);
  Expect.equal(loaded[0].logs()[0].contains("cad-pong:dual"), true);

  final panelView = loaded[0].buildPanelView("dual-shared-panel", host);
  final textView = panelView as? Text;
  Expect.equal(textView != null, true);
  Expect.equal(textView == null ? "" : textView.value.text, "Dual Shared ready (acme.dual-shared)");

  final dockView = loaded[0].buildDockPanelView("dual-shared-panel", host);
  final dockScroll = dockView as? ScrollView;
  Expect.equal(dockScroll != null, true);
  Expect.equal(dockScroll?.child?.view is Text, true);
}

@:test function pointPickEnforcesCapabilityDeliversTypedPointAndAutoCancelsOnDisable():Void {
  final root = Files.workingDirectory().join("build/tmp-point-pick");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final deniedDir = root.join("no-pick-cap");
  final allowedDir = root.join("with-pick-cap");
  _ = Files.createDirectory(deniedDir);
  _ = Files.createDirectory(allowedDir);

  final pickSrc = [
    'import materia.EditorHost;',
    'import materia.EditorHost.EditorOverlayPrimitive;',
    'import materia.EditorHost.EditorPickedPoint;',
    'class PickState {',
    '  public static var pickCount:Int = 0;',
    '  public static var cancelCount:Int = 0;',
    '}',
    'function startSingle():String {',
    '  _ = EditorHost.beginPointPick("Pick anchor", "onPointPicked", "onPickCancelled", false);',
    '  return "ok";',
    '}',
    'function startContinuous():String {',
    '  _ = EditorHost.beginPointPick("Pick chain", "onPointPicked", "onPickCancelled", true);',
    '  return "ok";',
    '}',
    'function stopPick():String {',
    '  final cancelled = EditorHost.cancelPointPick();',
    '  _ = EditorHost.log("cancelPointPick=" + cancelled);',
    '  return "ok";',
    '}',
    'function reportStats():String {',
    '  final active = EditorHost.isPointPickActive();',
    '  _ = EditorHost.log("stats:" + PickState.pickCount + ":" + PickState.cancelCount + ":" + active);',
    '  return "ok";',
    '}',
    'function onPointPicked():String {',
    '  PickState.pickCount++;',
    '  final pt:Null<EditorPickedPoint> = EditorHost.lastPickedPoint();',
    '  if (pt != null) {',
    '    _ = EditorHost.setViewportOverlays([',
    '      Point({x: pt.x, y: pt.y, z: pt.z}, 5.0, pt.objectId, null)',
    '    ]);',
    '    _ = EditorHost.log("picked:" + pt.objectId + ":" + pt.x + "," + pt.y + "," + pt.z);',
    '  }',
    '  return "ok";',
    '}',
    'function onPickCancelled():String {',
    '  PickState.cancelCount++;',
    '  _ = EditorHost.log("cancelled:" + PickState.cancelCount);',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n");

  _ = Files.writeText(deniedDir.join("plugin.toml"), [
    'id = "test.pick.denied"',
    'apiVersion = 1',
    'source = "Pick.hx"',
    'targets = ["editor"]',
    'capabilities = ["scene.read"]',
    '[[commands]]',
    'id = "test.pick.denied.start"',
    'label = "Start Pick"',
    'handler = "startSingle"'
  ].join("\n"));
  _ = Files.writeText(deniedDir.join("Pick.hx"), pickSrc);

  _ = Files.writeText(allowedDir.join("plugin.toml"), [
    'id = "test.pick.allowed"',
    'apiVersion = 1',
    'source = "Pick.hx"',
    'targets = ["editor"]',
    'capabilities = ["scene.pick", "scene.overlay"]',
    '[[commands]]',
    'id = "test.pick.single"',
    'label = "Start Single Pick"',
    'handler = "startSingle"',
    '[[commands]]',
    'id = "test.pick.continuous"',
    'label = "Start Continuous Pick"',
    'handler = "startContinuous"',
    '[[commands]]',
    'id = "test.pick.stop"',
    'label = "Cancel Pick"',
    'handler = "stopPick"',
    '[[commands]]',
    'id = "test.pick.stats"',
    'label = "Stats"',
    'handler = "reportStats"'
  ].join("\n"));
  _ = Files.writeText(allowedDir.join("Pick.hx"), pickSrc);

  final deniedList = switch SourceEditorExtensionLoader.loadPath(deniedDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(denied) failed: $err');
      [];
  };
  final allowedList = switch SourceEditorExtensionLoader.loadPath(allowedDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(allowed) failed: $err');
      [];
  };
  defer {
    for (ext in deniedList) ext.dispose();
    for (ext in allowedList) ext.dispose();
  }

  final scene = MockSceneSurface([MockSceneItem("beam-1", "Beam 1", "cad-part")]);
  defer scene.extensions.dispose();
  final host = MockEditorHost();
  defer host.extensions.dispose();
  host.attachedScene = scene;

  // 1. Missing scene.pick capability fails closed.
  Expect.equal(deniedList[0].executeCommand("test.pick.denied.start", host), true);
  Expect.equal((host.lastFailureMessage() ?? "").contains("scene.pick"), true);
  Expect.equal(ModalPointPickTool.existing(scene)?.isActive() == true, false);

  // 2. Single-shot pick delivers typed EditorPickedPoint, places Point overlay, ends session, and does NOT fire cancel.
  host.failures.truncate(0);
  Expect.equal(allowedList[0].executeCommand("test.pick.single", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  final tool = ModalPointPickTool.existing(scene);
  Expect.equal(tool != null && tool.isActive(), true);
  Expect.equal(tool?.statusSummary() ?? "", "Pick anchor");

  tool?.handlePick("beam-1", [1.5, 2.5, 3.5]);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(tool?.isActive() ?? true, false);
  Expect.equal(allowedList[0].logs().any(line -> line == "picked:beam-1:1.5,2.5,3.5"), true);
  Expect.equal(allowedList[0].logs().any(line -> line.startsWith("cancelled:")), false);
  Expect.equal(allowedList[0].viewportOverlayLayer().count(), 1);
  switch allowedList[0].viewportOverlayLayer().snapshot()[0] {
    case Point(position, _, label, _):
      Expect.equal(position.x, 1.5);
      Expect.equal(position.y, 2.5);
      Expect.equal(position.z, 3.5);
      Expect.equal(label ?? "", "beam-1");
    default:
      Expect.fail("expected Point overlay placed at picked coordinates");
  }

  // 3. Continuous pick stays active across multiple hits, then fires onPickCancelled ONCE on Escape/cancel.
  Expect.equal(allowedList[0].executeCommand("test.pick.continuous", host), true);
  Expect.equal(tool?.isActive() ?? false, true);
  tool?.handlePick("beam-1", [4.0, 5.0, 6.0]);
  Expect.equal(tool?.isActive() ?? false, true);
  tool?.handlePick("beam-1", [7.0, 8.0, 9.0]);
  Expect.equal(tool?.isActive() ?? false, true);
  Expect.equal(tool?.cancel() ?? false, true);
  Expect.equal(tool?.isActive() ?? true, false);
  Expect.equal(allowedList[0].executeCommand("test.pick.stats", host), true);
  Expect.equal(allowedList[0].logs()[allowedList[0].logs().length - 1], "stats:3:1:false");

  // 4. Another workbench's active ModalPointPickTool is NOT cancelled by this extension's cancelPointPick.
  var foreignCancelled = false;
  tool?.begin("Foreign pick", (_, _) -> true, () -> foreignCancelled = true);
  Expect.equal(allowedList[0].executeCommand("test.pick.stop", host), true);
  Expect.equal(tool?.isActive() ?? false, true);
  Expect.equal(foreignCancelled, false);
  _ = tool?.cancel();

  // 5. Disabling the extension auto-cancels its active point pick session.
  Expect.equal(allowedList[0].executeCommand("test.pick.continuous", host), true);
  Expect.equal(tool?.isActive() ?? false, true);
  allowedList[0].setEnabled(false);
  Expect.equal(tool?.isActive() ?? true, false);
}

@:test function pointPickSupportsChainedTwoStepPicksAndSameSceneReplacement():Void {
  final root = Files.workingDirectory().join("build/tmp-point-pick-chain");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final extDir = root.join("chained-pick");
  _ = Files.createDirectory(extDir);
  _ = Files.writeText(extDir.join("plugin.toml"), [
    'id = "test.pick.chain"',
    'apiVersion = 1',
    'source = "ChainPick.hx"',
    'targets = ["editor"]',
    'capabilities = ["scene.pick", "scene.overlay"]',
    '[[commands]]',
    'id = "test.pick.chain.start"',
    'label = "Start Two-Step Pick"',
    'handler = "startTwoStep"',
    '[[commands]]',
    'id = "test.pick.chain.replace"',
    'label = "Replace Same-Scene Pick"',
    'handler = "startAndReplace"',
    '[[commands]]',
    'id = "test.pick.chain.check"',
    'label = "Check Active"',
    'handler = "checkActive"'
  ].join("\n"));
  _ = Files.writeText(extDir.join("ChainPick.hx"), [
    'import materia.EditorHost;',
    'import materia.EditorHost.EditorOverlayPrimitive;',
    'import materia.EditorHost.EditorPickedPoint;',
    'class ChainState {',
    '  public static var firstX:Float = 0.0;',
    '  public static var firstY:Float = 0.0;',
    '  public static var firstZ:Float = 0.0;',
    '  public static var secondRan:Bool = false;',
    '  public static var cancelFirstCount:Int = 0;',
    '  public static var cancelSecondCount:Int = 0;',
    '  public static var cancelACount:Int = 0;',
    '  public static var pickBRan:Bool = false;',
    '}',
    'function startTwoStep():String {',
    '  _ = EditorHost.beginPointPick("Pick first", "onFirst", "onCancelFirst", false);',
    '  return "ok";',
    '}',
    'function onFirst():String {',
    '  final pt:Null<EditorPickedPoint> = EditorHost.lastPickedPoint();',
    '  if (pt != null) {',
    '    ChainState.firstX = pt.x;',
    '    ChainState.firstY = pt.y;',
    '    ChainState.firstZ = pt.z;',
    '  }',
    '  _ = EditorHost.beginPointPick("Pick second", "onSecond", "onCancelSecond", false);',
    '  return "ok";',
    '}',
    'function onCancelFirst():String {',
    '  ChainState.cancelFirstCount++;',
    '  _ = EditorHost.log("cancelFirst:" + ChainState.cancelFirstCount);',
    '  return "ok";',
    '}',
    'function onSecond():String {',
    '  ChainState.secondRan = true;',
    '  final pt:Null<EditorPickedPoint> = EditorHost.lastPickedPoint();',
    '  if (pt != null) {',
    '    _ = EditorHost.setViewportOverlays([',
    '      Line({x: ChainState.firstX, y: ChainState.firstY, z: ChainState.firstZ},',
    '        {x: pt.x, y: pt.y, z: pt.z}, "Span", null, 2.0)',
    '    ]);',
    '    _ = EditorHost.log("second:" + pt.x + "," + pt.y + "," + pt.z);',
    '  }',
    '  return "ok";',
    '}',
    'function onCancelSecond():String {',
    '  ChainState.cancelSecondCount++;',
    '  _ = EditorHost.log("cancelSecond:" + ChainState.cancelSecondCount);',
    '  return "ok";',
    '}',
    'function startAndReplace():String {',
    '  _ = EditorHost.beginPointPick("Pick A", "onPickA", "onCancelA", false);',
    '  _ = EditorHost.beginPointPick("Pick B", "onPickB", "onCancelB", false);',
    '  return "ok";',
    '}',
    'function onPickA():String {',
    '  _ = EditorHost.log("pickA");',
    '  return "ok";',
    '}',
    'function onCancelA():String {',
    '  ChainState.cancelACount++;',
    '  _ = EditorHost.log("cancelA:" + ChainState.cancelACount);',
    '  return "ok";',
    '}',
    'function onPickB():String {',
    '  ChainState.pickBRan = true;',
    '  final pt:Null<EditorPickedPoint> = EditorHost.lastPickedPoint();',
    '  _ = EditorHost.log("pickB:" + (pt == null ? "none" : pt.objectId));',
    '  return "ok";',
    '}',
    'function onCancelB():String {',
    '  _ = EditorHost.log("cancelB");',
    '  return "ok";',
    '}',
    'function checkActive():String {',
    '  _ = EditorHost.log("active=" + EditorHost.isPointPickActive() + "|cf=" + ChainState.cancelFirstCount',
    '    + "|cs=" + ChainState.cancelSecondCount + "|sr=" + ChainState.secondRan + "|pb=" + ChainState.pickBRan);',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n"));

  final loaded = switch SourceEditorExtensionLoader.loadPath(extDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(chained-pick) failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }

  final scene = MockSceneSurface([MockSceneItem("frame-1", "Frame 1", "cad-part")]);
  defer scene.extensions.dispose();
  final host = MockEditorHost();
  defer host.extensions.dispose();
  host.attachedScene = scene;

  // 1. Two-step chained pick: onFirst immediately begins "Pick second".
  Expect.equal(loaded[0].executeCommand("test.pick.chain.start", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  final tool = ModalPointPickTool.existing(scene);
  Expect.equal(tool != null && tool.isActive(), true);
  Expect.equal(tool?.statusSummary() ?? "", "Pick first");

  // Deliver first hit: tool must stay active with "Pick second" and onCancelFirst must NOT run.
  tool?.handlePick("frame-1", [1.0, 2.0, 3.0]);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(tool?.isActive() ?? false, true);
  Expect.equal(tool?.statusSummary() ?? "", "Pick second");
  Expect.equal(loaded[0].logs().any(line -> line.startsWith("cancelFirst:")), false);

  // Deliver second hit: onSecond draws Line between points, tool deactivates, neither cancel runs.
  tool?.handlePick("frame-1", [4.0, 5.0, 6.0]);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(tool?.isActive() ?? true, false);
  Expect.equal(loaded[0].logs().any(line -> line == "second:4,5,6"), true);
  Expect.equal(loaded[0].logs().any(line -> line.startsWith("cancelFirst:")), false);
  Expect.equal(loaded[0].logs().any(line -> line.startsWith("cancelSecond:")), false);
  Expect.equal(loaded[0].viewportOverlayLayer().count(), 1);
  switch loaded[0].viewportOverlayLayer().snapshot()[0] {
    case Line(start, end, label, _, _):
      Expect.equal(start.x, 1.0);
      Expect.equal(start.y, 2.0);
      Expect.equal(start.z, 3.0);
      Expect.equal(end.x, 4.0);
      Expect.equal(end.y, 5.0);
      Expect.equal(end.z, 6.0);
      Expect.equal(label ?? "", "Span");
    default:
      Expect.fail("expected Line overlay drawn between first and second picked points");
  }

  // 2. Same-scene replacement: "Pick A" immediately replaced by "Pick B" keeps "Pick B" active and dispatches cleanly.
  Expect.equal(loaded[0].executeCommand("test.pick.chain.replace", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(tool?.isActive() ?? false, true);
  Expect.equal(tool?.statusSummary() ?? "", "Pick B");
  Expect.equal(loaded[0].executeCommand("test.pick.chain.check", host), true);
  Expect.equal(loaded[0].logs()[loaded[0].logs().length - 1], "active=true|cf=0|cs=0|sr=true|pb=false");

  tool?.handlePick("frame-1", [7.0, 8.0, 9.0]);
  Expect.equal(tool?.isActive() ?? true, false);
  Expect.equal(loaded[0].logs().any(line -> line == "pickB:frame-1"), true);
  Expect.equal(loaded[0].logs().any(line -> line == "pickA"), false);
  Expect.equal(loaded[0].logs().any(line -> line == "cancelB"), false);
}

@:service
private interface MockTypedDomainService {
  @:readOnly
  @:name("mock.part_count")
  function partCount(prefix:String):Result<Int, String>;

  @:name("mock.echo")
  function echo(tag:String):Result<String, String>;
}

private class MockTypedDomainHandler implements MockTypedDomainService {
  public function new() {}

  public function partCount(prefix:String):Result<Int, String> return Ok(prefix.byteLength());

  public function echo(tag:String):Result<String, String> return Ok('echo:$tag');
}

@:test function typedDomainSdkModulesRoundTripAndEnforceCapabilityInDesktop():Void {
  final root = Files.workingDirectory().join("build/tmp-typed-domains-desktop");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final deniedDir = root.join("denied");
  final grantedDir = root.join("granted");
  _ = Files.createDirectory(deniedDir);
  _ = Files.createDirectory(grantedDir);

  final src = [
    'import materia.EditorHost;',
    'import materia.domains.Mock;',
    'function runTyped():String {',
    '  final count:Int = Mock.partCount("bolt");',
    '  final reply:String = Mock.echo("flange");',
    '  _ = EditorHost.log("typed:" + count + ":" + reply);',
    '  return "ok";',
    '}',
    'function main():Void {}'
  ].join("\n");

  _ = Files.writeText(deniedDir.join("plugin.toml"), [
    'id = "test.domains.denied"',
    'apiVersion = 1',
    'source = "TypedDomain.hx"',
    'targets = ["editor"]',
    '[[commands]]',
    'id = "test.domains.denied.run"',
    'label = "Run"',
    'handler = "runTyped"'
  ].join("\n"));
  _ = Files.writeText(deniedDir.join("TypedDomain.hx"), src);

  _ = Files.writeText(grantedDir.join("plugin.toml"), [
    'id = "test.domains.granted"',
    'apiVersion = 1',
    'source = "TypedDomain.hx"',
    'targets = ["editor"]',
    'capabilities = ["mock.service"]',
    '[[commands]]',
    'id = "test.domains.granted.run"',
    'label = "Run"',
    'handler = "runTyped"'
  ].join("\n"));
  _ = Files.writeText(grantedDir.join("TypedDomain.hx"), src);

  final domainMethods = ServiceDispatch.of<MockTypedDomainService>(MockTypedDomainHandler());
  final deniedList = switch SourceEditorExtensionLoader.loadPath(deniedDir, null, null, domainMethods) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(denied) failed: $err');
      [];
  };
  final grantedList = switch SourceEditorExtensionLoader.loadPath(grantedDir, null, null, domainMethods) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(granted) failed: $err');
      [];
  };
  defer {
    for (ext in deniedList) ext.dispose();
    for (ext in grantedList) ext.dispose();
  }

  final host = MockEditorHost();
  defer host.extensions.dispose();
  final registry = MockDomainServicesRegistry();
  registry.registerDomain("mock", () -> domainMethods.copy());
  host.extensions.set<DomainServicesHost>(HostServices.DOMAIN_SERVICES, registry);

  // Without mock.service capability, calling materia.domains.Mock fails closed.
  Expect.equal(deniedList[0].executeCommand("test.domains.denied.run", host), true);
  Expect.equal((host.lastFailureMessage() ?? "").contains("mock.service"), true);

  // With mock.service capability, typed Int and String returns succeed directly.
  host.failures.truncate(0);
  Expect.equal(grantedList[0].executeCommand("test.domains.granted.run", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(grantedList[0].logs().join("|"), "typed:4:echo:flange");

  // Live rescanUserDirectory automatically generates materia.domains.* from HostServices.DOMAIN_SERVICES.
  final userDir = root.join("live-user-dir");
  _ = Files.createDirectory(userDir);
  final manager = SourceEditorExtensionManager.open([], null, true, userDir);
  defer manager.dispose();
  Expect.equal(manager.extensions.length, 0);

  final rescannedDir = userDir.join("rescanned-domain");
  _ = Files.createDirectory(rescannedDir);
  _ = Files.writeText(rescannedDir.join("plugin.toml"), [
    'id = "test.domains.rescanned"',
    'apiVersion = 1',
    'source = "TypedDomain.hx"',
    'targets = ["editor"]',
    'capabilities = ["mock.service"]',
    '[[commands]]',
    'id = "test.domains.rescanned.run"',
    'label = "Run"',
    'handler = "runTyped"'
  ].join("\n"));
  _ = Files.writeText(rescannedDir.join("TypedDomain.hx"), src);

  Expect.equal(manager.rescanUserDirectory(host), 1);
  Expect.equal(host.commands.execute("test.domains.rescanned.run"), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(manager.extensions[0].logs().join("|"), "typed:4:echo:flange");

  // Startup SourceEditorExtensionManager.open(...) automatically collects bundle domain service schemas.
  final bundleWithSchemas = EditorPluginBundle.empty().withDomainServiceSchemas(() -> domainMethods.copy());
  final startupManager = SourceEditorExtensionManager.open([grantedDir], bundleWithSchemas, false);
  defer startupManager.dispose();
  Expect.equal(startupManager.extensions.length, 1);
  Expect.equal(startupManager.extensions[0].executeCommand("test.domains.granted.run", host), true);
  Expect.equal(host.lastFailureMessage() == null, true);
  Expect.equal(startupManager.extensions[0].logs().join("|"), "typed:4:echo:flange");
}
