package app.extensions.tests;

import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.AppPreferences;
import app.core.ui.SceneSurface;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import app.extensions.SourceEditorExtensionLoader;
import haxeon.plugins.SourcePlugin.RefreshOutcome;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.layout.Column;
import std.fs.Files;
import std.test.Expect;

private class MockEditorHost implements WorkbenchHost {
  public var documentSession:DocumentSessionSurface {
    get throw Exception("Mock host has no document");
  }
  public var sceneSurface:SceneSurface {
    get throw Exception("Mock host has no scene");
  }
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
  public var copiedText:String = "";
  public var selectedKey:Null<String> = "part-42";
  public var invalidations:Int = 0;

  public function new() {}

  public function themeTokens():ThemeTokens throw Exception("Mock host has no theme");
  public function isDocumentBlocked():Bool return false;
  public function copyToClipboard(text:String):Void copiedText = text;
  public function openExternalUrl(_url:String):Bool return false;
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
  public function selectedTreeKey():Null<String> return selectedKey;
  public function canEditObjects():Bool return true;
  public function isSimulationActive():Bool return false;
  public function isSimulationTransitioning():Bool return false;
  public function isSimulationStopping():Bool return false;
  public function canSimulate():Bool return true;
  public function runSceneEdit(_label:String, _action:() -> Bool):Void {}
  public function documentChanged():Void {}
  public function openSettings():Void {}
  public function log(message:String):Void consoleLog.push(message);
  public function reportFailure(message:String):Void failures.push(message);
  public function clearFailure():Void {}
  public function invalidateView():Void invalidations++;
}

@:test function loadTomlEditorExtensionsContributePanelsCommandsAndHotReload():Void {
  final root = Files.workingDirectory().join("app/extensions/tests/build/tmp-editor-extensions");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);

  final benchDir = root.join("custom-workbench");
  final contribDir = root.join("cad-contributor");
  _ = Files.createDirectory(benchDir);
  _ = Files.createDirectory(contribDir);

  final benchSourcePath = benchDir.join("CustomWorkbenchExt.hx");
  final benchV1 = [
    'import materia.EditorHost;',
    'function workbench():String return \'{"id":"custom-wb","title":"Custom WB","domain":"cad","description":"Demo","defaultEnabled":true}\';',
    'function commands():String return \'[{"id":"custom.inspect","label":"Inspect Selection","handler":"inspectSelection"}]\';',
    'function panels():String return \'[{"id":"custom-panel","title":"Custom Panel","handler":"renderPanel","region":"right","menuOrder":12}]\';',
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
    '  return \'[{"type":"text","text":"v1-panel"},{"type":"row","label":"Selected","value":"\' + sel + \'"},{"type":"button","label":"Run","command":"custom.inspect"}]\';',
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
  ].join("\n"));

  final contribSourcePath = contribDir.join("CadContributorExt.hx");
  _ = Files.writeText(contribSourcePath, [
    'import materia.EditorHost;',
    'function contributeTo():String return "host-cad";',
    'function commands():String return \'[{"id":"contrib.tag","label":"Tag Selection","handler":"tagSelection"}]\';',
    'function panels():String return \'[{"id":"contrib-panel","title":"Contrib Panel","handler":"renderContrib","region":"bottom","menuOrder":20}]\';',
    'function tagSelection():String {',
    '  _ = EditorHost.log("contrib:" + EditorHost.extensionId() + ":" + EditorHost.selectedObjectId());',
    '  return "ok";',
    '}',
    'function renderContrib():String return "contrib-ok";',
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
  // Dependency order: custom-workbench must precede cad-contributor.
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
  // Strict per-instance token isolation: each extension only received its own logs.
  Expect.equal(loaded[0].logs().join("|"), "v1:user.custom.workbench:part-42");
  Expect.equal(loaded[1].logs().join("|"), "contrib:user.cad.contributor:part-42");

  // Dock panel registration, placements, and structured UI view rendering.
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
}
