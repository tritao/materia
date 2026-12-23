package usability;

import haxeon.platform.app.PlatformClock;
import haxeon.platform.app.Runtime;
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
    {name: "minimalWidth600", run: suite -> suite.minimalWidth600()}
  ];

  /** The accessible name of the open command palette. */
  static inline var PALETTE = "Command palette";

  final fonts:FontCollection;
  final directory:String;
  final findings:Map<String, SeenFinding> = new Map();
  final findingOrder:Array<String> = [];
  final observations:Array<String> = [];
  var journey = "";
  var audits = 0;
  var workspaces = 0;
  var open:Null<UiDriver> = null;

  function new(fonts:FontCollection, directory:String) {
    this.fonts = fonts;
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
    var suite = new UsabilitySuite(fonts, directory);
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
    var editor = open;
    open = null;
    if (editor != null) editor.dispose();
    if (passed) println('ok   $name (' + Math.round((PlatformClock.now() - started) * 1000) + " ms)");
    return passed;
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

    editor.click("Welding", AccessibilityRole.Button);
    check(editor.visible("Robot welding", AccessibilityRole.Text), "a category shows its own examples");
    check(!editor.visible("Open Picking station"), "a category hides the others");
    step("category");

    editor.replaceText("Search examples...", "no such example");
    check(editor.visible("Clear filters", AccessibilityRole.Button), "an empty search offers a way out");
    step("empty search");
    editor.click("Clear filters");
    check(editor.fieldValue("Search examples...") == "" && editor.visible("Open Picking station"),
      "clearing the filters brings every example back");

    var count = examplesShown(editor);
    editor.replaceText("Search examples...", "picking");
    check(editor.visible("Open Picking station") && examplesShown(editor) < count, "the search narrows the examples");
    editor.click("Clear search");
    check(examplesShown(editor) == count, "clearing the search restores them");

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
    editor.waitFor("the return to Design", _ -> editor.shows("Design ·") && editor.row("Rectangle") != null);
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
    var style = new LayoutStyle();
    style.width = LayoutAxis.fixed(width);
    style.height = LayoutAxis.fixed(height);
    return style;
  }

  // Helpers

  /** A fresh editor in a desktop-sized window, with a workspace of its own. */
  function launch():UiDriver {
    var workspace = directory + "/" + workspaces++;
    std.fs.Files.createDirectory(workspace).unwrap();
    var editor = new UiDriver(fonts, workspace, 1600.0, 1000.0);
    open = editor;
    step("launch");
    return editor;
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

  /** Audits the frame the journey has reached. */
  function step(name:String):Void {
    var editor = open;
    if (editor == null) return;
    audits++;
    for (finding in UiAudit.inspect(editor.tree(), editor.frame, fonts).findings) {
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
