package usability;

import app.desktop.BuiltinWorkbenches;
import app.extensions.SourceEditorExtensionManager;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import std.fs.Files;
import std.fs.Path;

/**
 * Opens the built-in Extensions manager panel from the editor menu and command palette, checks empty-state,
 * live folder rescanning, per-extension enable/disable, Reload All, Auto Hot-Reload, diagnostics reporting,
 * and a live `PluginUiHydrator`-rendered runtime extension panel across desktop and narrow widths, then closes cleanly.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver)
class ExtensionsManagerJourney {
  static inline final SCENE_INSPECTOR_TOML = "app/examples/extensions/scene-inspector/plugin.toml";
  static inline final SCENE_INSPECTOR_SOURCE = "app/examples/extensions/scene-inspector/SceneInspectorExtension.hx";

  public static function run(suite:UsabilitySuite):Void {
    emptyAndRescanFlow(suite);
    suite.closeEditor();
    discoveredExtensionsFlow(suite);
  }

  /** Opens Extensions with an empty user folder, rescans after adding an extension on disk, and closes/reopens. */
  static function emptyAndRescanFlow(suite:UsabilitySuite):Void {
    final userDir = Path.of(suite.newFolder()).join("extensions");
    Files.createDirectory(userDir).unwrap();
    final baseBundle = BuiltinWorkbenches.defaultBundle();
    final manager = SourceEditorExtensionManager.open([], baseBundle, true, userDir);
    defer manager.dispose();

    final editor = suite.launchWithPlugins(manager.applyTo(baseBundle));
    suite.narrate("Open the Extensions panel from the More menu to inspect watch folders and hot-reload settings.");
    UsabilitySuite.fromMore(editor, "Extensions");
    check(editor.visible("Extensions", AccessibilityRole.Tab), "More > Panels > Extensions opens the Extensions tab");
    check(editor.shows("Loaded Extensions: 0"), "empty Extensions panel shows 0 loaded extensions");
    check(editor.shows("User folder:"), "empty Extensions panel shows the user extensions folder");
    check(editor.shows("Rescan Folder"), "empty Extensions panel explains how to rescan the user folder");
    check(!editor.enabled("Reload All", AccessibilityRole.Button),
      "Reload All is disabled when no extensions are loaded");
    check(editor.enabled("Rescan Folder", AccessibilityRole.Button), "Rescan Folder is enabled");
    check(editor.enabled("Open Folder", AccessibilityRole.Button), "Open Folder is enabled");
    check(editor.isOn("Auto Hot-Reload", AccessibilityRole.Switch), "Auto Hot-Reload starts enabled");
    suite.stepAtEverySize("empty extensions panel");

    suite.narrate("Toggle Auto Hot-Reload, drop a Live Note extension into the folder, and click Rescan Folder to load it live.");
    editor.click("Auto Hot-Reload", AccessibilityRole.Switch);
    check(!editor.isOn("Auto Hot-Reload", AccessibilityRole.Switch), "clicking Auto Hot-Reload turns it off");
    UsabilitySuite.runFromPalette(editor, SourceEditorExtensionManager.CMD_TOGGLE_AUTO_RELOAD);
    check(editor.isOn("Auto Hot-Reload", AccessibilityRole.Switch),
      "command palette toggles Auto Hot-Reload back on");

    // Drop a new extension into the empty user folder on disk and trigger Rescan Folder live.
    final addedDir = userDir.join("live-note");
    Files.createDirectory(addedDir).unwrap();
    Files.writeText(addedDir.join("plugin.toml"), [
      'id = "user.live-note"',
      'version = "0.1.0"',
      'apiVersion = 1',
      'displayName = "Live Note"',
      'source = "LiveNote.hx"',
      'targets = ["editor"]',
      '[[commands]]',
      'id = "user.live-note.ping"',
      'label = "Live Note: Ping"',
      'handler = "ping"'
    ].join("\n")).unwrap();
    Files.writeText(addedDir.join("LiveNote.hx"), [
      'import materia.EditorHost;',
      'function ping():String {',
      '  _ = EditorHost.log("live-note-ok");',
      '  return "ok";',
      '}',
      'function main():Void {}'
    ].join("\n")).unwrap();

    editor.clickNode(editor.reveal("Rescan Folder", AccessibilityRole.Button));
    check(editor.shows("Loaded Extensions: 1") && editor.shows("Live Note"),
      "Rescan Folder discovers and attaches a newly added extension live");
    check(editor.enabled("Reload All", AccessibilityRole.Button), "Reload All enables after rescan finds an extension");
    suite.step("live extension rescanned");

    suite.withVideoPaused(() -> {
      editor.click("Extensions", AccessibilityRole.Tab);
      UsabilitySuite.runFromPalette(editor, "Close panel");
      check(!editor.visible("Extensions", AccessibilityRole.Tab), "Close panel closes the Extensions tab");
      UsabilitySuite.runFromPalette(editor, "workspace.show.extensions-manager");
      check(editor.visible("Extensions", AccessibilityRole.Tab) && editor.shows("Loaded Extensions: 1"),
        "command palette reopens the Extensions panel with its live state");
    });
  }

  /**
   * Discovers two valid runtime `.hx` extensions alongside one broken extension in a temp user folder,
   * verifies list & diagnostics rendering at desktop and narrow widths, toggles extension enable/disable,
   * performs a live source reload, exercises the `PluginUiHydrator` Scene Inspector panel, and closes cleanly.
   */
  static function discoveredExtensionsFlow(suite:UsabilitySuite):Void {
    final userDir = Path.of(suite.newFolder()).join("extensions");
    Files.createDirectory(userDir).unwrap();

    // 1. Starter Scene Inspector extension (PluginUiHydrator + TextField/Select/Toggle + capabilities).
    final inspectorDir = userDir.join("scene-inspector");
    Files.createDirectory(inspectorDir).unwrap();
    Files.writeText(inspectorDir.join("plugin.toml"), UsabilitySuite.readRepository(SCENE_INSPECTOR_TOML)).unwrap();
    Files.writeText(inspectorDir.join("SceneInspectorExtension.hx"),
      UsabilitySuite.readRepository(SCENE_INSPECTOR_SOURCE)).unwrap();

    // 2. Second compact runtime extension to exercise multi-card rendering, disable/enable, and Reload All.
    final quickTagDir = userDir.join("quick-tag");
    Files.createDirectory(quickTagDir).unwrap();
    Files.writeText(quickTagDir.join("plugin.toml"), [
      'id = "user.quick-tag"',
      'version = "0.2.0"',
      'apiVersion = 1',
      'displayName = "Quick Tag"',
      'source = "QuickTagExtension.hx"',
      'targets = ["editor"]',
      'capabilities = ["scene.read"]',
      '[[commands]]',
      'id = "user.quick-tag.count"',
      'label = "Quick Tag: Count Objects"',
      'handler = "countObjects"'
    ].join("\n")).unwrap();
    final quickTagSource = quickTagDir.join("QuickTagExtension.hx");
    Files.writeText(quickTagSource, [
      'import materia.EditorHost;',
      'function countObjects():String {',
      '  _ = EditorHost.log("quick-tag-v1:" + EditorHost.sceneObjectCount());',
      '  return "ok";',
      '}',
      'function main():Void {}'
    ].join("\n")).unwrap();

    // 3. Broken extension isolated into startup diagnostics without blocking startup.
    final brokenDir = userDir.join("broken-sample");
    Files.createDirectory(brokenDir).unwrap();
    Files.writeText(brokenDir.join("plugin.toml"), [
      'id = "user.broken-sample"',
      'apiVersion = 1',
      'source = "Broken.hx"',
      'targets = ["editor"]'
    ].join("\n")).unwrap();
    Files.writeText(brokenDir.join("Broken.hx"), "function broken( { }\n").unwrap();

    final baseBundle = BuiltinWorkbenches.defaultBundle();
    final manager = SourceEditorExtensionManager.open([], baseBundle, true, userDir);
    defer manager.dispose();
    check(manager.extensions.length == 2, 'expected 2 valid discovered extensions, got ${manager.extensions.length}');
    check(manager.diagnostics().length == 1, 'expected 1 startup diagnostic, got ${manager.diagnostics().length}');

    final editor = suite.launchWithPlugins(manager.applyTo(baseBundle));
    suite.withVideoPaused(() -> {
      suite.addObject(editor, "Rectangle");
      suite.addObject(editor, "Mounting plate");
    });

    suite.narrate("Now open a workspace with two live extensions while isolating a broken plugin into non-blocking diagnostics.");
    UsabilitySuite.fromMore(editor, "Extensions");
    check(editor.shows("Loaded Extensions: 2"), "Extensions panel shows both discovered extensions");
    check(editor.shows("Scene Inspector"), "Extensions panel lists Scene Inspector");
    check(editor.shows("Quick Tag"), "Extensions panel lists Quick Tag");
    check(editor.shows("DIAGNOSTICS (1)"), "Extensions panel shows isolated startup diagnostic");
    check(editor.enabled("Reload All", AccessibilityRole.Button), "Reload All is enabled with loaded extensions");
    suite.stepAtEverySize("discovered extensions and diagnostics");

    // Disable Quick Tag via its switch, verify Reload disables and status reflects disabled, then re-enable.
    suite.narrate("Toggle Quick Tag off and back on, edit its source on disk, and click Reload All to hot-patch it live.");
    editor.clickNode(editor.reveal("Enable Quick Tag", AccessibilityRole.Switch));
    check(!editor.isOn("Enable Quick Tag", AccessibilityRole.Switch), "Quick Tag switch turns off");
    check(!editor.enabled("Reload Quick Tag", AccessibilityRole.Button),
      "disabling Quick Tag disables its Reload button");
    check(editor.shows("(disabled)"), "disabling Quick Tag marks its status as disabled");
    editor.clickNode(editor.reveal("Enable Quick Tag", AccessibilityRole.Switch));
    check(editor.isOn("Enable Quick Tag", AccessibilityRole.Switch)
      && editor.enabled("Reload Quick Tag", AccessibilityRole.Button), "re-enabling Quick Tag restores Reload");

    // Edit Quick Tag on disk and click Reload All to verify live hot-reload.
    Files.writeText(quickTagSource, [
      'import materia.EditorHost;',
      'function countObjects():String {',
      '  _ = EditorHost.log("quick-tag-v2:" + EditorHost.sceneObjectCount());',
      '  return "ok";',
      '}',
      'function main():Void {}'
    ].join("\n")).unwrap();
    editor.clickNode(editor.reveal("Reload All", AccessibilityRole.Button));
    check(editor.consoleText().contains('Patched extension "user.quick-tag"'),
      "Reload All patches edited extension and logs to Console");

    // Run Show Diagnostics via the command palette.
    UsabilitySuite.runFromPalette(editor, SourceEditorExtensionManager.CMD_SHOW_DIAGNOSTICS);
    check(editor.consoleText().contains("Extension diagnostic:"),
      "Show Diagnostics writes diagnostics to Console");
    suite.step("diagnostics reported");

    // Switch to the PluginUiHydrator-rendered Scene Inspector panel and interact with its widgets.
    suite.narrate("Open the Scene Inspector runtime extension panel to filter, highlight, and cycle through matching scene objects live.");
    UsabilitySuite.fromMore(editor, "Scene Inspector");
    check(editor.visible("Scene Inspector", AccessibilityRole.Tab), "Scene Inspector runtime panel opens");
    editor.replaceText("Filter objects", "Mount");
    check(editor.shows("1 / 2"), "Scene Inspector TextField filters matching object count live");
    editor.clickNode(editor.reveal("Visible Only", AccessibilityRole.Switch));
    check(editor.isOn("Visible Only", AccessibilityRole.Switch), "Scene Inspector Visible Only switch toggles on");
    editor.clickNode(editor.reveal("Highlight Matches", AccessibilityRole.Button));
    editor.clickNode(editor.reveal("Select Next", AccessibilityRole.Button));
    check(editor.shows("Matching Objects:") && editor.shows("Label:"),
      "Scene Inspector panel renders live selected object info");
    suite.stepAtEverySize("runtime extension panel");

    // Close the Extensions panel and return cleanly to the workspace.
    suite.narrate("Clear highlights and close the Extensions tab to return cleanly to the main workspace.");
    editor.clickNode(editor.reveal("Clear Highlights", AccessibilityRole.Button));
    UsabilitySuite.fromMore(editor, "Extensions");
    editor.click("Extensions", AccessibilityRole.Tab);
    UsabilitySuite.runFromPalette(editor, "Close panel");
    check(!editor.visible("Extensions", AccessibilityRole.Tab), "Extensions panel closes cleanly");
    check(editor.visible("Inspector", AccessibilityRole.Tab) && editor.visible("Hierarchy", AccessibilityRole.Tab),
      "closing Extensions returns cleanly to the workspace");
    suite.step("closed cleanly");
  }

  static function check(value:Bool, message:String):Void UsabilitySuite.check(value, message);
}
