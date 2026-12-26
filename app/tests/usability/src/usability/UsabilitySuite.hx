package usability;

import haxeon.platform.app.PlatformClock;
import haxeon.platform.app.Runtime;
import haxeon.platform.event.EventPump;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutFrame;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack;
import haxeon.ui.widgets.text.Text;
import usability.UiAudit.UiAuditReport;
import usability.UiAudit.UiFinding;
import usability.UiAudit.UiRule;

/** A finding, and the steps of the journeys it was seen in. */
private class SeenFinding {
  public final finding:UiFinding;
  public final steps:Array<String> = [];

  public function new(finding:UiFinding) this.finding = finding;
}

/**
 * First-hour journeys through the editor, driven through its visible controls without a window, with every step's frame
 * audited. A journey fails when a user could not finish it. Audit findings and observations are reported without
 * failing the run, unless `--strict` is given.
 *
 * Arguments after `--`: journey names to run only those, and `--strict`.
 */
class UsabilitySuite {
  static final journeys:Array<{name:String, run:UsabilitySuite->Void}> = [
    {name: "startPageDiscovery", run: suite -> suite.startPageDiscovery()},
    {name: "basicSceneEditing", run: suite -> suite.basicSceneEditing()},
    {name: "hierarchySearchAndVisibility", run: suite -> suite.hierarchySearchAndVisibility()},
    {name: "designSimulateLoop", run: suite -> suite.designSimulateLoop()},
    {name: "responsiveShellWidths", run: suite -> suite.responsiveShellWidths()},
    {name: "reopenClosedPanels", run: suite -> suite.reopenClosedPanels()},
    {name: "tabUnification", run: suite -> suite.tabUnification()},
    {name: "errorStatusBar", run: suite -> suite.errorStatusBar()},
    {name: "sketchPreservation", run: suite -> suite.sketchPreservation()},
    {name: "keyboardAndEscape", run: suite -> suite.keyboardAndEscape()},
    {name: "minimalWidth600", run: suite -> suite.minimalWidth600()},
    {name: "cadPartInspectAndEdit", run: suite -> suite.cadPartInspectAndEdit()},
    {name: "cadPartHistoryAndRecovery", run: suite -> suite.cadPartHistoryAndRecovery()},
    {name: "cadPartBrokenReference", run: suite -> suite.cadPartBrokenReference()},
    {name: "cadNewPartAndDeleteFeature", run: suite -> suite.cadNewPartAndDeleteFeature()},
    {name: "cadSketchAndFeatureKeyboard", run: suite -> suite.cadSketchAndFeatureKeyboard()},
    {name: "sheetMetalAndAssemblyJourney", run: suite -> SheetMetalAndAssemblyJourney.run(suite)},
    {name: "bimAndTelemetryBasics", run: suite -> suite.bimAndTelemetryBasics()},
    {name: "bimBeginnerWorkflow", run: suite -> suite.bimBeginnerWorkflow()},
    {name: "bimOpeningsJourney", run: suite -> BimOpeningsJourney.run(suite)},
    {name: "bimStructureWorkflow", run: suite -> BimStructureJourney.run(suite)},
    {name: "bimLgsJourney", run: suite -> BimLgsJourney.run(suite)},
    {name: "bimRenovationJourney", run: suite -> BimRenovationJourney.run(suite)},
    {name: "bimTerrainJourney", run: suite -> BimTerrainJourney.run(suite)},
    {name: "bimCabinetryJourney", run: suite -> BimCabinetryJourney.run(suite)},
    {name: "bimDeliverablesJourney", run: suite -> BimDeliverablesJourney.run(suite)},
    {name: "printingCncExtrusionJourney", run: suite -> PrintingCncExtrusionJourney.run(suite)},
    {name: "previewAvailabilityAndTelemetry", run: suite -> suite.previewAvailabilityAndTelemetry()},
    {name: "machineControlAndCnc", run: suite -> suite.machineControlAndCnc()},
    {name: "editorSettingsAndShortcuts", run: suite -> suite.editorSettingsAndShortcuts()},
    {name: "sensorsAndInspectionCamera", run: suite -> suite.sensorsAndInspectionCamera()},
    {name: "roboticsTendingVisionJourney", run: suite -> RoboticsTendingVisionJourney.run(suite)},
    {name: "roboticsMissionJourney", run: suite -> RoboticsTendingVisionJourney.runMission(suite)},
    {name: "codeTabsAndMaterials", run: suite -> suite.codeTabsAndMaterials()},
    {name: "extrusionsAndCuttingPlan", run: suite -> suite.extrusionsAndCuttingPlan()}
  ];

  /** The accessible name of the open command palette. */
  static inline var PALETTE = "Command palette";
  /** The accessible name of the Delete button in PART TOOLS, which tells it from the scene's Delete. */
  static inline var DELETE_FEATURE = "Delete feature";
  /** The sketch tools over the 3D view, in order. */
  static final SKETCH_TOOLS = ["Select", "Line", "Rectangle", "Circle", "Arc", "Trim", "Dimension"];
  /**
   * The buttons that are on screen twice by design while the Sketch panel is in front: it repeats the tools over the
   * 3D view, and has an Undo and Redo named like the toolbar's.
   */
  static final SKETCH_PANEL_REPEATS = [for (name in SKETCH_TOOLS.concat(["Undo", "Redo"])) 'button "$name"'];
  /** Where the example parts are, from the repository root. */
  static inline var PARTS = "core/cadkit/examples/";
  /** The window sizes the part, BIM, telemetry, settings and visibility screens are audited at. */
  static final PART_WINDOWS = [[1600.0, 1000.0], [900.0, 720.0]];

  /** The window sizes the machine journey runs at, down to one with narrow docks. */
  static final MACHINE_WINDOWS = [[1600.0, 1000.0], [1200.0, 800.0], [960.0, 720.0], [900.0, 720.0]];

  /** The building the Code, Materials and extrusion lock steps work on, always as a copy. */
  static inline var BUILDING = "aec/archkit/examples/apartment.hxon";
  /** The cutting plan of the picking station example, always read from a copy beside a temporary project. */
  static inline var CUTTING_PLAN = "manufacturing/machinekit/examples/picking-station/materia.project.hxon.sheet.json";

  /** The accessible names of the plan's Room tool and of the button between the simple tools and all of them. */
  static inline var ROOM_TOOL = "Drag to draw a room · Esc returns to Select";
  static inline var TOOL_SET = "Toggle simple BIM toolbar";
  /** How the plan's warnings button is named; the number of warnings follows. */
  static inline var CHECKS = "Building checks: ";
  static inline var STATUS_BAR_HEIGHT = 28.0;

  final fonts:FontCollection;
  final events:EventPump;
  final directory:String;
  final findings:Map<String, SeenFinding> = new Map();
  final findingOrder:Array<String> = [];
  final observations:Array<String> = [];
  var journey = "";
  var audits = 0;
  var workspaces = 0;
  var open:Null<UiDriver> = null;

  function new(fonts:FontCollection, events:EventPump, directory:String) {
    this.fonts = fonts;
    this.events = events;
    this.directory = directory;
  }

  public static function main():Int {
    var wanted:Array<String> = [], strict = false;
    for (argument in std.process.Environment.arguments()) {
      if (argument == "--strict") strict = true;
      else if ([for (journey in journeys) if (journey.name == argument) journey].length == 1) wanted.push(argument);
      else {
        println('Unknown argument "$argument"; journeys: ' + [for (journey in journeys) journey.name].join(", "));
        return 2;
      }
    }
    var runtime = Runtime.start();
    // The fonts the desktop editor measures its text with.
    var fonts = FontCollection.create();
    fonts.addDefaultFonts();
    var directory = "/tmp/materia-usability-" + std.process.Environment.id();
    std.fs.Files.createDirectory(directory).unwrap();
    var suite = new UsabilitySuite(fonts, runtime.events, directory);
    var failures = suite.run(wanted);
    suite.report();
    fonts.dispose();
    runtime.dispose();
    var problems = suite.findingOrder.length + suite.observations.length;
    println(failures == 0 ? "Usability journeys passed" : '$failures usability checks failed');
    return failures > 0 || (strict && problems > 0) ? 1 : 0;
  }

  function run(wanted:Array<String>):Int {
    var failures = attempt("auditRules", auditRules) ? 0 : 1;
    for (entry in journeys) {
      if (wanted.length > 0 && wanted.indexOf(entry.name) < 0) continue;
      if (!attempt(entry.name, () -> entry.run(this))) failures++;
    }
    return failures;
  }

  /** Runs one journey, so that one failing leaves the others to run. */
  function attempt(name:String, body:Void->Void):Bool {
    journey = name;
    var started = PlatformClock.now(), passed = true;
    try body() catch (error:Exception) {
      passed = false;
      println('FAIL $name: $error');
    }
    closeEditor();
    if (passed) println('ok   $name (' + Math.round((PlatformClock.now() - started) * 1000) + " ms)");
    return passed;
  }

  /** Closes the editor the journey has open, if any. */
  function closeEditor():Void {
    var editor = open;
    open = null;
    if (editor != null) editor.dispose();
  }

  // Journeys

  /** Finds the examples from a fresh editor, narrows them down, recovers from an empty search, and starts a scene. */
  function startPageDiscovery():Void {
    var editor = launch();
    editor.click("More editor actions");
    step("more menu");
    editor.click("Show Start page", AccessibilityRole.MenuItem);
    check(editor.visible("EXAMPLES", AccessibilityRole.Text), "the Start page shows its examples");
    check(editor.visible("Empty scene", AccessibilityRole.Button)
      && editor.visible("Open file...", AccessibilityRole.Button), "the Start page offers a new scene and a file");
    step("start page");

    editor.clickNode(editor.reveal("Welding", AccessibilityRole.Button));
    editor.reveal("Robot welding", AccessibilityRole.Text);
    check(editor.visible("Robot welding", AccessibilityRole.Text), "a category shows its own examples");
    check(editor.find("Open Picking station") == null, "a category hides the others");
    step("category");

    editor.replaceText("Search examples...", "no such example");
    editor.reveal("Clear filters", AccessibilityRole.Button);
    check(editor.visible("Clear filters", AccessibilityRole.Button), "an empty search offers a way out");
    step("empty search");
    editor.click("Clear filters");
    editor.reveal("Open Picking station");
    check(editor.fieldValue("Search examples...") == "" && editor.visible("Open Picking station"),
      "clearing the filters brings every example back");

    var count = examplesShown(editor);
    editor.replaceText("Search examples...", "picking");
    editor.reveal("Open Picking station");
    check(editor.visible("Open Picking station") && examplesShown(editor) < count, "the search narrows the examples");
    editor.click("Clear search");
    check(examplesShown(editor) == count, "clearing the search restores them");

    editor.reveal("Open Picking station", AccessibilityRole.Button);
    editor.scroll("Open Picking station", 300.0, AccessibilityRole.Button);
    check(!editor.visible("NEW FILE", AccessibilityRole.Text), "the wheel scrolls the page");
    editor.reveal("Open Gantry picker", AccessibilityRole.Button);
    step("scrolled examples");
    editor.reveal("Empty scene", AccessibilityRole.Button);
    editor.click("Empty scene", AccessibilityRole.Button);
    observe(!editor.visible("EXAMPLES"),
      "choosing \"Empty scene\" leaves the Start page over the 3D view; the new scene is behind it");
    check(editor.enabled("Add", AccessibilityRole.Button), "a new scene can be built on");
    step("empty scene");
  }

  /** Adds an object, selects and edits it in the Inspector, undoes and redoes, and deletes it. */
  function basicSceneEditing():Void {
    var editor = launch();
    check(!editor.enabled("Undo", AccessibilityRole.Button), "a new scene has nothing to undo");
    addObject(editor, "Rectangle");
    check(editor.shows("Rectangle selected"), "the status bar names the new object");
    step("object added");

    editor.clickNode(editor.requireRow("Rectangle"));
    check(editor.visible("Position X (m)", AccessibilityRole.TextField), "the Inspector shows the selected object");
    checkRowName(editor, "Rectangle");

    editor.doubleClick("Rectangle", AccessibilityRole.Text);
    check(editor.fieldValue("Console output").indexOf("Framed") >= 0, "double-clicking a row frames its object");

    var field = "Position X (m)";
    var before = editor.fieldValue(field);
    editor.replaceText(field, "2.5");
    editor.pressKey(UiKey.Enter);
    check(editor.fieldValue(field) == "2.5", "Enter commits the typed position, got " + editor.fieldValue(field));
    step("position edited");
    editor.click("Undo", AccessibilityRole.Button);
    check(editor.fieldValue(field) == before, 'Undo restores $before, got ' + editor.fieldValue(field));
    check(editor.enabled("Redo", AccessibilityRole.Button), "Redo becomes available");
    editor.click("Redo", AccessibilityRole.Button);
    check(editor.fieldValue(field) == "2.5", "Redo applies the position again, got " + editor.fieldValue(field));

    editor.replaceText("Name", "Table");
    editor.pressKey(UiKey.Enter);
    check(editor.row("Table") != null && editor.row("Rectangle") == null, "renaming updates the hierarchy");
    checkRowName(editor, "Table");
    // With the focus on the tree, the shortcut is the editor's and not a text field's own.
    editor.clickNode(editor.requireRow("Table"));
    editor.pressKey(UiKey.Z, UiModifier.Control);
    check(editor.row("Rectangle") != null, "Ctrl+Z undoes the rename");
    editor.pressKey(UiKey.Z, UiModifier.Control | UiModifier.Shift);
    check(editor.row("Table") != null, "Ctrl+Shift+Z redoes it");
    step("renamed");

    editor.clickNode(editor.requireRow("Table"));
    editor.click("Delete", AccessibilityRole.Button);
    check(editor.row("Table") == null, "Delete removes the object");
    check(editor.visible("Select an object to edit its properties."), "the Inspector says what to do next");
    step("deleted");
    editor.click("Undo", AccessibilityRole.Button);
    check(editor.row("Table") != null, "Undo brings the deleted object back");
  }

  /** Finds an object by name among several, and hides and shows it from its row, the keyboard and the row's menu. */
  function hierarchySearchAndVisibility():Void {
    var editor = launch();
    addObject(editor, "Rectangle");
    addObject(editor, "Mounting plate");
    check(editor.row("Rectangle") != null && editor.row("Mounting plate") != null, "both objects are listed");
    step("two objects");

    editor.replaceText("Search objects...", "MOUNT");
    check(editor.row("Mounting plate") != null && editor.row("Rectangle") == null,
      "the search keeps only what matches, in any case");
    step("search");
    editor.replaceText("Search objects...", "zzz");
    check(editor.row("Rectangle") == null, "a search without matches drops what it does not match");
    observe(editor.row("Mounting plate") == null,
      "a hierarchy search keeps listing the selected object, though it does not match");
    observe(editor.shows("match") || editor.shows("No results"),
      "a hierarchy search without matches does not say that nothing was found");
    step("search without matches");
    editor.click("Clear search");
    check(editor.row("Rectangle") != null && editor.row("Mounting plate") != null, "clearing it lists them again");

    editor.clickNode(editor.requireRow("Rectangle"));
    check(editor.isOn("Visible", AccessibilityRole.Checkbox), "the object starts visible");
    editor.click("Hide Rectangle (Space)", AccessibilityRole.Button);
    check(editor.row("Rectangle (hidden)") != null, "the row says that its object is hidden");
    check(!editor.isOn("Visible", AccessibilityRole.Checkbox), "the Inspector agrees that it is hidden");
    step("hidden");
    editor.clickNode(editor.requireRow("Rectangle (hidden)"));
    editor.pressKey(UiKey.Space);
    check(editor.visible("Hide Rectangle (Space)", AccessibilityRole.Button), "Space shows the selected object");

    editor.rightClick("Rectangle", AccessibilityRole.Text);
    check(editor.visible("Isolate selected", AccessibilityRole.MenuItem), "the row's menu opens");
    step("row menu");
    editor.click("Isolate selected", AccessibilityRole.MenuItem);
    check(editor.row("Mounting plate (hidden)") != null && editor.row("Rectangle") != null,
      "isolating hides the others");
    editor.rightClickNode(editor.requireRow("Rectangle"));
    editor.click("Show all", AccessibilityRole.MenuItem);
    check(editor.row("Mounting plate") != null, "Show all brings them back");
  }

  /** Goes to Simulate, runs, pauses, steps and stops a simulation, and is back to editing the same scene. */
  function designSimulateLoop():Void {
    var editor = launch();
    addObject(editor, "Rectangle");
    editor.click("Simulate", AccessibilityRole.Button);
    check(editor.visible("Sensors", AccessibilityRole.Tab), "Simulate brings its panels");
    observe(!editor.visible("Pause", AccessibilityRole.Button) || !editor.enabled("Pause", AccessibilityRole.Button),
      "the Sensors panel offers an enabled Pause while nothing is running");
    step("simulate mode");
    editor.click("Design", AccessibilityRole.Button);
    check(editor.row("Rectangle") != null, "Design brings the hierarchy back");

    editor.hover("Play", AccessibilityRole.Button);
    editor.waitFor("the Play button's tooltip", _ -> editor.shows("run the simulation"), 5.0);
    step("tooltip");
    editor.click("Play", AccessibilityRole.Button);
    editor.waitFor("the simulation to run", _ -> editor.shows("Running ·"));
    check(editor.enabled("Pause", AccessibilityRole.Button) && editor.enabled("Stop", AccessibilityRole.Button),
      "a running simulation can be paused and stopped");
    step("running");
    editor.click("Hierarchy", AccessibilityRole.Tab);
    check(!editor.enabled("Delete", AccessibilityRole.Button), "the scene is locked while it is simulated");
    check(editor.shows("Simulation active."), "the hierarchy says why it cannot be edited");
    step("locked hierarchy");

    editor.click("Pause", AccessibilityRole.Button);
    check(editor.shows("Paused"), "Pause is shown");
    editor.click("Step", AccessibilityRole.Button);
    check(editor.shows("Paused") && editor.enabled("Play", AccessibilityRole.Button), "Step stays paused");
    step("paused");
    editor.click("Stop", AccessibilityRole.Button);
    // The rectangle is still selected, so Delete comes back when the document is unlocked: once the stop job is done.
    editor.waitFor("the return to an editable Design", _ -> editor.shows("Design ·")
      && editor.row("Rectangle") != null && editor.enabled("Delete", AccessibilityRole.Button));
    editor.clickNode(editor.requireRow("Rectangle"));
    check(editor.enabled("Delete", AccessibilityRole.Button), "the scene can be edited again");
    step("back to design");
  }

  /** Keeps the everyday controls usable from a large desktop window down to a small one. */
  function responsiveShellWidths():Void {
    var editor = launch();
    addObject(editor, "Rectangle");
    for (size in [[1600.0, 1000.0], [1024.0, 768.0], [800.0, 600.0]]) {
      editor.resize(size[0], size[1]);
      var at = " at " + size[0] + "x" + size[1];
      // A compact toolbar shows icons only, which are named by their commands.
      var design = named(editor, ["Design", "Design mode"], at),
        simulate = named(editor,
          ["Simulate", "Simulate mode"], at);
      var play = named(editor, ["Play", "Simulation: Play"], at);
      for (name in ["New", "Open", "Save", "Undo", design, simulate, play, "More editor actions", "Add", "Delete"])
        check(editor.enabled(name, AccessibilityRole.Button), '"$name" is usable' + at);
      check(editor.row("Rectangle") != null, "the hierarchy lists the object" + at);
      step("design" + at);
      var field = editor.reveal("Position X (m)", AccessibilityRole.TextField);
      editor.clickNode(field);
      step("inspector field" + at);
      editor.click("More editor actions");
      check(editor.visible("Show Start page", AccessibilityRole.MenuItem), "the More menu opens" + at);
      step("more menu" + at);
      editor.pressKey(UiKey.Escape);
      check(!editor.visible("Show Start page", AccessibilityRole.MenuItem), "Escape closes the menu" + at);
      editor.click(simulate, AccessibilityRole.Button);
      step("simulate" + at);
      editor.click(design, AccessibilityRole.Button);
    }
    editor.resize(1600.0, 1000.0);
    check(editor.visible("Play", AccessibilityRole.Button), "widening the window brings the toolbar labels back");
  }

  /** Closes the Console and brings it back by itself, from the More menu and from the command palette. */
  function reopenClosedPanels():Void {
    var editor = launch();
    closeConsole(editor);
    check(editor.visible("Hierarchy", AccessibilityRole.Tab) && editor.visible("Inspector", AccessibilityRole.Tab),
      "closing the Console leaves the other panels open");
    step("console closed");

    editor.click("More editor actions");
    editor.reveal("Console", AccessibilityRole.MenuItem);
    check(!editor.isOn("Console", AccessibilityRole.MenuItem), "More shows that the Console is closed");
    check(editor.isOn("Hierarchy", AccessibilityRole.MenuItem), "More shows that the Hierarchy is open");
    step("panels menu");
    editor.click("Console", AccessibilityRole.MenuItem);
    check(editor.visible("Console output", AccessibilityRole.TextField), "More brings the Console back");
    check(editor.visible("Hierarchy", AccessibilityRole.Tab) && editor.visible("Inspector", AccessibilityRole.Tab),
      "reopening the Console leaves the other panels open");
    step("console reopened");

    closeConsole(editor);
    runFromPalette(editor, "workspace.show.console");
    check(editor.visible("Console output", AccessibilityRole.TextField), "the palette brings the Console back");
  }

  /** New keeps to an empty untitled tab, and never replaces a document that has something in it. */
  function tabUnification():Void {
    var first = "Untitled (unsaved)", second = "Untitled 2 (unsaved)";
    var editor = launch();
    editor.click("New", AccessibilityRole.Button);
    check(!editor.visible(second, AccessibilityRole.Button), "New reuses the empty untitled tab");

    addObject(editor, "Rectangle");
    editor.click("New", AccessibilityRole.Button);
    check(editor.visible(first, AccessibilityRole.Button) && editor.visible(second, AccessibilityRole.Button),
      "New opens another tab when the scene has objects");
    check(editor.row("Rectangle") == null, "the new tab starts empty");
    step("second tab");
    editor.click("New", AccessibilityRole.Button);
    check(!editor.visible("Untitled 3 (unsaved)", AccessibilityRole.Button), "New reuses the empty second tab");

    editor.click(first, AccessibilityRole.Button);
    check(editor.row("Rectangle") != null, "the first tab still has its object");
    step("first tab again");
  }

  /** A refused edit says so in the status bar while the Console is closed, and leads to the Console. */
  function errorStatusBar():Void {
    var editor = launch();
    addObject(editor, "Rectangle");
    closeConsole(editor);
    editor.rightClickNode(editor.requireRow("Rectangle"));
    editor.click("Rename (F2)", AccessibilityRole.MenuItem);
    editor.replaceText("Object name", " ");
    editor.click("Rename", AccessibilityRole.Button);
    check(editor.shows("Rename failed"), "the status bar reports the refused name");
    step("refused rename");
    editor.click("Cancel", AccessibilityRole.Button);
    check(editor.row("Rectangle") != null, "the refused rename keeps the old name");

    var failure = [for (label in editor.labels(AccessibilityRole.Button))
      if (label.startsWith("Show in Console: Rename failed")) label];
    check(failure.length == 1, "the failure stays in the status bar and can be clicked");
    editor.click(failure[0], AccessibilityRole.Button);
    check(editor.fieldValue("Console output").indexOf("Rename failed") >= 0, "clicking it opens the Console at it");
    check(!editor.shows("Rename failed"), "a failure that was looked at leaves the status bar");
    step("failure in console");
  }

  /** Draws in a sketch, leaves for another tab and comes back to it, and steps through the sketch's own history. */
  function sketchPreservation():Void {
    var editor = launch();
    editor.click("Add", AccessibilityRole.Button);
    editor.click("Empty part", AccessibilityRole.MenuItem);
    editor.requireRow("Part");
    editor.clickNode(editor.reveal("Create sketch", AccessibilityRole.Button));
    check(editor.visible("Sketch", AccessibilityRole.Tab), "starting a sketch opens its panel");
    // The Sketch panel has an Undo of its own; with the Inspector in front, the only one in sight is the toolbar's.
    editor.click("Inspector", AccessibilityRole.Tab);
    check(editor.shows("Sketch is empty"), "a new sketch says that it is empty");
    editor.clickNode(editor.reveal("Add rectangle", AccessibilityRole.Button));
    var drawn = sketchStatus(editor);
    check(drawn != null, "the sketch says how far its rectangle is defined");
    step("rectangle drawn");

    openNewTab(editor);
    check(editor.row("Part") == null, "the new tab starts empty");
    check(!editor.visible("Sketch", AccessibilityRole.Tab), "the sketch stays with its own tab");
    step("other tab");
    editor.click("Untitled (unsaved)", AccessibilityRole.Button);
    editor.requireRow("Part");
    check(editor.visible("Sketch", AccessibilityRole.Tab), "the sketch is still open after switching tabs");
    editor.click("Inspector", AccessibilityRole.Tab);
    check(sketchStatus(editor) == drawn, "the rectangle is still in the sketch after switching tabs");
    step("back in the sketch");

    editor.click("Undo", AccessibilityRole.Button);
    checkEmptySketch(editor, "Undo");
    editor.click("Redo", AccessibilityRole.Button);
    check(sketchStatus(editor) == drawn, "Redo brings the rectangle back");
    editor.pressKey(UiKey.Z, UiModifier.Control);
    checkEmptySketch(editor, "Ctrl+Z");
    // With nothing left to undo in the sketch, the shortcut must not reach the document, which would drop the sketch.
    editor.pressKey(UiKey.Z, UiModifier.Control);
    checkEmptySketch(editor, "Ctrl+Z in an empty sketch");
    editor.pressKey(UiKey.Z, UiModifier.Control | UiModifier.Shift);
    check(sketchStatus(editor) == drawn, "Ctrl+Shift+Z brings the rectangle back");
    step("sketch history");

    editor.clickNode(editor.reveal("Apply sketch", AccessibilityRole.Button));
    check(!editor.visible("Sketch", AccessibilityRole.Tab), "the sketch that was kept can still be applied");
    editor.requireRow("Part");
    step("sketch applied");
  }

  /** Deletes with the key, edits text with the same key, and leaves menus and the command palette with Escape. */
  function keyboardAndEscape():Void {
    var editor = launch();
    addObject(editor, "Rectangle");
    editor.clickNode(editor.requireRow("Rectangle"));
    editor.pressKey(UiKey.Delete);
    check(editor.row("Rectangle") == null, "Delete removes the selected object");
    step("deleted by key");
    editor.pressKey(UiKey.Z, UiModifier.Control);
    check(editor.row("Rectangle") != null, "Ctrl+Z brings it back");

    editor.clickNode(editor.requireRow("Rectangle"));
    editor.clickNode(editor.reveal("Name", AccessibilityRole.TextField));
    editor.pressKey(UiKey.Home);
    editor.pressKey(UiKey.Delete);
    check(editor.fieldValue("Name") == "ectangle",
      "Delete removes the character after the caret, got " + editor.fieldValue("Name"));
    check(editor.row("Rectangle") != null, "Delete in a text field keeps the selected object");
    // At the end of the text there is nothing to remove, and the key must still not reach the object.
    editor.pressKey(UiKey.End);
    editor.pressKey(UiKey.Delete);
    check(editor.fieldValue("Name") == "ectangle" && editor.row("Rectangle") != null,
      "Delete at the end of the text does nothing");
    step("delete in a field");
    editor.pressKey(UiKey.Enter);
    check(editor.row("ectangle") != null, "Enter commits the edited name");
    editor.replaceText("Name", "Rectangle");
    editor.pressKey(UiKey.Enter);

    editor.click("More editor actions");
    escapeMenu(editor, "Show Start page", "the More menu");
    editor.click("Add", AccessibilityRole.Button);
    escapeMenu(editor, "Mounting plate", "the Add menu");
    editor.rightClickNode(editor.requireRow("Rectangle"));
    escapeMenu(editor, "Isolate selected", "the row's menu");

    editor.clickNode(editor.requireRow("Rectangle"));
    editor.pressKey(UiKey.K, UiModifier.Control);
    check(editor.visible(PALETTE), "Ctrl+K opens the command palette");
    step("palette");
    editor.typeText("Delete");
    editor.pressKey(UiKey.Escape);
    check(!editor.visible(PALETTE), "Escape closes the command palette");
    check(editor.row("Rectangle") != null, "leaving the palette runs nothing");
    check(editor.enabled("Delete", AccessibilityRole.Button), "leaving the palette keeps the selection");
    editor.pressKey(UiKey.K, UiModifier.Control);
    check(editor.visible(PALETTE), "the palette opens again after Escape");
    editor.pressKey(UiKey.Escape);
    check(!editor.visible(PALETTE), "Escape closes it again");
    step("palette closed");
  }

  /** Builds, undoes and simulates in a 600 pixel wide window, where the toolbar is at its smallest. */
  function minimalWidth600():Void {
    var editor = launch();
    addObject(editor, "Rectangle");
    var at = " at 600x500";
    editor.resize(600.0, 500.0);
    var design = named(editor, ["Design", "Design mode"], at),
      simulate = named(editor, ["Simulate", "Simulate mode"], at),
      play = named(editor, ["Play", "Simulation: Play"], at);
    checkUsable(editor, ["New", "Open", "Save", "More editor actions", "Add", design, simulate, play], at);
    step("design" + at);

    addObject(editor, "Mounting plate");
    step("object added" + at);
    // Undo and Redo may have no room in the toolbar; the More menu always has them.
    fromMore(editor, "Undo");
    check(editor.row("Mounting plate") == null, "More > Undo removes the object" + at);
    fromMore(editor, "Redo");
    check(editor.row("Mounting plate") != null, "More > Redo brings it back" + at);

    editor.click(simulate, AccessibilityRole.Button);
    checkUsable(editor, ["More editor actions", design, simulate, play], at);
    step("simulate" + at);
    editor.click(design, AccessibilityRole.Button);
    editor.click(play, AccessibilityRole.Button);
    var pauses = ["Pause", "Simulation: Pause"];
    editor.waitFor("the simulation to run" + at,
      _ -> [for (name in pauses) if (editor.visible(name, AccessibilityRole.Button)) name].length > 0);
    var stop = named(editor, ["Stop", "Simulation: Stop and return to Design"], at);
    checkUsable(editor, ["More editor actions", named(editor, pauses, at), stop], at);
    step("running" + at);
    editor.click(stop, AccessibilityRole.Button);
    editor.waitFor("the return to Design" + at,
      _ -> editor.visible(play, AccessibilityRole.Button) && editor.row("Rectangle") != null);
    checkUsable(editor, ["Add", design, play], at);
    step("back to design" + at);
  }

  /** Finds a part's dimensions, changes them in a large and a small window, undoes, redoes and saves the copy. */
  function cadPartInspectAndEdit():Void {
    var example = PARTS + "lug.part.hxon";
    var untouched = readRepository(example);
    var editor = launchPart(example);
    var original = editor.partSource();
    check(!editor.showsUnsaved() && !editor.enabled("Undo", AccessibilityRole.Button), "an opened part is unchanged");
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      checkPartLeads(editor, "Pivot lug", at);
      check(editor.inspectorValue("Reach", "Length (mm)") == "60", "the Inspector shows the authored length" + at);
      step("part" + at);

      editor.editInspector("Reach", "Length (mm)", "75");
      check(editor.inspectorValue("Reach", "Length (mm)") == "75", "Enter commits the length" + at);
      check(editor.partSource() == original.replace("length = 60mm", "length = 75mm"),
        "only the edited length changes in the source" + at);
      check(editor.showsUnsaved(), "the file bar marks the edited part" + at);
      step("length edited" + at);

      editor.click("Undo", AccessibilityRole.Button);
      check(editor.partSource() == original && editor.inspectorValue("Reach", "Length (mm)") == "60",
        "one Undo restores the part" + at);
      check(!editor.showsUnsaved() && !editor.enabled("Undo", AccessibilityRole.Button),
        "the restored part is unchanged" + at);
      editor.click("Redo", AccessibilityRole.Button);
      check(editor.inspectorValue("Reach", "Length (mm)") == "75", "Redo applies the length again" + at);
      editor.click("Undo", AccessibilityRole.Button);
    }

    editor.editInspector("Body", "Amount (mm)", "15");
    editor.pressKey(UiKey.S, UiModifier.Control);
    check(!editor.showsUnsaved(), "Ctrl+S saves the part");
    check(readFile(editor) == original.replace("amount = 12mm", "amount = 15mm"), "the file has the new thickness");
    check(readRepository(example) == untouched, "the example itself is never written");
    step("saved");
  }

  /** Steps through a part's history without changing it, then has a feature refused, suppressed and restored. */
  function cadPartHistoryAndRecovery():Void {
    var editor = launchPart(PARTS + "two-sketch-lug.part.hxon");
    var original = editor.partSource();
    var features = [
      "1. Outline (constrained)",
      "2. Body (extrude)",
      "3. Drill pattern (constrained)",
      "4. Drill (extrude)",
      "5. Drilled lug (boolean)"
    ];
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      checkPartLeads(editor, "Two-sketch lug", at);
      check(editor.timelineSteps().join("|") == features.join("|"),
        "the timeline names every feature in order" + at + ", got " + editor.timelineSteps().join(" | "));
      step("timeline" + at);

      editor.click("Previous feature", AccessibilityRole.Button);
      check(editor.visible("4 / 5") && editor.visible("History preview • read only"), "stepping back says so" + at);
      check(!editor.enabled(features[4], AccessibilityRole.Button), "a later feature cannot be selected" + at);
      check(!UiDriver.isEnabled(editor.inspectorField("Drill", "Amount (mm)")),
        "an earlier state's dimensions are read only" + at);
      check(!editor.showsUnsaved() && editor.partSource() == original, "looking at history changes nothing" + at);
      step("rolled back" + at);
      editor.clickNode(editor.reveal("Return to end", AccessibilityRole.Button));
      check(editor.visible("5 / 5") && !editor.visible("History preview • read only"), "the part is whole again" + at);

      editor.click(editor.timelineStep("Body"), AccessibilityRole.Button);
      check(editor.isOn(features[1], AccessibilityRole.Button), "the clicked feature is selected" + at);
      editor.clickNode(editor.reveal("Suppress", AccessibilityRole.Button));
      check(editor.shows("Drilled lug depends on Body"), "a refused Suppress names what needs the feature" + at);
      check(!editor.showsUnsaved() && editor.partSource() == original, "a refused Suppress changes nothing" + at);
      step("suppress refused" + at);

      editor.click(editor.timelineStep("Drilled lug"), AccessibilityRole.Button);
      editor.clickNode(editor.reveal("Suppress", AccessibilityRole.Button));
      check(editor.timelineStep("Drilled lug").endsWith("Suppressed"), "the timeline marks the feature" + at);
      check(editor.showsUnsaved(), "suppressing a feature is an edit" + at);
      step("suppressed" + at);
      editor.clickNode(editor.reveal("Restore", AccessibilityRole.Button));
      check(editor.timelineSteps().join("|") == features.join("|"), "Restore brings the feature back" + at);
      editor.click("Undo", AccessibilityRole.Button);
      check(editor.timelineStep("Drilled lug").endsWith("Suppressed"), "Undo takes back only the Restore" + at);
      editor.click("Undo", AccessibilityRole.Button);
      check(editor.partSource() == original && !editor.showsUnsaved(), "a second Undo restores the part" + at);
    }
  }

  /** Opens a part whose bends lost the edge they follow: it says what to repair, and is never saved half broken. */
  function cadPartBrokenReference():Void {
    var editor = launchPart(PARTS + "tube-elbow.part.hxon", source -> source.replace("hxon-b1:side", "hxon-dead:side"));
    var broken = editor.partSource();
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      check(editor.shows("RECOVERY") && editor.visible("Unresolved picks • 2"), "the part opens for recovery" + at);
      for (repair in ["Outer bend • path edge", "Inner bend • path edge"])
        check(isEnabledAfterReveal(editor, repair), '"$repair" can be repaired' + at);
      step("recovery" + at);
    }
    editor.pressKey(UiKey.S, UiModifier.Control);
    check(editor.shows("Repair the unresolved references"), "Ctrl+S says why the part cannot be saved");
    check(readFile(editor) == broken, "the refused save leaves the file as it was");
    step("save refused");
    editor.click("Close", AccessibilityRole.Button);
    check(editor.visible("Unresolved picks • 2"), "the repairs are still offered after the refused save");
  }

  /** Starts a part from the Start page, then deletes a feature of another one: refused while it is used, and undone. */
  function cadNewPartAndDeleteFeature():Void {
    startNewPart();
    closeEditor();
    deleteFeatures();
  }

  /** New part leaves the Start page for an empty untitled part, with its first sketch open for drawing. */
  function startNewPart():Void {
    var editor = launch(UiHostContext.detached(fonts, events));
    editor.click("More editor actions");
    editor.click("Show Start page", AccessibilityRole.MenuItem);
    editor.click("New part", AccessibilityRole.Button);
    check(!editor.visible("EXAMPLES", AccessibilityRole.Text), "the new part replaces the Start page");
    check(editor.visible("Untitled"), "the new part is untitled and has no changes to save");
    check(editor.visible("Sketch", AccessibilityRole.Tab), "the new part's first sketch is open");
    // The Sketch panel repeats the 3D view's tools and the toolbar's Undo. With the Inspector in front, each is in
    // sight once.
    editor.click("Inspector", AccessibilityRole.Tab);
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      checkPartLeads(editor, "Part", at);
      check(editor.timelineSteps().length == 0, "a new part has no features" + at);
      check(editor.shows("Draw a closed profile, then Apply and Pad"), "PART TOOLS says what to do first" + at);
      checkUsable(editor, ["Line", "Rectangle", "Circle", "Apply", "Cancel"], at);
      step("new part" + at);
    }
    editor.click("Cancel", AccessibilityRole.Button);
    check(!editor.visible("Sketch", AccessibilityRole.Tab), "Cancel leaves the first sketch");
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      checkPartLeads(editor, "Part", at);
      for (plane in ["Sketch XY", "Sketch XZ", "Sketch YZ"])
        check(isEnabledAfterReveal(editor, plane), '"$plane" can start the part again' + at);
      step("empty part" + at);
    }
  }

  /** Delete refuses a feature that another one uses, naming it, and removes an unused one in a single undo step. */
  function deleteFeatures():Void {
    var editor = launchPart(PARTS + "two-sketch-lug.part.hxon");
    var original = editor.partSource();
    var features = editor.timelineSteps();
    check(features.length == 5, "the part opens with its five features, got " + features.join(" | "));
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      editor.click(editor.timelineStep("Body"), AccessibilityRole.Button);
      editor.clickNode(editor.reveal(DELETE_FEATURE, AccessibilityRole.Button));
      check(editor.shows("Delete Drilled lug first"), "a refused Delete names what needs the feature" + at);
      check(editor.timelineSteps().join("|") == features.join("|"), "a refused Delete keeps every feature" + at);
      check(!editor.showsUnsaved() && editor.partSource() == original, "a refused Delete changes nothing" + at);
      step("delete refused" + at);

      editor.click(editor.timelineStep("Drilled lug"), AccessibilityRole.Button);
      editor.clickNode(editor.reveal(DELETE_FEATURE, AccessibilityRole.Button));
      check(editor.timelineSteps().join("|") == features.slice(0, 4).join("|"),
        "Delete removes only the unused feature" + at + ", got " + editor.timelineSteps().join(" | "));
      check(editor.showsUnsaved(), "deleting a feature is an edit" + at);
      step("feature deleted" + at);

      editor.click("Undo", AccessibilityRole.Button);
      check(editor.timelineSteps().join("|") == features.join("|"), "Undo brings the feature back" + at);
      check(editor.partSource() == original && !editor.showsUnsaved(), "one Undo restores the part" + at);
      step("delete undone" + at);
    }
  }

  /** Looks through a part's sketch and leaves it, then leaves and applies a feature's form from the keyboard. */
  function cadSketchAndFeatureKeyboard():Void {
    var editor = launchPart(PARTS + "lug.part.hxon");
    var original = editor.partSource();
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      lookThroughSketch(editor, original, at);
      editFeatureByKeyboard(editor, original, at);
    }
  }

  /** The sketch says what it offers and where it stands, a gesture ends with Escape, and Cancel changes nothing. */
  function lookThroughSketch(editor:UiDriver, original:String, at:String):Void {
    editor.openSketch();
    checkSketchTools(editor, at);
    check(editor.activeSketchTool() == "select", "a sketch opens with the Select tool" + at);
    // Nothing is left to move, but the ends of the round side are fixed as well as held to one radius.
    check(editor.sketchStatus() == "Redundant constraints",
      "the sketch says how far it is defined" + at + ", got " + editor.sketchStatus());
    for (name in ["Look at", "Slice"]) check(isEnabledAfterReveal(editor, name), '"$name" is usable' + at);

    var reach = [for (row in editor.sketchConstraints()) if (row.startsWith("Reach · distance")) row];
    check(reach.length == 1 && reach[0].indexOf("60") >= 0,
      "the constraint list names Reach and its length" + at + ", got " + editor.sketchConstraints().join(" | "));
    editor.clickNode(editor.reveal(reach[0], AccessibilityRole.Button));
    check(editor.isOn(reach[0], AccessibilityRole.Button), "clicking Reach in the list selects it" + at);
    editor.reveal("distance Reach", AccessibilityRole.TextField);
    check(editor.fieldValue("distance Reach") == "60", "the selected dimension can be typed over" + at);
    step("sketch panel" + at, SKETCH_PANEL_REPEATS);

    // With the Inspector in front, each tool is in sight once.
    editor.click("Inspector", AccessibilityRole.Tab);
    checkSketchTools(editor, at);
    checkUsable(editor, SKETCH_TOOLS.concat(["Apply", "Cancel"]), at);
    step("sketch" + at);

    editor.clickNode(editor.sketchTool("Rectangle"));
    editor.clickSketch(25.0, -25.0);
    check(editor.activeSketchTool() == "rectangle", "the 3D view names the chosen tool" + at);
    check(editor.sketchHints().indexOf("click the opposite corner") >= 0,
      "the tool asks for its next click" + at + ", got " + editor.sketchHints().join(" | "));
    step("rectangle started" + at);
    editor.pressKey(UiKey.Escape);
    check(editor.sketching() && editor.sketchHints().indexOf("click the opposite corner") < 0,
      "Escape drops the started rectangle and keeps the sketch" + at);
    editor.pressKey(UiKey.Escape);
    check(editor.sketching() && editor.activeSketchTool() == "select", "a second Escape drops the tool" + at);

    editor.click("Cancel", AccessibilityRole.Button);
    check(!editor.sketching(), "Cancel leaves the sketch" + at);
    checkUnchanged(editor, original, "Cancel", at);
    step("sketch cancelled" + at);
  }

  /** The strip offers the everyday tools and nothing else, each of them ready. */
  static function checkSketchTools(editor:UiDriver, at:String):Void {
    var tools = editor.sketchTools();
    check(tools.join("|") == SKETCH_TOOLS.join("|"), "the 3D view offers the everyday tools" + at + ", got "
      + tools.join(" | "));
    for (name in SKETCH_TOOLS) check(UiDriver.isEnabled(editor.sketchTool(name)), '"$name" is usable' + at);
  }

  /** Escape leaves the form without a trace of what was typed; Enter applies it as one undo step. */
  function editFeatureByKeyboard(editor:UiDriver, original:String, at:String):Void {
    var depth = "Depth (mm)";
    editor.openFeatureForm("Body");
    check(editor.fieldValue(depth) == "12 mm", "the form shows the authored depth" + at + ", got "
      + editor.fieldValue(depth));
    step("feature form" + at);
    editor.replaceText(depth, "20 mm");
    editor.pressKey(UiKey.Escape);
    check(!editor.editsFeature("Body"), "Escape closes the form" + at);
    checkUnchanged(editor, original, "Escape", at);

    editor.openFeatureForm("Body");
    check(editor.fieldValue(depth) == "12 mm", "the form does not keep what Escape dropped" + at);
    editor.replaceText(depth, "15 mm");
    editor.pressKey(UiKey.Enter);
    check(!editor.editsFeature("Body"), "Enter closes the form" + at);
    check(editor.partSource() == original.replace("amount = 12mm", "amount = 15mm"),
      "Enter changes only the depth in the source" + at);
    check(editor.showsUnsaved(), "the applied depth is an edit" + at);
    step("feature applied" + at);
    editor.click("Undo", AccessibilityRole.Button);
    checkUnchanged(editor, original, "one Undo", at);
  }

  /** The part is as it was opened, with nothing to undo. */
  static function checkUnchanged(editor:UiDriver, original:String, action:String, at:String):Void {
    check(editor.partSource() == original && !editor.showsUnsaved()
      && !editor.enabled("Undo", AccessibilityRole.Button), action + " leaves the part as it was" + at);
  }

  /** Finds a window in the demo building by place and by type, reads its properties, and looks at the telemetry. */
  function bimAndTelemetryBasics():Void {
    var editor = launch(null, true);
    // The demo opens with a box selected, whose Name in the Inspector would be on screen beside the BIM object's.
    editor.click("Machine", AccessibilityRole.Tab);
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      editor.click("BIM", AccessibilityRole.Tab);
      findWindowByPlace(editor, at);
      findWindowByType(editor, at);
      editor.click("Telemetry", AccessibilityRole.Tab);
      check(editor.visible("Frame telemetry", AccessibilityRole.Group), "Telemetry shows its plot" + at);
      check(editor.visible("Demo frame time · GPU submission", AccessibilityRole.Text),
        "Telemetry says what it plots" + at);
      step("telemetry" + at);
      editor.click("Console", AccessibilityRole.Tab);
    }
  }

  /** The Spatial tree leads from the project to a window in its wall, and selecting it shows the window's own values. */
  function findWindowByPlace(editor:UiDriver, at:String):Void {
    editor.click("Spatial", AccessibilityRole.Button);
    check(editor.isOn("Spatial", AccessibilityRole.Button) && !editor.isOn("Types", AccessibilityRole.Button),
      "Spatial is the tree shown" + at);
    check(editor.visible("Select a BIM object or type."), "the BIM Inspector says what to do first" + at);
    for (name in ["Studio Project", "Demo Site", "Two Storey Studio", "Ground Storey", "North Exterior Wall"])
      check(editor.visible(name, AccessibilityRole.TreeItem), 'the Spatial tree lists "$name"' + at);
    step("spatial tree" + at);

    editor.click("North Window 01", AccessibilityRole.TreeItem);
    check(editor.isOn("North Window 01", AccessibilityRole.TreeItem), "the clicked window is selected" + at);
    checkField(editor, "Name", "North Window 01", at);
    checkField(editor, "bim.class", "window", at);
    checkField(editor, "width (mm)", "1200", at);
    checkField(editor, "height (mm)", "1400", at);
    check(!editor.enabled("ID", AccessibilityRole.TextField), "a BIM object's ID is read only" + at);
    step("spatial selection" + at);
  }

  /** The Types tree lists each type over its instances, and selecting a type shows the type's values. */
  function findWindowByType(editor:UiDriver, at:String):Void {
    editor.click("Types", AccessibilityRole.Button);
    check(editor.isOn("Types", AccessibilityRole.Button) && !editor.isOn("Spatial", AccessibilityRole.Button),
      "Types is the tree shown" + at);
    check(!editor.visible("Studio Project", AccessibilityRole.TreeItem), "Types replaces the Spatial tree" + at);
    for (name in ["Standard Window", "North Window 01", "North Window 02", "Standard Door", "Lobby Door"])
      check(editor.visible(name, AccessibilityRole.TreeItem), 'the Types tree lists "$name"' + at);

    editor.click("Standard Window", AccessibilityRole.TreeItem);
    check(editor.isOn("Standard Window", AccessibilityRole.TreeItem), "the clicked type is selected" + at);
    checkField(editor, "bim.class", "window-type", at);
    checkField(editor, "width (mm)", "1200", at);
    check(editor.find("Name", AccessibilityRole.TextField) == null, "the window's own fields are gone" + at);
    step("type selection" + at);
  }

  static function checkField(editor:UiDriver, label:String, expected:String, at:String):Void {
    var value = editor.fieldValue(label);
    check(value == expected, '"$label" is "$expected"' + at + ', got "$value"');
  }

  /**
   * A first building, as someone new to BIM makes it: start one without saving, place a room, follow its warning to a
   * door, copy the level for a second floor, and get a drawing set. Every step is audited at both window sizes.
   */
  function bimBeginnerWorkflow():Void {
    var editor = launch(UiHostContext.detached(fonts, events));
    startEmptyBuilding(editor);
    compareToolSets(editor);
    placeWarnedRoom(editor);
    addSecondLevel(editor);
    makeDrawingSet(editor);
  }

  /** NEW BUILDING opens an untitled building at once, with the Room tool, its presets and the simple tools ready. */
  function startEmptyBuilding(editor:UiDriver):Void {
    editor.click("More editor actions");
    editor.click("Show Start page", AccessibilityRole.MenuItem);
    editor.reveal("NEW BUILDING", AccessibilityRole.Text);
    for (name in ["Empty", "House", "Apartment"])
      check(editor.visible(name, AccessibilityRole.Button), 'the Start page offers the "$name" building');
    stepAtEverySize("building starters");

    editor.click("Empty", AccessibilityRole.Button);
    check(editor.labels(AccessibilityRole.Dialog).length == 0, "a new building asks nothing, not even where to save");
    check(editor.visible("2D floor plan", AccessibilityRole.Image), "a new building opens on its plan");
    var status = statusBar(editor);
    check(status.indexOf("Building") >= 0, 'the status bar says "Building", got ' + status.join(" | "));
    for (text in status) check(text.indexOf("MuJoCo") < 0, 'a building has no physics backend, got "$text"');

    check(editor.isOn(ROOM_TOOL, AccessibilityRole.Button), "a new building starts with the Room tool");
    for (name in ["Living", "Bedroom", "Kitchen", "Bath", "Hall"])
      check(editor.visible(startingWith(editor, name + " preset: "), AccessibilityRole.Button),
        'the Room tool offers the "$name" preset');
    checkSimpleTools(editor, true, " in a new building");

    check(editor.find("Automatic pads") == null, "Foundations start closed");
    editor.clickNode(editor.reveal("Foundations", AccessibilityRole.Button));
    check(editor.find("Automatic pads") != null, "Foundations open on a click");
    editor.clickNode(editor.reveal("Foundations", AccessibilityRole.Button));
    stepAtEverySize("empty building");
  }

  /** All tools adds the advanced ones, and Simple takes them away again, on every ribbon tab. */
  function compareToolSets(editor:UiDriver):Void {
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      editor.click(TOOL_SET, AccessibilityRole.Button);
      checkSimpleTools(editor, false, at);
      // The ribbon is on Model, and clicking the tab in front would collapse it.
      for (tab in ["Structure", "Modify", "Views", "Model"]) {
        editor.click('Show $tab tools', AccessibilityRole.Button);
        step("all tools " + tab + at);
      }
      editor.click(TOOL_SET, AccessibilityRole.Button);
      checkSimpleTools(editor, true, at);
      for (tab in ["Structure", "Views", "Model"]) {
        editor.click('Show $tab tools', AccessibilityRole.Button);
        step("simple tools " + tab + at);
      }
    }
    resizePart(editor, PART_WINDOWS[0]);
  }

  /** The button toggles the tool set, and only All tools has the Modify tab. */
  static function checkSimpleTools(editor:UiDriver, simple:Bool, at:String):Void {
    check(editor.visible(TOOL_SET, AccessibilityRole.Button),
      (simple ? "the simple tools lead to all of them" : "all tools lead back to the simple ones") + at);
    check(editor.visible("Show Modify tools", AccessibilityRole.Button) != simple,
      (simple ? "the simple tools leave Modify out" : "all tools include Modify") + at);
  }

  /** A click places a preset room, whose warning leads to the Door tool. */
  function placeWarnedRoom(editor:UiDriver):Void {
    var preset = startingWith(editor, "Bedroom preset: ");
    editor.click(preset, AccessibilityRole.Button);
    check(editor.isOn(preset, AccessibilityRole.Button), "the clicked preset is the one in use");
    checkField(editor, "Width in mm or metres", "4000", " for a bedroom");
    checkField(editor, "Depth in mm or metres", "3500", " for a bedroom");
    stepAtEverySize("bedroom preset");
    editor.click("2D floor plan", AccessibilityRole.Image);
    checkWarnings(editor, "1 warning");
    stepAtEverySize("first room");

    editor.click(startingWith(editor, CHECKS), AccessibilityRole.Button);
    check(editor.visible("BUILDING CHECKS", AccessibilityRole.Text), "the warnings button lists the warnings");
    check(editor.visible("Go to Bedroom on Ground: No clear entrance", AccessibilityRole.Button),
      "the list names the room and what is wrong with it");
    check(editor.visible("No clear entrance", AccessibilityRole.Text), "the reason can be read");
    var fix = "Add door to Bedroom on Ground";
    check(editor.visible(fix, AccessibilityRole.Button),
      "a room without an entrance offers a door");
    stepAtEverySize("building checks");

    editor.click(fix, AccessibilityRole.Button);
    check(!editor.visible("BUILDING CHECKS"), "Add door closes the list");
    check(editor.isOn("Place a door", AccessibilityRole.Button)
      && editor.visible("Door type in mm", AccessibilityRole.ComboBox), "Add door leads to the Door tool");
    stepAtEverySize("door tool");
  }

  /** A stair offers the level it lacks. The copy is first shown over an underlay of the level below. */
  function addSecondLevel(editor:UiDriver):Void {
    editor.click("Show Structure tools", AccessibilityRole.Button);
    editor.click(startingWith(editor, "Place a stair"), AccessibilityRole.Button);
    check(editor.visible("Stairs need a level above this one.", AccessibilityRole.Text), "Stair says what it needs");
    stepAtEverySize("stair without a level");
    editor.click("Duplicate level above", AccessibilityRole.Button);
    check(!editor.visible("Duplicate level above"), "the stair has its level");
    check(comboValue(editor, "Active level").startsWith("Ground"), "the stair still starts on the ground level");
    checkWarnings(editor, "2 warnings");
    stepAtEverySize("stair with a level");

    editor.click("Show Model tools", AccessibilityRole.Button);
    editor.click(startingWith(editor, "Select and edit elements"), AccessibilityRole.Button);
    editor.clickNode(editor.reveal("Active level", AccessibilityRole.ComboBox));
    var levels = [for (label in editor.labels()) if (label.startsWith("Level 2 · ")) label];
    check(levels.length == 1, "the level list offers the copy once, got " + levels.join(" | "));
    editor.click(levels[0]);
    check(comboValue(editor, "Active level") == levels[0], "the plan shows the copied level");
    stepAtEverySize("second level");

    editor.click("Plan display options", AccessibilityRole.Button);
    check(comboValue(editor, "Reference level") == "Ground", "the level below is the underlay by itself");
    stepAtEverySize("underlay");
    editor.click("Plan display options", AccessibilityRole.Button);
    check(editor.find("Reference level") == null, "a second click closes the display options");

    editor.click(startingWith(editor, CHECKS), AccessibilityRole.Button);
    for (level in ["Ground", "Level 2"])
      check(editor.visible("Add door to Bedroom on " + level, AccessibilityRole.Button),
        'the list tells the bedroom on "$level" from the other');
    stepAtEverySize("checks of two levels");
    editor.pressKey(UiKey.Escape);
    check(!editor.visible("BUILDING CHECKS"), "Escape closes the list");
  }

  /** An empty sheet offers a drawing set, which takes its place with the plans on one sheet and the rest on another. */
  function makeDrawingSet(editor:UiDriver):Void {
    editor.click("Show Views tools", AccessibilityRole.Button);
    editor.click("View or edit drawing sheets", AccessibilityRole.Button);
    stepAtEverySize("no sheets");
    editor.click("New drawing sheet", AccessibilityRole.Button);
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      check(editor.visible("This sheet is empty", AccessibilityRole.Text), "an empty sheet says so" + at);
      checkUsable(editor, ["Place active plan", "Create drawing set"], at);
      step("empty sheet" + at);
    }
    resizePart(editor, PART_WINDOWS[0]);

    editor.click("Create drawing set", AccessibilityRole.Button);
    checkSheet(editor, "A101", "Floor plans");
    stepAtEverySize("floor plans sheet");
    choose(editor, "Drawing sheet", "A201");
    checkSheet(editor, "A201", "Elevations & section");
    stepAtEverySize("elevations sheet");
    choose(editor, "Document view", "Plan");
    check(editor.visible("2D floor plan", AccessibilityRole.Image), "Plan leads back to the building");
    step("back to the plan");
  }

  /** The open sheet has viewports, so the card of an empty one is gone. */
  static function checkSheet(editor:UiDriver, number:String, title:String):Void {
    checkField(editor, "Sheet number", number, " in the drawing set");
    checkField(editor, "Sheet title", title, " on " + number);
    check(editor.find("Viewport on sheet", AccessibilityRole.ComboBox) != null, number + " has viewports");
    check(editor.find("This sheet is empty") == null && editor.find("Place active plan") == null,
      number + " shows no card for an empty sheet");
  }

  static function checkWarnings(editor:UiDriver, count:String):Void {
    var button = startingWith(editor, CHECKS);
    check(button == CHECKS + count && editor.visible(button), 'the toolbar shows "$count", got "$button"');
  }

  /** The option the drop-down list named `list` shows. */
  static function comboValue(editor:UiDriver, list:String):String
    return editor.require(list, AccessibilityRole.ComboBox).accessibleValue() ?? "";

  /** The texts on the window's bottom line. */
  static function statusBar(editor:UiDriver):Array<String> {
    var result:Array<String> = [];
    editor.tree().walk(node -> {
      var semantics = node.semantics;
      if (semantics == null || !editor.onScreen(node)) return;
      var label = semantics.label;
      if (label != null && label != "" && node.viewportBounds().y >= editor.frame.height - STATUS_BAR_HEIGHT)
        result.push(label);
    });
    return result;
  }

  /**
   * In an empty scene, which has no print job to replay, Preview never offers a level that would be refused, and
   * Telemetry says how to get data instead of showing an empty plot.
   */
  function previewAvailabilityAndTelemetry():Void {
    var editor = launch();
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      checkIdleTelemetry(editor, at);
      editor.click(named(editor, ["Simulate", "Simulate mode"], at), AccessibilityRole.Button);
      editor.click("Sensors", AccessibilityRole.Tab);
      checkPreviewLevels(editor, at);
      editor.click(named(editor, ["Design", "Design mode"], at), AccessibilityRole.Button);
    }
  }

  /** Before Play, Telemetry has no plot, neither an empty one nor the demo's, and says what fills it. */
  function checkIdleTelemetry(editor:UiDriver, at:String):Void {
    editor.click("Telemetry", AccessibilityRole.Tab);
    check(editor.find("Frame telemetry") == null, "idle Telemetry shows no plot" + at);
    check(!editor.shows("Demo frame time"), "Telemetry outside the demo shows no demo data" + at);
    check(editor.visible("Press Play to record live frame times.", AccessibilityRole.Text),
      "idle Telemetry says how to get data" + at);
    step("idle telemetry" + at);
    editor.click("Console", AccessibilityRole.Tab);
  }

  /**
   * Kinematic is disabled with its reason. MuJoCo can still preview the scene at Ideal, so Preview falls back to that;
   * the Test backend supports no level, so both Preview buttons are disabled until MuJoCo is chosen again.
   */
  function checkPreviewLevels(editor:UiDriver, at:String):Void {
    var preview = named(editor, ["Preview", "Simulation: Preview selected fidelity"], at);
    check(!isEnabledAfterReveal(editor, "Kinematic"), "Kinematic cannot be chosen without a print job" + at);
    editor.reveal("Kinematic is unavailable: it needs a project with a generated print job", AccessibilityRole.Text);
    check(editor.isOn("Ideal", AccessibilityRole.Button) && isEnabledAfterReveal(editor, "Preview Ideal")
      && editor.enabled(preview, AccessibilityRole.Button), "Preview falls back to Ideal" + at);
    step("preview at ideal" + at);

    editor.clickNode(editor.reveal("Test backend", AccessibilityRole.Button));
    for (level in ["Kinematic", "Ideal", "Physical"])
      check(!isEnabledAfterReveal(editor, level), '"$level" cannot be chosen on the Test backend' + at);
    editor.reveal("Ideal is unavailable: it needs the MuJoCo backend; the Test backend is only diagnostic",
      AccessibilityRole.Text);
    check(!editor.enabled(preview, AccessibilityRole.Button), "the toolbar's Preview is disabled" + at);
    check(!isEnabledAfterReveal(editor, "Preview Kinematic"), "the Sensors panel's Preview is disabled" + at);
    step("preview unavailable" + at);

    editor.clickNode(editor.reveal("MuJoCo", AccessibilityRole.Button));
    check(editor.enabled(preview, AccessibilityRole.Button), "choosing MuJoCo makes Preview available again" + at);
  }

  /**
   * Moves the axes of a machine by slider, keys, typing and buttons, then runs its CNC job and holds, slows, restarts,
   * pauses and stops it.
   */
  function machineControlAndCnc():Void {
    for (size in MACHINE_WINDOWS) {
      closeEditor();
      var editor = launchMachine();
      editor.click("Collapse Usability mill", AccessibilityRole.Button);
      check(editor.visible("Expand Usability mill", AccessibilityRole.Button), "the machine's branch folds");
      var at = resizePart(editor, size);
      jogAxis(editor, at);
      typeAxisPosition(editor, at);
      changeInitialPose(editor, at);
      runMachiningJob(editor, at);
    }
  }

  /** The slider follows the pointer and the keys, stops at its limits, and one Undo takes a click along it back. */
  function jogAxis(editor:UiDriver, at:String):Void {
    editor.click("Machine", AccessibilityRole.Tab);
    checkAxis(editor, "X", MachineFixture.START, "the machine opens in its initial pose" + at);
    step("machine controls" + at);
    var slider = "x position (mm)";
    editor.clickNode(editor.reveal(slider, AccessibilityRole.Slider));
    check(editor.find("X · 50 mm", AccessibilityRole.Text) == null, "clicking along the slider moves X" + at);
    editor.click("Undo", AccessibilityRole.Button);
    checkAxis(editor, "X", MachineFixture.START, "one Undo takes the slider's move back" + at);

    editor.clickNode(editor.reveal(slider, AccessibilityRole.Slider));
    editor.pressKey(UiKey.Home);
    checkAxis(editor, "X", 0.0, "Home goes to the lower limit" + at);
    editor.pressKey(UiKey.Right);
    checkAxis(editor, "X", 0.1, "an arrow steps the axis" + at);
    editor.pressKey(UiKey.Right, UiModifier.Shift);
    checkAxis(editor, "X", 0.11, "Shift+arrow steps it finely" + at);
    editor.pressKey(UiKey.PageUp);
    checkAxis(editor, "X", 10.11, "Page Up steps it far" + at);
    editor.pressKey(UiKey.End);
    editor.pressKey(UiKey.Right);
    checkAxis(editor, "X", MachineFixture.TRAVEL, "the axis stops at its upper limit" + at);
    checkAxis(editor, "Y", MachineFixture.START, "moving X leaves Y alone" + at);
    step("jogged axis" + at);
    press(editor, "Reset X");
    checkAxis(editor, "X", MachineFixture.START, "Reset returns the axis to its initial position" + at);
  }

  /** A typed position is applied by Apply or Enter; one outside the travel is refused with its reason in sight. */
  function typeAxisPosition(editor:UiDriver, at:String):Void {
    check(!isEnabledAfterReveal(editor, "Apply X"), "there is nothing to apply before typing" + at);
    typeAxis(editor, "X", "120.5");
    checkAxis(editor, "X", MachineFixture.START, "typing alone moves nothing" + at);
    press(editor, "Apply X");
    checkAxis(editor, "X", 120.5, "Apply moves the axis to what was typed" + at);
    check(!isEnabledAfterReveal(editor, "Apply X"), "an applied position leaves nothing to apply" + at);

    typeAxis(editor, "X", "250");
    editor.pressKey(UiKey.Enter);
    checkAxis(editor, "X", 120.5, "a position beyond the travel is refused" + at);
    check(editor.shows("Position is outside the travel limits for x"), "the refusal says why" + at);
    step("refused position" + at);
    typeAxis(editor, "X", "80");
    editor.pressKey(UiKey.Enter);
    checkAxis(editor, "X", 80.0, "Enter applies a good position" + at);
    check(!editor.shows("Position is outside"), "a good position clears the refusal" + at);
  }

  /** Reset goes where the saved initial pose says, and Undo brings the earlier initial pose back. */
  function changeInitialPose(editor:UiDriver, at:String):Void {
    press(editor, "Max X");
    checkAxis(editor, "X", MachineFixture.TRAVEL, "Max goes to the upper limit" + at);
    press(editor, "Save current pose as initial");
    press(editor, "Min X");
    checkAxis(editor, "X", 0.0, "Min goes to the lower limit" + at);
    press(editor, "Reset X");
    checkAxis(editor, "X", MachineFixture.TRAVEL, "Reset returns to the saved pose" + at);
    step("saved initial pose" + at);
    for (_ in 0...3) editor.click("Undo", AccessibilityRole.Button);
    press(editor, "Reset X");
    checkAxis(editor, "X", MachineFixture.START, "undoing the save restores the first initial pose" + at);
  }

  /** The job is found from the scene card, which opens and folds on a click, and run from the CNC panel. */
  function runMachiningJob(editor:UiDriver, at:String):Void {
    editor.clickNode(editor.reveal("Show mission", AccessibilityRole.Button));
    check(editor.visible("MISSION", AccessibilityRole.Text)
      && editor.visible(MachineFixture.JOB, AccessibilityRole.Text)
      && editor.visible("Ready · Play to start", AccessibilityRole.Text), "Mission names the job and is ready" + at);
    step("mission" + at);

    editor.click(named(editor, ["Play", "Simulation: Play"], at), AccessibilityRole.Button);
    editor.waitFor("the job to run", _ -> editor.shows(MachineFixture.JOB + " · Running"));
    check(editor.visible("Expand scene controls", AccessibilityRole.Button),
      "the scene card folds up and still says how the job goes" + at);
    toggleSceneCard(editor, "Expand scene controls", "Collapse scene controls", at);
    step("scene card opened while running" + at);
    toggleSceneCard(editor, "Collapse scene controls", "Expand scene controls", at);
    editor.click("Machine", AccessibilityRole.Tab);
    check(!isEnabledAfterReveal(editor, "Max X"), "the axes are locked while the job runs" + at);
    editor.reveal("These are the design positions. The simulated machine in the viewport moves on its own.",
      AccessibilityRole.Text);
    step("running job" + at);

    editor.click(named(editor, ["Pause", "Simulation: Pause"], at), AccessibilityRole.Button);
    editor.waitFor("the card to unfold", _ -> editor.shows(MachineFixture.JOB + " · Paused")
      && editor.visible("Collapse scene controls", AccessibilityRole.Button));
    toggleSceneCard(editor, "Collapse scene controls", "Expand scene controls", at);
    toggleSceneCard(editor, "Expand scene controls", "Collapse scene controls", at);
    editor.click(named(editor, ["Step", "Simulation: Step"], at), AccessibilityRole.Button);
    check(editor.shows(MachineFixture.JOB + " · Paused"), "Step leaves the job paused" + at);
    editor.clickNode(editor.reveal("Show mission", AccessibilityRole.Button));
    check(editor.visible("MISSION", AccessibilityRole.Text), "the card leads to Mission while simulating" + at);
    step("paused mission" + at);

    editor.clickNode(editor.reveal("Open CNC program", AccessibilityRole.Button));
    check(editor.visible("CNC PROGRAM", AccessibilityRole.Text), "Mission leads to the program" + at);
    step("program paused" + at);
    editor.click(named(editor, ["Play", "Simulation: Play"], at), AccessibilityRole.Button);
    editor.waitFor("the first pass", _ -> editor.shows("Running · line 5"));
    holdAndRestart(editor, at);

    editor.click(named(editor, ["Stop", "Simulation: Stop and return to Design"], at), AccessibilityRole.Button);
    editor.waitFor("the simulation to stop", _ -> {
      var button = editor.find("Max X", AccessibilityRole.Button);
      editor.shows("Design ·") && button != null && UiDriver.isEnabled(button);
    });
    checkAxis(editor, "X", MachineFixture.START, "running the job leaves the design pose alone" + at);
    step("stopped job" + at);
  }

  /** A click on the scene card's arrow shows in the next frames, without waiting for the simulation to redraw it. */
  static function toggleSceneCard(editor:UiDriver, press:String, becomes:String, at:String):Void {
    editor.click(press, AccessibilityRole.Button);
    check(editor.visible(becomes, AccessibilityRole.Button) && !editor.visible(press, AccessibilityRole.Button),
      '"$press" takes effect at once' + at);
  }

  /**
   * Feed hold, the speed override and restarts at a picked line, while running and while paused, each with the state it
   * leaves on screen.
   */
  function holdAndRestart(editor:UiDriver, at:String):Void {
    checkUsable(editor, ["Hold"], at);
    check(!editor.enabled("Resume", AccessibilityRole.Button) && !editor.enabled("Restart at line",
      AccessibilityRole.Button), "a running program has nothing to resume, and no line is picked" + at);
    step("program running" + at);
    editor.click("Hold", AccessibilityRole.Button);
    editor.waitFor("the feed to hold", _ -> editor.shows("Held · line"));
    checkUsable(editor, ["Resume"], at);
    step("feed held" + at);
    check(!editor.enabled("Hold", AccessibilityRole.Button), "a held feed cannot be held again" + at);
    editor.click("Resume", AccessibilityRole.Button);
    editor.waitFor("the feed to resume", _ -> editor.shows("Running · line"));

    editor.click("Speed override", AccessibilityRole.Slider);
    editor.pressKey(UiKey.Home);
    editor.waitFor("the slowest feed", _ -> editor.shows("Speed override · 5%"));
    checkUsable(editor, ["Reset speed override to 100%"], at);
    editor.click("Reset speed override to 100%", AccessibilityRole.Button);
    editor.waitFor("the programmed feed", _ -> editor.shows("Speed override · 100%"));

    pickLine(editor, 13);
    check(editor.shows("Nothing moves from line 13 on.") && !editor.enabled("Restart at line 13",
      AccessibilityRole.Button), "a restart that would do nothing says so" + at);
    step("line that cannot restart" + at);
    pickLine(editor, 9);
    checkUsable(editor, ["Restart at line 9", "Follow current line"], at);
    step("line picked" + at);

    editor.click("Restart at line 9", AccessibilityRole.Button);
    editor.waitFor("the running program to restart at line 9", _ -> editor.shows("Restarted at line 9."));
    check(!editor.shows("Press Play to run it."), "a restart while running needs no Play" + at);
    editor.waitFor("the running program to reach line 9", _ -> editor.shows("Running · line 9"));
    check(!editor.visible("Follow current line"), "a restart follows the program again" + at);
    step("restarted while running" + at);

    pickLine(editor, 7);
    editor.click(named(editor, ["Pause", "Simulation: Pause"], at), AccessibilityRole.Button);
    editor.waitFor("the program to pause", _ -> editor.shows("Paused · line"));
    editor.click("Restart at line 7", AccessibilityRole.Button);
    check(editor.shows("Restarted at line 7. Press Play to run it."), "the restart says what to do next" + at);
    editor.click(named(editor, ["Play", "Simulation: Play"], at), AccessibilityRole.Button);
    editor.waitFor("the program to run from line 7", _ -> editor.shows("Running · line 7"));
    check(!editor.visible("Follow current line"), "a restart follows the program again" + at);
    step("restarted while paused" + at);
  }

  /** Clicks line `number` of the program listing. */
  static function pickLine(editor:UiDriver, number:Int):Void {
    var text = MachineFixture.program().split("\n")[number - 1];
    editor.clickNode(editor.reveal('Line $number: $text', AccessibilityRole.CollectionItem));
  }

  /** Scrolls to the button and clicks it. */
  static function press(editor:UiDriver, button:String):Void
    editor.clickNode(editor.reveal(button, AccessibilityRole.Button));

  /** Types over the position field of `axis`. */
  static function typeAxis(editor:UiDriver, axis:String, text:String):Void
    editor.replaceText(axis + " target (mm)", text);

  /** The Machine panel says `axis` is at `position`, in millimetres, whether or not it is scrolled to. */
  static function checkAxis(editor:UiDriver, axis:String, position:Float, message:String):Void {
    if (editor.find('$axis · $position mm', AccessibilityRole.Text) != null) return;
    var shown:Array<String> = [];
    editor.tree().walk(node -> {
      if (node.text.startsWith(axis + " · ") && node.text.endsWith(" mm")) shown.push(node.text);
    });
    throw '$message: expected $axis at $position mm, got ' + shown.join(" | ");
  }

  /** Changes and finds settings, looks up a shortcut, and hides and isolates objects from over the 3D view. */
  function editorSettingsAndShortcuts():Void {
    var editor = launch(UiHostContext.detached(fonts, events));
    addObject(editor, "Rectangle");
    addObject(editor, "Mounting plate");
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      lookThroughSettings(editor, at);
      changeVisibility(editor, at);
    }
  }

  /** Editor Settings changes and resets a setting, searches settings and shortcuts, and closes on Escape. */
  function lookThroughSettings(editor:UiDriver, at:String):Void {
    fromMore(editor, "Editor Settings...");
    check(editor.visible("Editor Settings", AccessibilityRole.Dialog), "More opens Editor Settings" + at);
    // The dialog opens on the tab last used.
    editor.click("General", AccessibilityRole.Tab);
    var startPage = "Show at Startup", reset = "Reset Show at Startup to default";
    check(editor.isOn(startPage, AccessibilityRole.Checkbox) && editor.find(reset) == null,
      "the Start page setting is at its default" + at);
    step("general settings" + at);
    editor.click(startPage, AccessibilityRole.Checkbox);
    check(!editor.isOn(startPage, AccessibilityRole.Checkbox), "a click changes the setting" + at);
    step("setting changed" + at);
    editor.click(reset, AccessibilityRole.Button);
    check(editor.isOn(startPage, AccessibilityRole.Checkbox) && editor.find(reset) == null,
      "the reset arrow restores the default and goes away" + at);

    editor.replaceText("Filter Settings", "anti-aliasing");
    check(editor.visible("Anti-Aliasing Samples", AccessibilityRole.Slider)
      && !editor.visible(startPage, AccessibilityRole.Checkbox), "the filter finds a setting in another category" + at);
    step("settings filtered" + at);
    editor.replaceText("Filter Settings", "zzz");
    check(editor.shows("No settings match"), "a filter without matches says so" + at);
    step("no settings match" + at);

    editor.click("Shortcuts", AccessibilityRole.Tab);
    check(editor.isOn("Shortcuts", AccessibilityRole.Tab) && !editor.isOn("General", AccessibilityRole.Tab),
      "Shortcuts is the tab shown" + at);
    step("shortcuts" + at);
    editor.replaceText("Filter by name or shortcut", "editor settings");
    check(editor.visible("Editor Settings... shortcut: Ctrl+,", AccessibilityRole.Button)
      && editor.visible("Remove the shortcuts of Editor Settings...", AccessibilityRole.Button),
      "the shortcut of Editor Settings is listed and can be changed" + at);
    step("shortcuts filtered" + at);

    editor.pressKey(UiKey.Escape);
    checkSettingsClosed(editor, at);
    editor.pressKey(UiKey.Comma, UiModifier.Control);
    check(editor.visible("Editor Settings", AccessibilityRole.Dialog), "the listed shortcut opens the dialog" + at);
    editor.pressKey(UiKey.Escape);
    checkSettingsClosed(editor, at);
    step("settings closed" + at);
  }

  static function checkSettingsClosed(editor:UiDriver, at:String):Void {
    check(editor.find("Editor Settings", AccessibilityRole.Dialog) == null, "Escape closes Editor Settings" + at);
    check(editor.row("Rectangle") != null && editor.row("Mounting plate") != null,
      "Escape from Editor Settings keeps the scene" + at);
  }

  /** The Visibility popup hides, isolates and shows objects as the Hierarchy does, and closes on Escape. */
  function changeVisibility(editor:UiDriver, at:String):Void {
    editor.clickNode(editor.requireRow("Rectangle"));
    editor.click("Component visibility", AccessibilityRole.Button);
    for (name in ["All components", "Rectangle", "Mounting plate"])
      check(editor.isOn(name, AccessibilityRole.Checkbox), 'the popup lists "$name" as shown' + at);
    step("visibility" + at);

    editor.click("Rectangle", AccessibilityRole.Checkbox);
    check(!editor.isOn("Rectangle", AccessibilityRole.Checkbox)
      && editor.isOn("Mounting plate", AccessibilityRole.Checkbox), "a click hides only that object" + at);
    check(editor.require("All components", AccessibilityRole.Checkbox).accessibleValue() == "mixed",
      "All components says that some are hidden" + at);
    check(editor.row("Rectangle (hidden)") != null, "the Hierarchy agrees that it is hidden" + at);
    step("object hidden" + at);
    editor.click("Rectangle", AccessibilityRole.Checkbox);
    check(editor.isOn("Rectangle", AccessibilityRole.Checkbox) && editor.row("Rectangle (hidden)") == null,
      "another click shows it again" + at);

    editor.click("Isolate selected", AccessibilityRole.Button);
    check(editor.isOn("Rectangle", AccessibilityRole.Checkbox)
      && !editor.isOn("Mounting plate · Hidden by parent", AccessibilityRole.Checkbox),
      "isolating hides all but the selected object" + at);
    check(editor.row("Mounting plate (hidden)") != null, "the Hierarchy agrees on what is isolated" + at);
    step("isolated" + at);
    editor.click("Show all", AccessibilityRole.Button);
    for (name in ["Rectangle", "Mounting plate"])
      check(editor.isOn(name, AccessibilityRole.Checkbox), 'Show all shows "$name"' + at);

    editor.pressKey(UiKey.Escape);
    check(editor.find("Show all", AccessibilityRole.Button) == null, "Escape closes the popup" + at);
    check(editor.row("Rectangle") != null && editor.row("Mounting plate") != null,
      "Escape from the popup leaves both objects shown" + at);
    check(editor.enabled("Delete", AccessibilityRole.Button), "the popup keeps the selection" + at);
    step("visibility closed" + at);
  }

  /** Sets up sensors, is refused a duplicate name, moves a mount and undoes it, and looks through the inspection camera. */
  function sensorsAndInspectionCamera():Void {
    for (size in PART_WINDOWS) {
      closeEditor();
      var editor = launch(UiHostContext.detached(fonts, events));
      var at = resizePart(editor, size);
      editor.click("Sensors", AccessibilityRole.Tab);
      editLidar(editor, at);
      refuseDuplicateName(editor, at);
      changeMountOwnership(editor, at);
      addCameraMount(editor, at);
    }
    repairDuplicateNames();
    closeEditor();
    var editor = launchMachine();
    for (size in PART_WINDOWS) checkMachineSensors(editor, resizePart(editor, size));
    lookThroughInspectionCamera(editor);
  }

  /** The scan and mount angles are typed in degrees, and Undo takes one back. */
  function editLidar(editor:UiDriver, at:String):Void {
    press(editor, "LiDAR");
    check(editor.fieldValue("Name") == "lidar 2", "the new LiDAR is the one selected" + at);
    for (field in ["Update rate (Hz)", "Noise σ (m)", "Noise seed"])
      check(editor.find(field, AccessibilityRole.TextField) != null, 'a LiDAR has "$field"' + at);
    commit(editor, "Start angle (°)", "-90");
    commit(editor, "Field of view (°)", "180");
    check(editor.fieldValue("Start angle (°)") == "-90" && editor.fieldValue("Field of view (°)") == "180",
      "the scan angles are kept in degrees" + at);
    step("scan angles" + at);
    var angles = [["Roll (°)", "10"], ["Pitch (°)", "20"], ["Yaw (°)", "30"]];
    for (angle in angles) commit(editor, angle[0], angle[1]);
    for (angle in angles)
      check(editor.fieldValue(angle[0]) == angle[1], '"${angle[0]}" keeps what was typed' + at);
    step("mount angles" + at);
    editor.click("Undo", AccessibilityRole.Button);
    check(editor.fieldValue("Yaw (°)") == "0" && editor.fieldValue("Pitch (°)") == "20",
      "Undo takes back one angle only" + at);
  }

  /** A name another sensor has is refused beside the field, and the sensor keeps its own. */
  function refuseDuplicateName(editor:UiDriver, at:String):Void {
    var refusal = 'Another sensor is already named "lidar 1"';
    commit(editor, "Name", "lidar 1");
    editor.reveal(refusal, AccessibilityRole.Text);
    check(editor.find("lidar 2 · lidar", AccessibilityRole.Button) != null, "a refused name changes nothing" + at);
    step("duplicate name refused" + at);
    commit(editor, "Name", "rear");
    check(editor.find(refusal) == null && editor.find("rear · lidar", AccessibilityRole.Button) != null,
      "a good name is taken and clears the refusal" + at);
  }

  /** An independent mount moves alone. Undo gives back the shared one, with what else it moves. */
  function changeMountOwnership(editor:UiDriver, at:String):Void {
    check(editor.fieldValue("Moves with") == "lidar 1", "a shared mount names what moves with it" + at);
    choose(editor, "Mount ownership", "Independent frame");
    check(editor.fieldValue("Moves with") == "No other sensor", "an independent mount moves alone" + at);
    step("independent mount" + at);
    editor.click("Undo", AccessibilityRole.Button);
    check(editor.fieldValue("Moves with") == "lidar 1", "Undo restores the shared mount" + at);
    editor.click("Redo", AccessibilityRole.Button);
    check(editor.fieldValue("Moves with") == "No other sensor", "Redo separates it again" + at);
  }

  /** A camera added here gives no image, so it says "mount only" and offers neither rate nor noise. */
  function addCameraMount(editor:UiDriver, at:String):Void {
    press(editor, "Camera mount");
    editor.reveal("camera 3 · camera (mount only)", AccessibilityRole.Button);
    check(editor.fieldValue("Output") == "None (mount only)", "the camera's output is none" + at);
    for (field in ["Update rate (Hz)", "Noise σ", "Noise σ (m)", "Noise seed"])
      check(editor.find(field) == null, 'a camera mount has no "$field"' + at);
    step("camera mount" + at);
  }

  /** Two sensors saved under one name are reported at the top of the panel, above everything, until one is renamed. */
  function repairDuplicateNames():Void {
    closeEditor();
    var folder = newFolder(), path = folder + "/sensors.materia";
    var session = new app.ProjectDocumentSession(null, false);
    _ = session.sensors.add("lidar");
    session.save(path);
    session.dispose();
    var saved = std.fs.Files.readText(path).unwrap();
    check(saved.indexOf("lidar 2") >= 0, "the scene is saved with two LiDARs");
    std.fs.Files.writeText(path, saved.replace("lidar 2", "lidar 1")).unwrap();

    var editor = launch(UiHostContext.detached(fonts, events));
    editor.openFile(path);
    editor.click("Sensors", AccessibilityRole.Tab);
    var problem = 'lidar 1: duplicate sensor name "lidar 1"';
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      check(editor.visible(problem, AccessibilityRole.Text), "the duplicate name is reported" + at);
      check(editor.require(problem).viewportBounds().y < editor.require("ROBOTS").viewportBounds().y,
        "the report is above the settings" + at);
      // The two sensors of one name are what this screen reports.
      step("duplicate name reported" + at, ['button "lidar 1 · lidar"']);
    }
    commit(editor, "Name", "front");
    check(editor.find(problem) == null, "renaming one of them clears the report");
  }

  /** A generated machine's sensors come from its project, so none can be added here, and the panel says why. */
  function checkMachineSensors(editor:UiDriver, at:String):Void {
    editor.click("Sensors", AccessibilityRole.Tab);
    editor.reveal("Sensors of this machine are defined in its project", AccessibilityRole.Text);
    for (kind in ["LiDAR", "IMU", "Camera mount"])
      check(!isEnabledAfterReveal(editor, kind), '"$kind" cannot be added to a generated machine' + at);
    check(editor.find("Add robot configuration") == null, "no robot can be added to a generated machine" + at);
    step("machine sensors" + at);
  }

  /** The camera docks, moves over the 3D view, and closes by its button and by Escape, at wide and narrow sizes. */
  function lookThroughInspectionCamera(editor:UiDriver):Void {
    resizePart(editor, PART_WINDOWS[0]);
    editor.click("Simulate", AccessibilityRole.Button);
    // The scene card has a view picker of its own, named like the camera's.
    editor.click("Collapse scene controls", AccessibilityRole.Button);
    for (size in PART_WINDOWS) for (escape in [false, true]) {
      var at = resizePart(editor, size);
      editor.click("Open inspection camera", AccessibilityRole.Button);
      check(editor.visible("Inspection camera", AccessibilityRole.Tab), "Camera opens its panel" + at);
      step("inspection camera docked" + at);
      press(editor, "Picture in picture");
      check(!editor.visible("Inspection camera", AccessibilityRole.Tab)
        && editor.visible("Close inspection camera", AccessibilityRole.Button),
        "the camera moves from its panel to the 3D view" + at);
      step("picture in picture" + at);
      if (escape) {
        zoomToLimit(editor, size == PART_WINDOWS[0], at);
        // Escape is the camera's while the focus is inside it, also when the button that had it is now disabled.
        editor.pressKey(UiKey.Escape);
      } else editor.click("Close inspection camera", AccessibilityRole.Button);
      check(editor.find("Close inspection camera") == null
        && editor.find("Inspection camera", AccessibilityRole.Tab) == null,
        (escape ? "Escape" : "Close") + " closes the camera without docking it" + at);
      step("inspection camera closed" + at);
    }
  }

  /** Zooms in with the button, or out with the button and then the wheel, until that button is disabled. */
  static function zoomToLimit(editor:UiDriver, closer:Bool, at:String):Void {
    var button = closer ? "Zoom +" : "Zoom -";
    editor.click(button, AccessibilityRole.Button);
    if (closer) {
      for (_ in 0...20) if (editor.enabled(button, AccessibilityRole.Button)) editor.click(button,
        AccessibilityRole.Button);
    } else editor.scroll("Inspection camera GPU view", 4000.0, AccessibilityRole.Image);
    check(!editor.enabled(button, AccessibilityRole.Button), '"$button" stops at its limit' + at);
  }

  /** Types `text` over the field `label` and presses Enter. */
  static function commit(editor:UiDriver, label:String, text:String):Void {
    editor.replaceText(label, text);
    editor.pressKey(UiKey.Enter);
  }

  /**
   * Breaks and repairs a building's Code, edits a material, and tells tabs apart and closes them all.
   *
   * The demo's building is a BIM model, which has no Code or materials, so this opens a project of two HXON buildings.
   */
  function codeTabsAndMaterials():Void {
    var folder = newFolder(), project = folder + "/homes.project.hxon", source = readRepository(BUILDING);
    for (name in ["north", "south"]) {
      std.fs.Files.createDirectory(folder + "/" + name).unwrap();
      std.fs.Files.writeText(folder + "/" + name + "/home.hxon", source).unwrap();
    }
    std.fs.Files.writeText(project, [
      'project "Homes" {',
      '  version = 1',
      '  root = "a1"',
      '  document "North" #a1 { kind = "building" source = "north/home.hxon" }',
      '  document "South" #b1 { kind = "building" source = "south/home.hxon" }',
      '}'
    ].join("\n")).unwrap();
    var editor = launchDocument(folder, project);
    editor.click("Code", AccessibilityRole.Tab);
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      repairCode(editor, at);
      editMaterial(editor, at);
      lookThroughDrawings(editor, at);
    }
    resizePart(editor, PART_WINDOWS[0]);
    closeEveryTab(editor, folder);
  }

  /** An error is shown and leads to its line; Undo removes it, and valid text brought back waits without an error. */
  function repairCode(editor:UiDriver, at:String):Void {
    var code = "HXON source", accepted = editor.fieldValue(code);
    check(editor.visible("In sync", AccessibilityRole.Text) && !editor.enabled("Apply", AccessibilityRole.Button),
      "unchanged Code has nothing to apply" + at);
    step("code" + at);

    var renamed = accepted.replace("Apartment", "Studio");
    editor.replaceText(code, renamed);
    editor.pressKey(UiKey.Enter, UiModifier.Control);
    check(editor.visible("In sync", AccessibilityRole.Text) && editor.fieldValue(code) == renamed,
      "Ctrl+Enter applies the text and adds no line" + at);

    editor.replaceText(code, renamed + "\nlevel {");
    editor.pressKey(UiKey.Enter, UiModifier.Control);
    check(editor.visible("Draft has errors", AccessibilityRole.Text), "a broken text says so" + at);
    step("code error" + at);
    var error = startingWith(editor, "Not applied: Line ");
    editor.click(error, AccessibilityRole.Button);
    check(editor.visible(error, AccessibilityRole.Button) && editor.fieldValue(code) == renamed + "\nlevel {",
      "going to the error's line keeps the message and the text" + at);
    step("line of the error" + at);
    editor.click("Undo", AccessibilityRole.Button);
    check(!editor.visible("Draft has errors") && editor.fieldValue(code) == renamed,
      "Undo brings the last good text back without an error" + at);

    restoreDraft(editor, renamed + "\n// checked", at);
    editor.click("Revert", AccessibilityRole.Button);
    check(editor.visible("In sync", AccessibilityRole.Text) && editor.fieldValue(code) == renamed,
      "Revert drops the text that was brought back" + at);
    editor.click("Undo", AccessibilityRole.Button);
    check(editor.fieldValue(code) == accepted, "another Undo takes the applied edit back" + at);
  }

  /** Valid text that Redo brings back is "Restored, not applied", which is no error. */
  function restoreDraft(editor:UiDriver, text:String, at:String):Void {
    // Code applies valid text by itself 0.4 s after the last key. On a machine so busy that this comes before the
    // Undo, there is no unapplied text to bring back, so it is typed again.
    for (_ in 0...5) {
      editor.replaceText("HXON source", text);
      editor.click("Undo", AccessibilityRole.Button);
      editor.click("Redo", AccessibilityRole.Button);
      if (!editor.visible("In sync", AccessibilityRole.Text)) break;
      editor.click("Undo", AccessibilityRole.Button);
    }
    check(editor.visible("Restored, not applied", AccessibilityRole.Text) && !editor.visible("Draft has errors"),
      "text that Redo brings back waits without an error" + at);
    check(editor.fieldValue("HXON source") == text && editor.enabled("Apply", AccessibilityRole.Button),
      "the text is back and can be applied" + at);
    step("restored text" + at);
  }

  /** Escape closes an unchanged form, asks before it loses a changed one, and a second Escape keeps that. */
  function editMaterial(editor:UiDriver, at:String):Void {
    var name = "Material name", question = "Discard the unsaved changes to Test brick?";
    editor.click("Assemblies", AccessibilityRole.Button);
    press(editor, "Material library");
    step("material library" + at);
    press(editor, "New material");
    editor.clickNode(editor.reveal(name, AccessibilityRole.TextField));
    editor.pressKey(UiKey.Escape);
    check(editor.find(name, AccessibilityRole.TextField) == null, "Escape closes an unchanged form" + at);

    press(editor, "New material");
    editor.replaceText(name, "Test brick");
    step("material form" + at);
    editor.pressKey(UiKey.Escape);
    check(editor.visible(question, AccessibilityRole.Text), "Escape asks before losing a changed form" + at);
    step("unsaved material" + at);
    editor.pressKey(UiKey.Escape);
    check(!editor.visible(question) && editor.fieldValue(name) == "Test brick", "a second Escape keeps the form" + at);
    press(editor, "Assemblies");
    check(editor.visible(question, AccessibilityRole.Text), "leaving the library asks too" + at);
    editor.click("Discard changes", AccessibilityRole.Button);
    check(editor.find(name, AccessibilityRole.TextField) == null, "Discard ends the form" + at);
    press(editor, "Properties");
    step("back to properties" + at);
  }

  /** Every plan ribbon tab, the Inspector of a picked element, and each drawing view fit the window. */
  function lookThroughDrawings(editor:UiDriver, at:String):Void {
    editor.click("2D Plan", AccessibilityRole.Tab);
    // The ribbon opens on Model, and clicking the tab in front would collapse it.
    for (tab in ["Structure", "Modify", "Views", "LGS", "Model"]) {
      editor.click('Show $tab tools', AccessibilityRole.Button);
      step("plan ribbon " + tab + at);
    }
    editor.click("2D floor plan", AccessibilityRole.Image);
    check(editor.visible("Delete selected element", AccessibilityRole.Button), "a click on the plan picks a room" + at);
    step("picked on the plan" + at);

    choose(editor, "Document view", "Elevation");
    check(editor.visible("South elevation", AccessibilityRole.Image), "the elevation says which side it shows" + at);
    step("elevation" + at);
    choose(editor, "Document view", "Section");
    editor.click("Apply section offset", AccessibilityRole.Button);
    check(editor.visible("Section view", AccessibilityRole.Image), "the section has a name" + at);
    step("section" + at);
    choose(editor, "Document view", "Sheet");
    editor.click("New drawing sheet", AccessibilityRole.Button);
    check(editor.visible("Drawing sheet view", AccessibilityRole.Image), "the sheet has a name" + at);
    step("sheet" + at);
    editor.click("Undo", AccessibilityRole.Button);
    choose(editor, "Document view", "Plan");
    editor.click("Code", AccessibilityRole.Tab);
  }

  /** Two files of one name show their folders, and closing the last tab leads to the Start page. */
  function closeEveryTab(editor:UiDriver, folder:String):Void {
    var alone = "Close home.hxon (Ctrl+W)", north = "Close north/home.hxon (Ctrl+W)";
    var south = "Close south/home.hxon (Ctrl+W)";
    check(editor.visible(alone, AccessibilityRole.Button), "one tab goes by its file name");
    editor.click("Documents", AccessibilityRole.Tab);
    step("documents");
    editor.click("South", AccessibilityRole.Button);
    check(editor.visible(north, AccessibilityRole.Button) && editor.visible(south, AccessibilityRole.Button),
      "two files of one name show their folders");
    editor.click("Code", AccessibilityRole.Tab);
    step("second building");
    editor.click(app.editor.DocumentTabBar.compactPath(folder + "/north/home.hxon"), AccessibilityRole.Button);
    check(editor.isOn("Code", AccessibilityRole.Tab) && editor.visible(north, AccessibilityRole.Button),
      "the first building is still open");
    step("two tabs");
    editor.click(south, AccessibilityRole.Button);
    check(editor.visible(alone, AccessibilityRole.Button) && !editor.visible(south),
      "the tab that is left needs no folder");
    step("one tab left");
    editor.click(alone, AccessibilityRole.Button);
    check(!editor.visible(alone) && editor.visible("EXAMPLES", AccessibilityRole.Text),
      "closing the last tab shows the Start page");
    step("start page after the last tab");
  }

  /** Inserts extrusions, meets the locks of a part and a building, and takes a sheet through its cutting plan. */
  function extrusionsAndCuttingPlan():Void {
    for (size in PART_WINDOWS) {
      closeEditor();
      var editor = launch(UiHostContext.detached(fonts, events));
      insertExtrusions(editor, resizePart(editor, size));
    }

    closeEditor();
    var part = launch(UiHostContext.detached(fonts, events));
    runFromPalette(part, "New part");
    checkExtrusionLock(part, "This document is a single part. Extrusions can be added to scene documents.",
      SKETCH_PANEL_REPEATS);
    closeEditor();
    var building = UiDriver.openPart(fonts, events, newFolder(), BUILDING, 1600.0, 1000.0);
    open = building;
    building.click("Code", AccessibilityRole.Tab);
    checkExtrusionLock(building, "This document is a building. Extrusions can be added to scene documents.");

    for (size in PART_WINDOWS) {
      closeEditor();
      // The panel reads the plan beside the project, so the shipped one is never written to.
      var folder = newFolder(), path = folder + "/mill.mtrg";
      MachineFixture.write(path);
      std.fs.Files.writeText(path + ".sheet.json", readRepository(CUTTING_PLAN)).unwrap();
      var editor = launchDocument(folder, path);
      editor.waitFor("the project to open", _ -> editor.visible("Usability mill", AccessibilityRole.TreeItem));
      cutSheet(editor, resizePart(editor, size));
    }
  }

  /** A length waits for Enter or Update preview, and a part that cannot be built keeps saying so. */
  function insertExtrusions(editor:UiDriver, at:String):Void {
    // The Inspector of an inserted part has a "Cut length (mm)" too; Machine in front leaves the library's alone.
    editor.click("Machine", AccessibilityRole.Tab);
    runFromPalette(editor, "Extrusion library");
    check(editor.enabled("Insert part", AccessibilityRole.Button), "a scene takes extrusions" + at);
    check(!editor.enabled("Repeat last", AccessibilityRole.Button), "there is nothing to repeat yet" + at);
    step("extrusion library" + at);
    var length = "Cut length (mm)", update = "Update preview (Enter)", failure = "Could not preview part: ";
    editor.replaceText(length, "0");
    check(editor.visible("Enter a positive cut length in mm.", AccessibilityRole.Text)
      && !editor.enabled("Insert part", AccessibilityRole.Button), "a length of zero is refused" + at);
    step("refused length" + at);

    // Shorter than the modelling kernel's tolerance, so there is no solid to show.
    editor.replaceText(length, "0.00000001");
    editor.click(update, AccessibilityRole.Button);
    check(editor.shows(failure) && !editor.enabled("Insert part", AccessibilityRole.Button),
      "a part that cannot be built says so" + at);
    step("preview failed" + at);
    editor.replaceText(length, "250");
    check(editor.shows(failure) && editor.visible(update, AccessibilityRole.Button),
      "the failure stays until the new length is previewed" + at);
    step("preview pending" + at);
    editor.pressKey(UiKey.Enter);
    check(!editor.visible(update) && !editor.shows(failure), "Enter updates the preview" + at);

    editor.click("Insert part", AccessibilityRole.Button);
    check(editor.visible("Repeat last inserts: 20 × 20 · I5 · 250 mm", AccessibilityRole.Text),
      "after an insertion, the library says what Repeat last adds" + at);
    editor.click("Repeat last", AccessibilityRole.Button);
    step("part repeated" + at);
    editor.click("Hierarchy", AccessibilityRole.Tab);
    check(insertedExtrusions(editor) == 2, "both parts are in the scene" + at);
    editor.click("Undo", AccessibilityRole.Button);
    check(insertedExtrusions(editor) == 1, "one Undo takes the repeated part back" + at);
  }

  static function insertedExtrusions(editor:UiDriver):Int
    return [for (row in editor.hierarchyRows()) if (row == "I5-1x1-L250" || row.startsWith("I5-1x1-L250 ")) row].length;

  /** A document that takes no extrusion says which kind it is, and offers a new scene instead. */
  function checkExtrusionLock(editor:UiDriver, reason:String, ?repeats:Array<String>):Void {
    runFromPalette(editor, "Extrusion library");
    for (size in PART_WINDOWS) {
      var at = resizePart(editor, size);
      check(editor.visible(reason, AccessibilityRole.Text), 'the library says "$reason"' + at);
      check(!editor.enabled("Insert part", AccessibilityRole.Button)
        && !editor.enabled("Repeat last", AccessibilityRole.Button) && editor.enabled("New scene",
        AccessibilityRole.Button), "only a new scene is offered" + at);
      step("extrusions locked" + at, repeats);
    }
  }

  /** Allocate, Release and the inline confirmation each show at once, and Undo and Redo follow. */
  function cutSheet(editor:UiDriver, at:String):Void {
    var confirm = "Confirm completed cutting…";
    editor.click("Inspector", AccessibilityRole.Tab);
    editor.reveal("Cut planning", AccessibilityRole.Text);
    // The plan has a history of its own, and until its first edit its buttons are named like the toolbar's.
    step("cutting plan" + at, ['button "Undo"', 'button "Redo"']);
    press(editor, "Show operations");
    check(!isEnabledAfterReveal(editor, "Allocate") && !isEnabledAfterReveal(editor, "Release"),
      "no sheet is chosen yet" + at);
    choose(editor, "Stock sheet", "sheet-001 · available · measured 2440 × 1220 mm");

    press(editor, "Allocate");
    check(isEnabledAfterReveal(editor, "Release") && isEnabledAfterReveal(editor, confirm),
      "allocating offers Release and the cut at once" + at);
    step("sheet allocated" + at);
    press(editor, "Release");
    check(!isEnabledAfterReveal(editor, "Release") && !isEnabledAfterReveal(editor, confirm),
      "releasing takes them away at once" + at);
    press(editor, startingWith(editor, "Undo: "));
    check(isEnabledAfterReveal(editor, "Release"), "Undo allocates the sheet again" + at);
    press(editor, startingWith(editor, "Redo: "));
    check(!isEnabledAfterReveal(editor, "Release"), "Redo releases it again" + at);

    press(editor, "Allocate");
    press(editor, confirm);
    editor.reveal("Record this cut as finished?", AccessibilityRole.Text);
    step("cut confirmation" + at);
    press(editor, "Cancel");
    check(isEnabledAfterReveal(editor, confirm) && !isEnabledAfterReveal(editor, "Revert last cut"),
      "Cancel records nothing" + at);
    press(editor, confirm);
    press(editor, "Record cut");
    check(isEnabledAfterReveal(editor, "Revert last cut") && !isEnabledAfterReveal(editor, confirm),
      "a recorded cut can be reverted, and not recorded again" + at);
    step("cut recorded" + at, ['button "Redo"']);
  }

  // Checks of the audit itself

  /** Each rule reports the mistake it is for, and a correct screen reports nothing. */
  function auditRules():Void {
    var broken = auditOf(new Stack([
      new StackChild("unnamed", new Button("", box(60.0, 24.0)), 10.0, 10.0),
      new StackChild("away", new Button("Away", box(60.0, 24.0)), 500.0, 10.0, 0, null, null, false),
      new StackChild("flat", new Button("Flat", box(60.0, 0.0)), 10.0, 50.0),
      new StackChild("text", new Text("Much too long for its box", box(40.0, 20.0), null,
        TextStyleOverride.paragraph(TextWrap.None)), 10.0, 80.0),
      new StackChild("first", new Button("Same", box(60.0, 24.0)), 10.0, 120.0),
      new StackChild("second", new Button("Same", box(60.0, 24.0)), 100.0, 120.0)
    ]));
    for (rule in [UnlabeledControl, OffscreenControl, ZeroSizeControl, DuplicateLabel])
      check(broken.count(rule) == 1, UiAudit.ruleName(rule) + " is reported once in: " + broken.format());
    check([for (finding in broken.findings) if (finding.rule == TextOverflow
      && finding.subject == 'text "Much too long for its box"') finding].length == 1,
      "text-overflow is reported in: " + broken.format());
    var sound = auditOf(new Column([
      new Keyed("title", new Text("Title")),
      new Keyed("save", new Button("Save", box(80.0, 28.0))),
      new Keyed("open", new Button("Open", box(80.0, 28.0)))
    ]));
    check(sound.controls == 2 && sound.findings.length == 0, "a correct screen is clean: " + sound.format());
  }

  function auditOf(view:View):UiAuditReport {
    var ui = new UiContext(null, fonts);
    var frame = new LayoutFrame(400.0, 300.0);
    var report = UiAudit.inspect(ui.submit(view, frame), frame, fonts);
    ui.dispose();
    return report;
  }

  static function box(width:Float, height:Float):LayoutStyle {
    var style = new LayoutStyle {width = LayoutAxis.fixed(width), height = LayoutAxis.fixed(height)};
    return style;
  }

  // Helpers

  /**
   * A fresh editor in a desktop-sized window, with a workspace of its own. Its 3D panel needs a `host`. With `demo` it
   * opens the demo's scene and building.
   */
  function launch(?host:UiHostContext, demo:Bool = false):UiDriver {
    var workspace = directory + "/" + workspaces++;
    std.fs.Files.createDirectory(workspace).unwrap();
    var editor = new UiDriver(fonts, workspace, 1600.0, 1000.0, null, host, demo);
    open = editor;
    step("launch");
    return editor;
  }

  /** An editor showing a copy of the part `example`, with a workspace of its own. */
  function launchPart(example:String, ?change:String->String):UiDriver {
    var workspace = directory + "/" + workspaces++;
    std.fs.Files.createDirectory(workspace).unwrap();
    var editor = UiDriver.openPart(fonts, events, workspace, example, 1600.0, 1000.0, change);
    open = editor;
    return editor;
  }

  /** An editor showing a fresh copy of `MachineFixture`, opened as a file named at launch is. */
  function launchMachine():UiDriver {
    var workspace = directory + "/" + workspaces++;
    std.fs.Files.createDirectory(workspace).unwrap();
    var path = workspace + "/mill.mtrg";
    MachineFixture.write(path);
    var editor = new UiDriver(fonts, workspace, 1600.0, 1000.0, path, UiHostContext.detached(fonts, events));
    open = editor;
    editor.waitFor("the machine to open", _ -> editor.visible("MACHINE CONTROL", AccessibilityRole.Text));
    return editor;
  }

  /** An editor showing the document at `path`, in a workspace folder of its own. */
  function launchDocument(folder:String, path:String):UiDriver {
    var editor = new UiDriver(fonts, folder, 1600.0, 1000.0, path, UiHostContext.detached(fonts, events));
    open = editor;
    return editor;
  }

  /** A new folder for one editor's workspace and documents, by its real path. */
  function newFolder():String {
    var folder = directory + "/" + workspaces++;
    std.fs.Files.createDirectory(folder).unwrap();
    return std.fs.Files.canonical(folder).unwrap().toString();
  }

  /** Chooses `option` from the drop-down list named `list`. */
  static function choose(editor:UiDriver, list:String, option:String):Void {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    editor.click(option);
  }

  /** The button whose name starts with `start`, such as one that names what it undoes. */
  static function startingWith(editor:UiDriver, start:String):String {
    var found:Array<String> = [];
    editor.tree().walk(node -> {
      var semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.Button) return;
      var label = semantics.label;
      if (label != null && label.startsWith(start)) found.push(label);
    });
    if (found.length != 1) throw '${found.length} buttons start with "$start": ' + found.join(" | ");
    return found[0];
  }

  /** Resizes the window, and returns how messages and steps name the size. */
  static function resizePart(editor:UiDriver, size:Array<Float>):String {
    editor.resize(size[0], size[1]);
    return " at " + size[0] + "x" + size[1];
  }

  /** The part is the first row of the Hierarchy, in sight above its tools. */
  static function checkPartLeads(editor:UiDriver, part:String, at:String):Void {
    var rows = editor.hierarchyRows();
    check(rows.length > 0 && rows[0] == part, 'the Hierarchy leads with "$part"' + at + ", got " + rows.join(" | "));
    var row = editor.require(part, AccessibilityRole.TreeItem).viewportBounds();
    var tools = editor.require("PART TOOLS", AccessibilityRole.Text).viewportBounds();
    check(row.y + row.height <= tools.y, '"$part" is above PART TOOLS' + at);
  }

  static function isEnabledAfterReveal(editor:UiDriver, button:String):Bool
    return UiDriver.isEnabled(editor.reveal(button, AccessibilityRole.Button));

  static function readRepository(path:String):String
    return std.fs.Files.readText(app.RepositoryFiles.resolve(path)).unwrap();

  /** What the opened file holds on disk. */
  static function readFile(editor:UiDriver):String {
    var path = editor.documentPath;
    if (path == null) throw "The editor was not opened with a file";
    return std.fs.Files.readText(path).unwrap();
  }

  function addObject(editor:UiDriver, kind:String):Void {
    editor.click("Add", AccessibilityRole.Button);
    editor.click(kind, AccessibilityRole.MenuItem);
    editor.requireRow(kind);
  }

  /** Runs the first command the palette finds for `query`, a command's name or ID. */
  static function runFromPalette(editor:UiDriver, query:String):Void {
    editor.click("More editor actions");
    editor.click("Open command palette", AccessibilityRole.MenuItem);
    editor.typeText(query);
    editor.pressKey(UiKey.Enter);
  }

  /** Dock tabs have no close button of their own, so the Console is brought forward and closed by command. */
  static function closeConsole(editor:UiDriver):Void {
    editor.click("Console", AccessibilityRole.Tab);
    runFromPalette(editor, "Close panel");
    check(!editor.visible("Console", AccessibilityRole.Tab), "Close panel closes the Console");
  }

  /** Which of `names` the visible button goes by at this window size. */
  static function named(editor:UiDriver, names:Array<String>, at:String):String {
    for (name in names) if (editor.visible(name, AccessibilityRole.Button)) return name;
    throw "No visible button is named " + names.join(" or ") + at;
  }

  static function accessibleName(editor:UiDriver, row:String):String {
    var semantics = editor.requireRow(row).semantics;
    var label = semantics == null ? null : semantics.label;
    return label == null ? "" : label;
  }

  /**
   * The row showing `label` has an accessible name, which should be the one a user reads. A row still announced by its
   * internal ID is reported without failing the journey.
   */
  function checkRowName(editor:UiDriver, label:String):Void {
    var name = accessibleName(editor, label);
    check(name.trim() != "", 'the hierarchy row "$label" has an accessible name');
    observe(name.indexOf(label) >= 0,
      'the hierarchy row shown as "$label" is announced as "$name", which is not its readable name');
  }

  /** Clicks the tab strip's New tab, whose name ends in the shortcut it has now. */
  static function openNewTab(editor:UiDriver):Void {
    var names = [for (label in editor.labels(AccessibilityRole.Button)) if (label.startsWith("New tab")) label];
    check(names.length == 1, "the tab strip offers one New tab");
    editor.click(names[0], AccessibilityRole.Button);
  }

  /** What the Inspector says of a sketch with something in it; null when the sketch is empty or none is open. */
  static function sketchStatus(editor:UiDriver):Null<String> {
    for (label in editor.labels(AccessibilityRole.Text))
      if (label.indexOf("degrees of freedom") >= 0) return label;
    return null;
  }

  static function checkEmptySketch(editor:UiDriver, action:String):Void {
    check(editor.visible("Sketch", AccessibilityRole.Tab), action + " keeps the sketch open");
    check(editor.shows("Sketch is empty"), action + " leaves the sketch without its rectangle");
    check(editor.row("Part") != null, action + " keeps the part");
  }

  /** The open menu offering `item` closes on Escape, and nothing else happens to the scene. */
  function escapeMenu(editor:UiDriver, item:String, menu:String):Void {
    check(editor.visible(item, AccessibilityRole.MenuItem), menu + " opens");
    step(menu);
    editor.pressKey(UiKey.Escape);
    check(editor.labels(AccessibilityRole.MenuItem).length == 0, "Escape closes " + menu);
    check(editor.row("Rectangle") != null, "Escape from " + menu + " keeps the object");
  }

  /** Runs an item of the More menu, scrolling the menu to it as a small window needs. */
  static function fromMore(editor:UiDriver, item:String):Void {
    editor.click("More editor actions");
    editor.clickNode(editor.reveal(item, AccessibilityRole.MenuItem));
  }

  /** Each named button can be seen and used, and the audit finds nothing flat, cut off or overflowing in it. */
  function checkUsable(editor:UiDriver, names:Array<String>, at:String):Void {
    var findings = UiAudit.inspect(editor.tree(), editor.frame, fonts).findings;
    for (name in names) {
      check(editor.visible(name, AccessibilityRole.Button) && editor.enabled(name, AccessibilityRole.Button),
        '"$name" is usable' + at);
      var button = UiDriver.describe(editor.require(name, AccessibilityRole.Button));
      for (finding in findings) {
        if (finding.rule != ZeroSizeControl && finding.rule != OffscreenControl && finding.rule != TextOverflow)
          continue;
        // The finding is about the button itself, or about the text inside it.
        check(finding.subject != button && finding.place.indexOf(button) < 0, finding.toString() + at);
      }
    }
  }

  static function examplesShown(editor:UiDriver):Int {
    for (label in editor.labels(AccessibilityRole.Text)) {
      if (!label.endsWith(" examples") && !label.endsWith(" example")) continue;
      return Int.parse(label.split(" ")[0]).unwrap();
    }
    throw "The Start page does not say how many examples it shows";
  }

  static function check(value:Bool, message:String):Void if (!value) throw message;

  /** Notes something that gets in a user's way without stopping the journey. */
  function observe(good:Bool, problem:String):Void if (!good) observations.push(journey + ": " + problem);

  /**
   * Audits the frame the journey has reached. `repeats` are the controls, as `UiDriver.describe` names them, that may
   * share their name with another in this frame; every other rule still holds for them.
   */
  function step(name:String, ?repeats:Array<String>):Void {
    var editor = open;
    if (editor == null) return;
    audits++;
    for (finding in UiAudit.inspect(editor.tree(), editor.frame, fonts).findings) {
      if (repeats != null && finding.rule == DuplicateLabel && repeats.indexOf(finding.subject) >= 0) continue;
      var key = finding.key();
      var seen = findings.get(key);
      if (seen == null) {
        seen = new SeenFinding(finding);
        findings.set(key, seen);
        findingOrder.push(key);
      }
      seen.steps.push(journey + "/" + name);
    }
  }

  /** Audits the frame in each of `PART_WINDOWS`, and leaves the window at the first size. */
  function stepAtEverySize(name:String):Void {
    var editor = open;
    if (editor == null) return;
    for (size in PART_WINDOWS) step(name + resizePart(editor, size));
    resizePart(editor, PART_WINDOWS[0]);
  }

  function report():Void {
    println('UX audit: $audits frames, ${findingOrder.length} distinct findings');
    for (key in findingOrder) {
      var seen = findings.get(key);
      if (seen == null) continue;
      var steps = seen.steps;
      println("  - " + seen.finding.toString());
      println("      seen in " + steps[0] + (steps.length == 1 ? "" : " and " + (steps.length - 1) + " more"));
    }
    println('Observations: ${observations.length}');
    for (observation in observations) println("  - " + observation);
  }
}
