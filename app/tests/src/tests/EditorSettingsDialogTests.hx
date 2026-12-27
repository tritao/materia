package tests;

import app.Main.ReferenceEditorApp;
import app.Present;
import app.core.ui.AppSettings;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.settings.ShortcutsPanel.ShortcutsPanelController;
import haxeon.ui.theme.Theme;

/** The Editor Settings dialog: opening, editing, resetting and closing it in a laid-out editor. */
@:access(app.Main.ReferenceEditorApp) class EditorSettingsDialogTests {
  static final DIRECTORY = "build/editor-settings-dialog-test";

  public static function main():Int {
    try {
      run();
      println("Editor settings dialog tests passed");
      return 0;
    } catch (error:Exception) {
      println('Editor settings dialog tests failed: $error');
      return 1;
    }
  }

  static function check(condition:Bool, message:String):Void if (!condition) throw message;

  static function run():Void {
    if (!std.fs.Files.metadata("build").isOk()) std.fs.Files.createDirectory("build").unwrap();
    if (!std.fs.Files.metadata(DIRECTORY).isOk()) std.fs.Files.createDirectory(DIRECTORY).unwrap();
    final settingsFile = DIRECTORY + "/settings.json";
    if (std.fs.Files.metadata(settingsFile).isOk()) std.fs.Files.delete(settingsFile).unwrap();
    final fontPath = TestPaths.font();
    check(std.fs.Files.metadata(fontPath).isOk(), "a test font is available");
    final fonts = FontCollection.create();
    fonts.add(fontPath);
    final editor = ReferenceEditorApp(fonts, DIRECTORY + "/workspace.json");
    final frame = LayoutFrame(1320.0, 900.0);
    editor.submit(frame);
    check(editor.settingsPanel == null && closeButton(editor.submit(frame)) == null,
      "the dialog starts closed");

    check(editor.commands.dispatch(UiKey.Comma, UiModifier.Control), "Ctrl+, is bound");
    check(editor.settingsPanel != null, "Ctrl+, opens Editor Settings");
    var root = editor.submit(frame);
    check(UiQuery.visible(closeButton(root)), "the dialog is laid out with its Close button");
    check(UiQuery.visible(UiQuery.find(root, "Filter Settings", AccessibilityRole.TextField)), "the filter is shown");
    check(UiQuery.visible(UiQuery.find(root, "Advanced Settings", AccessibilityRole.Switch)),
      "the Advanced switch is shown");
    check(panel(editor).selectedCategory == "interface/start_page", "the first category is selected");

    // Edit a setting through its row: the store, the preferences and the file all follow.
    final toggle = (tree:RenderNode) -> UiQuery.find(tree, START_PAGE, AccessibilityRole.Checkbox);
    final reset = (tree:RenderNode) -> UiQuery.find(tree, "Reset " + START_PAGE + " to default",
      AccessibilityRole.Button);
    check(UiQuery.visible(toggle(root)), "the Start page setting has a row");
    check(reset(root) == null, "no reset arrow while every value is at its default");
    click(editor, frame, toggle, "the Start page setting");
    check(!editor.preferences.showStartPage, "clicking the row changes the setting");
    check(std.fs.Files.metadata(settingsFile).isOk(), "the change is saved");
    check(UiQuery.visible(reset(editor.submit(frame))), "a changed value offers the reset arrow");
    click(editor, frame, reset, "the reset arrow");
    check(editor.preferences.showStartPage && editor.preferences.store.isDefault(AppSettings.SHOW_START_PAGE),
      "the reset arrow restores the default");
    check(reset(editor.submit(frame)) == null, "and then disappears");

    // A setting changed in the dialog reaches the running editor.
    panel(editor).select("editors");
    check(panel(editor).selectedCategory == "editors/3d", "the 3D category can be selected");
    check(UiQuery.visible(antialiasing(editor.submit(frame))),
      "the anti-aliasing row is shown");
    editor.preferences.store.set(AppSettings.ANTIALIASING, PropertyValue.Int(2));
    check(editor.antialiasing == 2, "the viewport follows the anti-aliasing setting");
    editor.setAntialiasing(8);
    check(editor.preferences.antialiasing == 8, "the viewport's own control still saves the setting");

    // Filtering narrows the tree; a filter with no match says so.
    panel(editor).setFilter("anti");
    final filteredCategories = panel(editor).categories().join(",");
    check(filteredCategories == "editors/3d", "the filter narrows the categories: " + filteredCategories);
    panel(editor).setFilter("zzz");
    check(panel(editor).selectedCategory == null, "nothing matches");
    editor.submit(frame);

    // Shortcuts tab: rebind Editor Settings to Ctrl+Shift+O by clicking its shortcut and pressing the chord.
    editor.showSettingsTab("shortcuts");
    root = editor.submit(frame);
    check(!UiQuery.visible(antialiasing(root)), "the General tab is hidden");
    check(shortcutButton(root, UNDO) != null && shortcutButton(root, SETTINGS) != null,
      "the Shortcuts tab lists the commands");
    shortcuts(editor).setFilter("editor settings");
    root = editor.submit(frame);
    check(UiQuery.visible(shortcutButton(root, SETTINGS)) && shortcutButton(root, UNDO) == null,
      "the filter narrows the list");
    click(editor, frame, tree -> shortcutButton(tree, SETTINGS), "the Editor Settings shortcut");
    check(shortcuts(editor).recordingId == "editor.settings", "clicking a shortcut records");
    editor.ui.key(UiEventKind.KeyDown, UiKey.LeftShift, UiModifier.Shift);
    editor.ui.key(UiEventKind.KeyDown, UiKey.O, UiModifier.Control | UiModifier.Shift);
    editor.submit(frame);
    check(shortcuts(editor).recordingId == null, "the chord ends recording");
    check(shortcuts(editor).shortcutText("editor.settings") == "Ctrl+Shift+O",
      "the chord is assigned: " + shortcuts(editor).shortcutText("editor.settings"));
    check(editor.settingsPanel != null, "the recorded chord did not run anything or close the dialog");
    click(editor, frame, tree -> shortcutButton(tree, SETTINGS), "the Editor Settings shortcut");
    editor.ui.key(UiEventKind.KeyDown, UiKey.Escape, UiModifier.empty());
    editor.submit(frame);
    check(editor.settingsPanel != null && shortcuts(editor).shortcutText("editor.settings") == "Ctrl+Shift+O",
      "Escape cancels recording without closing the dialog");
    check(UiQuery.visible(shortcutControl(editor.submit(frame), SETTINGS,
      "Reset " + SETTINGS + " to its default shortcut")),
      "a changed shortcut offers reset");

    click(editor, frame, closeButton, "Close");
    check(editor.settingsPanel == null && closeButton(editor.submit(frame)) == null,
      "Close dismisses the dialog");
    check(!editor.commands.dispatch(UiKey.Comma, UiModifier.Control), "the old chord no longer opens settings");
    check(editor.commands.dispatch(UiKey.O, UiModifier.Control | UiModifier.Shift) && editor.settingsPanel != null,
      "the new chord does");
    editor.closeSettings();
    editor.dispose();

    viewSettings(fonts);

    // A restarted editor keeps the new binding.
    final restarted = ReferenceEditorApp(fonts, DIRECTORY + "/workspace.json");
    check(!restarted.commands.dispatch(UiKey.Comma, UiModifier.Control) && restarted.commands.dispatch(UiKey.O,
      UiModifier.Control | UiModifier.Shift) && restarted.settingsPanel != null,
      "custom shortcuts survive a restart");
    restarted.shortcutBindings.reset("editor.settings");
    check(restarted.commands.shortcutsFor("editor.settings")[0].label() == "Ctrl+,", "reset restores Ctrl+,");
    restarted.dispose();
    fonts.dispose();
  }

  /** The labels the dialog shows its controls by: the Start page setting's row and two commands' shortcuts. */
  static inline final START_PAGE = "Show at Startup";
  static inline final UNDO = "Undo";
  static inline final SETTINGS = "Editor Settings...";

  /** Clicks the control `control` finds in a fresh submission, and submits again. */
  static function click(editor:ReferenceEditorApp, frame:LayoutFrame, control:(RenderNode) -> Null<RenderNode>,
      what:String):Void {
    final node = control(editor.submit(frame));
    if (node == null || !UiQuery.visible(node)) throw "a control is visible: " + what;
    UiQuery.click(editor.ui, node);
    editor.submit(frame);
  }

  static function closeButton(root:RenderNode):Null<RenderNode> return UiQuery.find(root, "Close",
    AccessibilityRole.Button);

  static function antialiasing(root:RenderNode):Null<RenderNode>
    return UiQuery.find(root, "Anti-Aliasing Samples", AccessibilityRole.Slider);

  /** The Shortcuts tab's list: the scroll area next to its filter. */
  static function shortcutList(root:RenderNode):Null<RenderNode> {
    final filter = UiQuery.find(root, "Filter by name or shortcut", AccessibilityRole.TextField);
    return filter == null ? null : UiQuery.near(filter, AccessibilityRole.ScrollArea);
  }

  /** The button in the row of the command labelled `command`: its shortcut, or the one labelled `label`. */
  static function shortcutControl(root:RenderNode, command:String, ?label:String):Null<RenderNode> {
    final list = shortcutList(root);
    final name = list == null ? null : UiQuery.find(list, command, AccessibilityRole.Text);
    return name == null ? null : UiQuery.near(name, AccessibilityRole.Button, label);
  }

  static function shortcutButton(root:RenderNode, command:String):Null<RenderNode> return shortcutControl(root,
    command);

  static function shortcuts(editor:ReferenceEditorApp):ShortcutsPanelController {
    final open:Null<ShortcutsPanelController> = editor.shortcutsPanel;
    if (open == null) throw "the shortcuts tab is not open";
    return open;
  }

  static function panel(editor:ReferenceEditorApp):SettingsPanelController {
    final open:Null<SettingsPanelController> = editor.settingsPanel;
    if (open == null) throw "the settings dialog is not open";
    return open;
  }

  /** The grid, lighting and theme: menu commands save them, the dialog changes them, a restart keeps them. */
  static function viewSettings(fonts:FontCollection):Void {
    final editor = ReferenceEditorApp(fonts, DIRECTORY + "/workspace.json");
    final store = editor.preferences.store;
    check(editor.gridVisible
      && !editor.gridSnapEnabled && editor.gridSpacing == 0.2 && editor.lightingPreset == 0 && !editor.appearance.dark,
      "view settings start at their defaults");

    check(editor.commands.execute("scene.toggle-grid") && !editor.gridVisible
      && !store.getBool(AppSettings.GRID_VISIBLE),
      "Toggle grid saves the choice");
    check(Present.of(editor.commands.get("scene.toggle-grid")).isChecked() == false, "and the menu shows it");
    check(editor.simulationOverlaysVisible && editor.commands.execute("scene.toggle-simulation-overlays")
      && !editor.simulationOverlaysVisible && !store.getBool(AppSettings.SIMULATION_OVERLAYS)
      && Present.of(editor.commands.get("scene.toggle-simulation-overlays")).isChecked() == false,
      "Toggle simulation overlays saves the choice and the menu shows it");
    editor.commands.execute("scene.toggle-simulation-overlays");
    editor.commands.execute("scene.toggle-grid-snap");
    editor.commands.execute("scene.grid-spacing-0.5");
    check(editor.gridSnapEnabled && editor.gridSpacing == 0.5 && store.getFloat(AppSettings.GRID_SPACING) == 0.5,
      "snapping and spacing commands save their choices");
    check(Present.of(editor.commands.get("scene.grid-spacing-0.5")).isChecked(), "the spacing menu item is checked");

    store.set(AppSettings.GRID_SPACING, PropertyValue.Float(0.25));
    check(editor.gridSpacing == 0.25 && !Present.of(editor.commands.get("scene.grid-spacing-0.5")).isChecked(),
      "a spacing typed in the dialog reaches the editor");
    store.set(AppSettings.LIGHTING, PropertyValue.Enum("contrast"));
    check(editor.lightingPreset == 2 && Present.of(editor.commands.get("scene.lighting-contrast")).isChecked(),
      "lighting chosen in the dialog reaches the editor and its menu");

    check(editor.commands.execute("editor.toggle-dark-theme")
      && editor.appearance.dark && store.getString(AppSettings.COLOR_SCHEME) == "dark",
      "Toggle dark theme saves the color scheme");
    store.set(AppSettings.COLOR_SCHEME, PropertyValue.Enum("light"));
    check(!editor.appearance.dark, "the color scheme chosen in the dialog applies at once");
    store.set(AppSettings.COLOR_SCHEME, PropertyValue.Enum("dark"));
    editor.dispose();

    final restarted = ReferenceEditorApp(fonts, DIRECTORY + "/workspace.json");
    check(restarted.appearance.dark && !restarted.gridVisible
      && restarted.gridSnapEnabled && restarted.gridSpacing == 0.25 && restarted.lightingPreset == 2,
      "a restarted editor starts with the saved view settings");
    final launchedLight = ReferenceEditorApp(fonts, DIRECTORY + "/workspace.json", Theme.light());
    check(!launchedLight.appearance.dark
      && launchedLight.preferences.store.getString(AppSettings.COLOR_SCHEME) == "dark",
      "a theme given at launch wins for that run without changing the saved one");
    launchedLight.commands.execute("editor.toggle-dark-theme");
    check(launchedLight.appearance.dark, "toggling from a launch theme still switches");
    launchedLight.dispose();
    for (path in [
      AppSettings.GRID_VISIBLE,
      AppSettings.GRID_SNAP,
      AppSettings.GRID_SPACING,
      AppSettings.LIGHTING,
      AppSettings.COLOR_SCHEME
    ]) {
      restarted.preferences.store.reset(path);
    }
    restarted.dispose();
  }
}
