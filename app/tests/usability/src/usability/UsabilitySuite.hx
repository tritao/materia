package usability;

import haxeon.platform.app.PlatformClock;
import haxeon.platform.app.Runtime;
import haxeon.platform.event.EventPump;
import haxeon.ui.Color;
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
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyType;
import haxeon.ui.properties.PropertyEditor;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.theme.Theme;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack;
import haxeon.ui.widgets.text.Text;
import usability.UiAudit.UiAuditReport;
import usability.UiAudit.UiFinding;
import usability.UiAudit.UiRule;

/** Metadata carried by a usability journey for visual recording and gallery grouping. */
private typedef JourneyMeta = {
  var domain:String;
  var subcategory:String;
  var title:String;
  var tier:String;
  @:optional var flagship:Bool;
}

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
  static final journeys:Array<{
    name:String,
    domain:String,
    subcategory:String,
    title:String,
    tier:String,
    ?flagship:Bool,
    run:(UsabilitySuite) -> Void
  }> = [
    {
      name: "startPageDiscovery",
      domain: "Workspace & Shell",
      subcategory: "Onboarding & Editing",
      title: "Start Page & Templates",
      tier: "walkthrough",
      flagship: true,
      run: suite -> suite.startPageDiscovery()
    },
    {
      name: "basicSceneEditing",
      domain: "Workspace & Shell",
      subcategory: "Onboarding & Editing",
      title: "Basic Scene Editing",
      tier: "walkthrough",
      flagship: true,
      run: suite -> suite.basicSceneEditing()
    },
    {
      name: "hierarchySearchAndVisibility",
      domain: "Workspace & Shell",
      subcategory: "Onboarding & Editing",
      title: "Hierarchy, Search & Visibility",
      tier: "walkthrough",
      run: suite -> suite.hierarchySearchAndVisibility()
    },
    {
      name: "designSimulateLoop",
      domain: "Workspace & Shell",
      subcategory: "Onboarding & Editing",
      title: "Design & Simulate Loop",
      tier: "walkthrough",
      run: suite -> suite.designSimulateLoop()
    },
    {
      name: "responsiveShellWidths",
      domain: "Workspace & Shell",
      subcategory: "Layout & Chrome",
      title: "Responsive Shell Widths",
      tier: "qa",
      run: suite -> suite.responsiveShellWidths()
    },
    {
      name: "reopenClosedPanels",
      domain: "Workspace & Shell",
      subcategory: "Layout & Chrome",
      title: "Reopen Closed Panels",
      tier: "qa",
      run: suite -> suite.reopenClosedPanels()
    },
    {
      name: "tabUnification",
      domain: "Workspace & Shell",
      subcategory: "Layout & Chrome",
      title: "Tab Unification",
      tier: "qa",
      run: suite -> suite.tabUnification()
    },
    {
      name: "errorStatusBar",
      domain: "Workspace & Shell",
      subcategory: "Settings & Input",
      title: "Error Status Bar",
      tier: "qa",
      run: suite -> suite.errorStatusBar()
    },
    {
      name: "sketchPreservation",
      domain: "CAD & Mechanical",
      subcategory: "Sketching",
      title: "Sketch Preservation",
      tier: "walkthrough",
      flagship: true,
      run: suite -> suite.sketchPreservation()
    },
    {
      name: "keyboardAndEscape",
      domain: "Workspace & Shell",
      subcategory: "Settings & Input",
      title: "Keyboard & Escape",
      tier: "qa",
      run: suite -> suite.keyboardAndEscape()
    },
    {
      name: "minimalWidth600",
      domain: "Workspace & Shell",
      subcategory: "Layout & Chrome",
      title: "Minimal Width (600px)",
      tier: "qa",
      run: suite -> suite.minimalWidth600()
    },
    {
      name: "cadPartInspectAndEdit",
      domain: "CAD & Mechanical",
      subcategory: "Parametric Modeling",
      title: "Part Inspect & Edit",
      tier: "walkthrough",
      flagship: true,
      run: suite -> CadAndBimBasicsJourneys.cadPartInspectAndEdit(suite)
    },
    {
      name: "cadPartHistoryAndRecovery",
      domain: "CAD & Mechanical",
      subcategory: "Parametric Modeling",
      title: "Part History & Recovery",
      tier: "walkthrough",
      flagship: true,
      run: suite -> CadAndBimBasicsJourneys.cadPartHistoryAndRecovery(suite)
    },
    {
      name: "cadPartBrokenReference",
      domain: "CAD & Mechanical",
      subcategory: "Parametric Modeling",
      title: "Broken Reference Recovery",
      tier: "qa",
      run: suite -> CadAndBimBasicsJourneys.cadPartBrokenReference(suite)
    },
    {
      name: "cadNewPartAndDeleteFeature",
      domain: "CAD & Mechanical",
      subcategory: "Parametric Modeling",
      title: "New Part & Delete Feature",
      tier: "qa",
      run: suite -> CadAndBimBasicsJourneys.cadNewPartAndDeleteFeature(suite)
    },
    {
      name: "cadFirstPartFromScratch",
      domain: "CAD & Mechanical",
      subcategory: "Parametric Modeling",
      title: "First Part from Scratch",
      tier: "walkthrough",
      flagship: true,
      run: suite -> CadFirstPartJourney.run(suite)
    },
    {
      name: "cadSketchAndFeatureKeyboard",
      domain: "CAD & Mechanical",
      subcategory: "Sketching",
      title: "Sketch & Feature Keyboard",
      tier: "qa",
      run: suite -> CadAndBimBasicsJourneys.cadSketchAndFeatureKeyboard(suite)
    },
    {
      name: "sheetMetalAndAssemblyJourney",
      domain: "CAD & Mechanical",
      subcategory: "Sheet Metal & Assemblies",
      title: "Sheet Metal & Assembly",
      tier: "walkthrough",
      flagship: true,
      run: suite -> SheetMetalAndAssemblyJourney.run(suite)
    },
    {
      name: "cadMultiPartAssemblyAuthoring",
      domain: "CAD & Mechanical",
      subcategory: "Sheet Metal & Assemblies",
      title: "Multi-Part Assembly Authoring",
      tier: "walkthrough",
      flagship: true,
      run: suite -> CadMultiPartAssemblyJourney.run(suite)
    },
    {
      name: "hobberAndSketchJourney",
      domain: "CAD & Mechanical",
      subcategory: "Sketching",
      title: "Hobber & Sketch",
      tier: "walkthrough",
      run: suite -> HobberAndSketchJourney.run(suite)
    },
    {
      name: "bimAndTelemetryBasics",
      domain: "Architecture & BIM",
      subcategory: "Core Workflow & Plan",
      title: "BIM & Telemetry Basics",
      tier: "qa",
      run: suite -> CadAndBimBasicsJourneys.bimAndTelemetryBasics(suite)
    },
    {
      name: "bimBeginnerWorkflow",
      domain: "Architecture & BIM",
      subcategory: "Core Workflow & Plan",
      title: "Beginner Floor Plan",
      tier: "walkthrough",
      flagship: true,
      run: suite -> CadAndBimBasicsJourneys.bimBeginnerWorkflow(suite)
    },
    {
      name: "bimOpeningsJourney",
      domain: "Architecture & BIM",
      subcategory: "Core Workflow & Plan",
      title: "Doors, Windows & Openings",
      tier: "walkthrough",
      run: suite -> BimOpeningsJourney.run(suite)
    },
    {
      name: "bimStructureWorkflow",
      domain: "Architecture & BIM",
      subcategory: "Structure, Terrain & Interiors",
      title: "Structural Framing",
      tier: "walkthrough",
      run: suite -> BimStructureJourney.run(suite)
    },
    {
      name: "bimLgsJourney",
      domain: "Architecture & BIM",
      subcategory: "Structure, Terrain & Interiors",
      title: "Light-Gauge Steel (LGS)",
      tier: "walkthrough",
      run: suite -> BimLgsJourney.run(suite)
    },
    {
      name: "bimRenovationJourney",
      domain: "Architecture & BIM",
      subcategory: "Phasing & Deliverables",
      title: "Renovation Phasing",
      tier: "walkthrough",
      run: suite -> BimRenovationJourney.run(suite)
    },
    {
      name: "bimTerrainJourney",
      domain: "Architecture & BIM",
      subcategory: "Structure, Terrain & Interiors",
      title: "Site & Terrain",
      tier: "walkthrough",
      run: suite -> BimTerrainJourney.run(suite)
    },
    {
      name: "bimCabinetryJourney",
      domain: "Architecture & BIM",
      subcategory: "Structure, Terrain & Interiors",
      title: "Cabinetry & Interiors",
      tier: "walkthrough",
      run: suite -> BimCabinetryJourney.run(suite)
    },
    {
      name: "bimDeliverablesJourney",
      domain: "Architecture & BIM",
      subcategory: "Phasing & Deliverables",
      title: "Sheets & Deliverables",
      tier: "walkthrough",
      run: suite -> BimDeliverablesJourney.run(suite)
    },
    {
      name: "printingCncExtrusionJourney",
      domain: "Manufacturing & CNC",
      subcategory: "Printing, CNC & Control",
      title: "Printing, CNC & Extrusion",
      tier: "walkthrough",
      run: suite -> PrintingCncExtrusionJourney.run(suite)
    },
    {
      name: "previewAvailabilityAndTelemetry",
      domain: "Manufacturing & CNC",
      subcategory: "Printing, CNC & Control",
      title: "Preview & Telemetry",
      tier: "qa",
      run: suite -> MachineAndWorkbenchJourneys.previewAvailabilityAndTelemetry(suite)
    },
    {
      name: "machineControlAndCnc",
      domain: "Manufacturing & CNC",
      subcategory: "Printing, CNC & Control",
      title: "Machine Control & CNC",
      tier: "walkthrough",
      flagship: true,
      run: suite -> MachineAndWorkbenchJourneys.machineControlAndCnc(suite)
    },
    {
      name: "editorSettingsAndShortcuts",
      domain: "Workspace & Shell",
      subcategory: "Settings & Input",
      title: "Settings & Shortcuts",
      tier: "walkthrough",
      run: suite -> suite.editorSettingsAndShortcuts()
    },
    {
      name: "extensionsManagerJourney",
      domain: "Workspace & Shell",
      subcategory: "Settings & Input",
      title: "Extensions Manager",
      tier: "walkthrough",
      flagship: true,
      run: suite -> ExtensionsManagerJourney.run(suite)
    },
    {
      name: "sensorsAndInspectionCamera",
      domain: "Robotics & Vision",
      subcategory: "Sensors & Automation",
      title: "Sensors & Inspection Camera",
      tier: "walkthrough",
      run: suite -> MachineAndWorkbenchJourneys.sensorsAndInspectionCamera(suite)
    },
    {
      name: "roboticsTendingVisionJourney",
      domain: "Robotics & Vision",
      subcategory: "Sensors & Automation",
      title: "Robotics Tending & Vision",
      tier: "walkthrough",
      flagship: true,
      run: suite -> RoboticsTendingVisionJourney.run(suite)
    },
    {
      name: "roboticsMissionJourney",
      domain: "Robotics & Vision",
      subcategory: "Sensors & Automation",
      title: "Robotics Mission Planning",
      tier: "walkthrough",
      run: suite -> RoboticsTendingVisionJourney.runMission(suite)
    },
    {
      name: "codeTabsAndMaterials",
      domain: "Manufacturing & CNC",
      subcategory: "Code, Materials & Cutting",
      title: "Code Tabs & Materials",
      tier: "walkthrough",
      run: suite -> MachineAndWorkbenchJourneys.codeTabsAndMaterials(suite)
    },
    {
      name: "extrusionsAndCuttingPlan",
      domain: "Manufacturing & CNC",
      subcategory: "Code, Materials & Cutting",
      title: "Extrusions & Cutting Plan",
      tier: "walkthrough",
      run: suite -> MachineAndWorkbenchJourneys.extrusionsAndCuttingPlan(suite)
    }
  ];

  /** The accessible name of the open command palette. */
  static inline final PALETTE = "Command palette";
  /** The accessible name of the Delete button in PART TOOLS, which tells it from the scene's Delete. */
  static inline final DELETE_FEATURE = "Delete feature";
  /** The sketch tools over the 3D view, in order. */
  static final SKETCH_TOOLS = [
    "Select",
    "Line",
    "Rectangle",
    "Circle",
    "Arc",
    "Ellipse",
    "Slot",
    "Polygon",
    "Fillet",
    "Trim",
    "Offset",
    "Mirror",
    "Linear pattern",
    "Circular pattern",
    "Dimension",
    "Construction",
    "Slice"
  ];
  /**
   * The buttons that are on screen twice by design while the Sketch panel is in front: it repeats the tools over the
   * 3D view, and has an Undo and Redo named like the toolbar's.
   */
  static final SKETCH_PANEL_REPEATS = [for (name in SKETCH_TOOLS.concat(["Undo", "Redo"])) 'button "$name"'];
  /** Where the example parts are, from the repository root. */
  static inline final PARTS = "cad/examples/";
  /** The window sizes the part, BIM, telemetry, settings and visibility screens are audited at. */
  static final PART_WINDOWS = [[1600.0, 1000.0], [900.0, 720.0]];

  /** The window sizes the machine journey runs at, down to one with narrow docks. */
  static final MACHINE_WINDOWS = [[1600.0, 1000.0], [1200.0, 800.0], [960.0, 720.0], [900.0, 720.0]];

  /** The building the Code, Materials and extrusion lock steps work on, always as a copy. */
  static inline final BUILDING = "aec/arch/examples/apartment.hxon";
  /** The cutting plan fixture, always read from a copy beside a temporary project. */
  static inline final CUTTING_PLAN =
    "app/tests/fixtures/cutting-plan/materia.project.hxon.sheet.json";

  /** The accessible names of the plan's Room tool and of the button between the simple tools and all of them. */
  static inline final ROOM_TOOL = "Drag to draw a room · Esc returns to Select";
  static inline final TOOL_SET = "Toggle simple BIM toolbar";
  /** How the plan's warnings button is named; the number of warnings follows. */
  static inline final CHECKS = "Building checks: ";
  static inline final STATUS_BAR_HEIGHT = 28.0;

  final findings:Map<String, SeenFinding> = Map();
  final findingOrder:Array<String> = [];
  final observations:Array<String> = [];
  final recorder:Null<VisualRecorder>;
  var journey = "";
  var audits = 0;
  var workspaces = 0;
  var open:Null<UiDriver> = null;

  function new(final fonts:FontCollection, final events:EventPump, final directory:String,
      ?recorder:VisualRecorder, final darkTheme:Bool = false) {
    this.recorder = recorder;
  }

  function theme():Null<Theme> return darkTheme ? Theme.dark() : recorder?.theme();

  public static function main():Int {
    app.desktop.BuiltinWorkbenches.install();
    final wanted:Array<String> = [];
    var strict = false;
    var visualDir:Null<String> = null;
    var recordVideo = false;
    var darkTheme = false;
    var cleanOverlay = false;
    var burnHud = false;
    var pixelScale = 1.0;
    var fps = 30;
    var pace = 1.0;
    for (argument in std.process.Environment.arguments()) {
      if (argument == "--list" || argument == "--list-journeys") {
        for (entry in journeys) println(entry.name);
        return 0;
      }
      if (argument == "--strict") strict = true;
      else if (argument == "--clean") cleanOverlay = true;
      else if (argument == "--burn-hud") burnHud = true;
      else if (argument == "--dark" || argument == "--theme=dark") darkTheme = true;
      else if (argument == "--light" || argument == "--theme=light") darkTheme = false;
      else if (argument.startsWith("--visual=")) visualDir = argument.removePrefix("--visual=");
      else if (argument == "--visual") visualDir = "app/build/usability-visual";
      else if (argument.startsWith("--video=")) {
        visualDir = argument.removePrefix("--video=");
        recordVideo = true;
      } else if (argument == "--video") {
        visualDir = "app/build/usability-visual";
        recordVideo = true;
      } else if (argument.startsWith("--scale=")) {
        final parsed = Float.parse(argument.removePrefix("--scale="));
        switch parsed {
          case Ok(v) if (v > 0.0 && v <= 4.0): pixelScale = v;
          case _:
            println('Invalid --scale value: "$argument"');
            return 2;
        }
      } else if (argument.startsWith("--fps=")) {
        final parsed = Int.parse(argument.removePrefix("--fps="));
        switch parsed {
          case Ok(v) if (v >= 5 && v <= 60): fps = v;
          case _:
            println('Invalid --fps value: "$argument"');
            return 2;
        }
      } else if (argument.startsWith("--pace=")) {
        final parsed = Float.parse(argument.removePrefix("--pace="));
        switch parsed {
          case Ok(v) if (v >= 0.1 && v <= 5.0): pace = v;
          case _:
            println('Invalid --pace value: "$argument"');
            return 2;
        }
      } else if ([for (journey in journeys) if (journey.name == argument) journey].length == 1) {
        wanted.push(argument);
      } else {
        println('Unknown argument "$argument"; options: --strict --visual[=DIR] --video[=DIR] --dark --burn-hud --clean --scale=N --fps=N --pace=N; journeys: '
          + [for (journey in journeys) journey.name].join(", "));
        return 2;
      }
    }
    final runtime = Runtime.start();
    // The fonts the desktop editor measures its text with.
    final fonts = FontCollection.create();
    fonts.addDefaultFonts();
    final directory = "/tmp/materia-usability-" + std.process.Environment.id();
    std.fs.Files.createDirectory(directory).unwrap();
    final recorder:Null<VisualRecorder> = visualDir == null ? null : VisualRecorder(fonts, runtime.events, {
      outputDir: visualDir,
      recordVideo: recordVideo,
      darkTheme: darkTheme,
      pixelScale: pixelScale,
      fps: fps,
      pace: pace,
      cleanOverlay: cleanOverlay,
      burnHud: burnHud
    });
    final suite = UsabilitySuite(fonts, runtime.events, directory, recorder, darkTheme);
    final failures = suite.run(wanted);
    if (recorder != null) {
      recorder.writeManifest();
      println('Visual capture written to ${recorder.options.outputDir}/manifest.json');
      recorder.dispose();
    }
    suite.report();
    fonts.dispose();
    runtime.dispose();
    final problems = suite.findingOrder.length + suite.observations.length;
    println(failures == 0 ? "Usability journeys passed" : '$failures usability checks failed');
    return failures > 0 || (strict && problems > 0) ? 1 : 0;
  }

  function run(wanted:Array<String>):Int {
    var failures = attempt("auditRules", auditRules, false) ? 0 : 1;
    for (entry in journeys) {
      if (wanted.length > 0 && !wanted.contains(entry.name)) continue;
      if (!attempt(entry.name, () -> entry.run(this), true, entry)) {
        failures++;
      }
    }
    return failures;
  }

  /** Runs one journey, so that one failing leaves the others to run. */
  function attempt(name:String, body:() -> Void, record:Bool, ?meta:JourneyMeta):Bool {
    journey = name;
    if (record) {
      recorder?.beginJourney(name, meta?.domain, meta?.subcategory, meta?.title, meta?.tier,
        meta?.flagship == true);
    }
    final started = PlatformClock.now();
    var passed = true;
    var failureText:Null<String> = null;
    try body() catch (error:Exception) {
      passed = false;
      failureText = '$error';
      println('FAIL $name: $error');
    }
    final durationMs = Math.round((PlatformClock.now() - started) * 1000);
    if (record) recorder?.endJourney(passed, failureText, durationMs);
    closeEditor();
    if (passed) println('ok   $name ($durationMs ms)');
    return passed;
  }

  /** Closes the editor the journey has open, if any. */
  function closeEditor():Void {
    final editor = open;
    open = null;
    editor?.dispose();
  }

  // Journeys

  /** Finds the examples from a fresh editor, narrows them down, recovers from an empty search, and starts a scene. */
  function startPageDiscovery():Void {
    final editor = launch();
    narrate("Open the More menu to reach editor actions, panels, and the Start page.");
    editor.click("More editor actions");
    step("more menu");

    narrate("Choose Show Start page to browse new-file starters, recent files, and curated templates.");
    editor.click("Show Start page", AccessibilityRole.MenuItem);
    check(editor.visible("EXAMPLES", AccessibilityRole.Text), "the Start page shows its examples");
    check(editor.visible("Empty scene", AccessibilityRole.Button)
      && editor.visible("Open file...", AccessibilityRole.Button), "the Start page offers a new scene and a file");
    step("start page");

    narrate("Filter examples by domain, such as CAD and design, to focus on mechanical starters.");
    editor.clickNode(editor.reveal("CAD & design", AccessibilityRole.Button));
    editor.reveal("Aluminium extrusion frame", AccessibilityRole.Text);
    check(editor.visible("Aluminium extrusion frame", AccessibilityRole.Text), "a category shows its own examples");
    check(editor.find("Open Robotic Bin-Picking Station") == null, "a category hides the others");
    step("category");

    narrate("Search across templates; when nothing matches, one click clears all active filters.");
    editor.replaceText("Search examples...", "no such example");
    editor.reveal("Clear filters", AccessibilityRole.Button);
    check(editor.visible("Clear filters", AccessibilityRole.Button), "an empty search offers a way out");
    step("empty search");

    narrate("Clear filters, search for picking stations, and scroll through robotics and manufacturing templates.");
    editor.click("Clear filters");
    editor.reveal("Open Robotic Bin-Picking Station");
    check(editor.fieldValue("Search examples...") == "" && editor.visible("Open Robotic Bin-Picking Station"),
      "clearing the filters brings every example back");

    final count = examplesShown(editor);
    editor.replaceText("Search examples...", "picking");
    editor.reveal("Open Robotic Bin-Picking Station");
    check(editor.visible("Open Robotic Bin-Picking Station") && examplesShown(editor) < count,
      "the search narrows the examples");
    editor.click("Clear search");
    check(examplesShown(editor) == count, "clearing the search restores them");

    editor.reveal("Open UR and FAIRINO reference arms", AccessibilityRole.Button);
    editor.scroll("Open UR and FAIRINO reference arms", 300.0, AccessibilityRole.Button);
    check(!editor.visible("NEW FILE", AccessibilityRole.Text), "the wheel scrolls the page");
    editor.reveal("Open Gantry Picker", AccessibilityRole.Button);
    step("scrolled examples");

    narrate("Finally, choose Empty scene to jump straight into a clean 3D workspace.");
    editor.reveal("Empty scene", AccessibilityRole.Button);
    editor.click("Empty scene", AccessibilityRole.Button);
    observe(!editor.visible("EXAMPLES"),
      "choosing \"Empty scene\" leaves the Start page over the 3D view; the new scene is behind it");
    check(editor.enabled("Add", AccessibilityRole.Button), "a new scene can be built on");
    step("empty scene");
  }

  /** Adds an object, selects and edits it in the Inspector, undoes and redoes, and deletes it. */
  function basicSceneEditing():Void {
    final editor = launch();
    check(!editor.enabled("Undo", AccessibilityRole.Button), "a new scene has nothing to undo");
    narrate("Add a Rectangle from the Scene panel; it appears selected in the Hierarchy and status bar.");
    addObject(editor, "Rectangle");
    check(editor.shows("Rectangle selected"), "the status bar names the new object");
    step("object added");

    narrate("Double-click the row to frame it, then move its X position to 2.5 meters in the Inspector.");
    editor.clickNode(editor.requireRow("Rectangle"));
    check(editor.visible("Position X (m)", AccessibilityRole.TextField), "the Inspector shows the selected object");
    checkRowName(editor, "Rectangle");

    editor.doubleClick("Rectangle", AccessibilityRole.Text);
    check(editor.consoleText().contains("Framed"), "double-clicking a row frames its object");

    final field = "Position X (m)";
    final before = editor.fieldValue(field);
    editor.replaceText(field, "2.5");
    editor.pressKey(UiKey.Enter);
    check(editor.fieldValue(field) == "2.5", "Enter commits the typed position, got " + editor.fieldValue(field));
    step("position edited");

    narrate("Use Undo and Redo in the toolbar to step cleanly through the transform edit.");
    editor.click("Undo", AccessibilityRole.Button);
    check(editor.fieldValue(field) == before, 'Undo restores $before, got ' + editor.fieldValue(field));
    check(editor.enabled("Redo", AccessibilityRole.Button), "Redo becomes available");
    editor.click("Redo", AccessibilityRole.Button);
    check(editor.fieldValue(field) == "2.5", "Redo applies the position again, got " + editor.fieldValue(field));
    step("transform history");

    narrate("Rename the object to Table and verify Ctrl+Z and Ctrl+Shift+Z undo and redo the rename.");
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

    narrate("Delete removes the selected object from the scene, and Undo brings it right back.");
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
    final editor = launch();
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
    final editor = launch();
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
    final editor = launch();
    addObject(editor, "Rectangle");
    for (size in [[1600.0, 1000.0], [1024.0, 768.0], [800.0, 600.0]]) {
      editor.resize(size[0], size[1]);
      final at = " at " + size[0] + "x" + size[1];
      // A compact toolbar shows icons only, which are named by their commands.
      final design = named(editor, ["Design", "Design mode"], at);
      final simulate = named(editor,
        ["Simulate", "Simulate mode"], at);
      final play = named(editor, ["Play", "Simulation: Play"], at);
      for (name in ["New", "Open", "Save", "Undo", design, simulate, play, "More editor actions", "Add", "Delete"])
        check(editor.enabled(name, AccessibilityRole.Button), '"$name" is usable' + at);
      check(editor.row("Rectangle") != null, "the hierarchy lists the object" + at);
      step("design" + at);
      final field = editor.reveal("Position X (m)", AccessibilityRole.TextField);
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

  /** Starts with the Console closed, and opens and closes it from the More menu and from the command palette. */
  function reopenClosedPanels():Void {
    final editor = launch();
    check(!editor.visible("Console", AccessibilityRole.Tab), "Console starts closed on a fresh launch");
    check(editor.visible("Hierarchy", AccessibilityRole.Tab) && editor.visible("Inspector", AccessibilityRole.Tab),
      "starting with the Console closed leaves the other panels open");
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
    final first = "Untitled (unsaved)";
    final second = "Untitled 2 (unsaved)";
    final editor = launch();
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
    final editor = launch();
    addObject(editor, "Rectangle");
    check(!editor.visible("Console", AccessibilityRole.Tab), "Console starts closed");
    editor.rightClickNode(editor.requireRow("Rectangle"));
    editor.click("Rename (F2)", AccessibilityRole.MenuItem);
    editor.replaceText("Object name", " ");
    editor.click("Rename", AccessibilityRole.Button);
    check(editor.shows("Rename failed"), "the status bar reports the refused name");
    step("refused rename");
    editor.click("Cancel", AccessibilityRole.Button);
    check(editor.row("Rectangle") != null, "the refused rename keeps the old name");

    final failure = [for (label in editor.labels(AccessibilityRole.Button))
      if (label.startsWith("Show in Console: Rename failed")) label];
    check(failure.length == 1, "the failure stays in the status bar and can be clicked");
    editor.click(failure[0], AccessibilityRole.Button);
    check(editor.fieldValue("Console output").contains("Rename failed"), "clicking it opens the Console at it");
    check(!editor.shows("Rename failed"), "a failure that was looked at leaves the status bar");
    step("failure in console");
  }

  /** Runs `scene.create-part` via the command palette, since Add > New part now opens a `.part.hxon` tab. */
  public static function addEmptyCadPart(editor:UiDriver):Void {
    editor.pressKey(UiKey.K, UiModifier.Control);
    editor.typeText("Add empty CAD part");
    editor.pressKey(UiKey.Enter);
  }

  /** Draws in a sketch, leaves for another tab and comes back to it, and steps through the sketch's own history. */
  function sketchPreservation():Void {
    final editor = launch();
    narrate("Add a CAD part, start a new sketch, and draw a rectangle profile.");
    addEmptyCadPart(editor);
    editor.requireRow("Part");
    editor.clickNode(editor.reveal("Create sketch", AccessibilityRole.Button));
    check(editor.visible("Sketch", AccessibilityRole.Tab), "starting a sketch opens its panel");
    // The Sketch panel has an Undo of its own; with the Inspector in front, the only one in sight is the toolbar's.
    editor.click("Inspector", AccessibilityRole.Tab);
    check(editor.shows("Sketch is empty"), "a new sketch says that it is empty");
    editor.clickNode(editor.reveal("Add rectangle", AccessibilityRole.Button));
    final drawn = sketchStatus(editor);
    check(drawn != null, "the sketch says how far its rectangle is defined");
    step("rectangle drawn");

    narrate("Open a second document tab; the active sketch stays isolated to its own tab.");
    openNewTab(editor);
    check(editor.row("Part") == null, "the new tab starts empty");
    check(!editor.visible("Sketch", AccessibilityRole.Tab), "the sketch stays with its own tab");
    step("other tab");

    narrate("Switch back to the first tab to confirm your open sketch and rectangle are preserved intact.");
    editor.click("Untitled (unsaved)", AccessibilityRole.Button);
    editor.requireRow("Part");
    check(editor.visible("Sketch", AccessibilityRole.Tab), "the sketch is still open after switching tabs");
    editor.click("Inspector", AccessibilityRole.Tab);
    check(sketchStatus(editor) == drawn, "the rectangle is still in the sketch after switching tabs");
    step("back in the sketch");

    narrate("Step through sketch Undo and Redo using both toolbar buttons and Ctrl+Z shortcuts without closing the sketch.");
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

    narrate("Click Apply sketch to commit the preserved profile onto the part.");
    editor.clickNode(editor.reveal("Apply sketch", AccessibilityRole.Button));
    check(!editor.visible("Sketch", AccessibilityRole.Tab), "the sketch that was kept can still be applied");
    editor.requireRow("Part");
    step("sketch applied");
  }

  /** Deletes with the key, edits text with the same key, and leaves menus and the command palette with Escape. */
  function keyboardAndEscape():Void {
    final editor = launch();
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
    final editor = launch();
    addObject(editor, "Rectangle");
    final at = " at 600x500";
    editor.resize(600.0, 500.0);
    final design = named(editor, ["Design", "Design mode"], at);
    final simulate = named(editor, ["Simulate", "Simulate mode"], at);
    final play = named(editor, ["Play", "Simulation: Play"], at);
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
    final pauses = ["Pause", "Simulation: Pause"];
    editor.waitFor("the simulation to run" + at,
      _ -> [for (name in pauses) if (editor.visible(name, AccessibilityRole.Button)) name].length > 0);
    final stop = named(editor, ["Stop", "Simulation: Stop and return to Design"], at);
    checkUsable(editor, ["More editor actions", named(editor, pauses, at), stop], at);
    step("running" + at);
    editor.click(stop, AccessibilityRole.Button);
    editor.waitFor("the return to Design" + at,
      _ -> editor.visible(play, AccessibilityRole.Button) && editor.row("Rectangle") != null);
    checkUsable(editor, ["Add", design, play], at);
    step("back to design" + at);
  }

  /** Changes and finds settings, looks up a shortcut, and hides and isolates objects from over the 3D view. */
  function editorSettingsAndShortcuts():Void {
    final editor = launch(UiHostContext.detached(fonts, events));
    addObject(editor, "Rectangle");
    addObject(editor, "Mounting plate");
    for (i in 0...PART_WINDOWS.length) {
      final size = PART_WINDOWS[i];
      final runSweep = () -> {
        final at = resizePart(editor, size);
        lookThroughSettings(editor, at);
        changeVisibility(editor, at);
      };
      if (i == 0) runSweep() else withVideoPaused(runSweep);
    }
    withVideoPaused(() -> resizePart(editor, PART_WINDOWS[0]));
  }

  /** Editor Settings changes and resets a setting, searches settings and shortcuts, and closes on Escape. */
  function lookThroughSettings(editor:UiDriver, at:String):Void {
    fromMore(editor, "Editor Settings...");
    check(editor.visible("Editor Settings", AccessibilityRole.Dialog), "More opens Editor Settings" + at);
    // The dialog opens on the tab last used.
    editor.click("General", AccessibilityRole.Tab);
    final startPage = "Show at Startup";
    final reset = "Reset Show at Startup to default";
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

  // Shared helpers used across journey modules

  static function checkField(editor:UiDriver, label:String, expected:String, at:String):Void {
    final value = editor.fieldValue(label);
    check(value == expected, '"$label" is "$expected"' + at + ', got "$value"');
  }

  /** NEW BUILDING opens an untitled building at once, with the Room tool, its presets and the simple tools ready. */
  function startEmptyBuilding(editor:UiDriver):Void {
    narrate("Open the Start page to inspect the available building starter templates.");
    editor.click("More editor actions");
    editor.click("Show Start page", AccessibilityRole.MenuItem);
    editor.reveal("NEW BUILDING", AccessibilityRole.Text);
    for (name in ["Empty", "House", "Apartment"])
      check(editor.visible(name, AccessibilityRole.Button), 'the Start page offers the "$name" building');
    stepAtEverySize("building starters");

    narrate("Start an empty untitled building; it opens directly on the 2D floor plan with the Room tool active.");
    editor.click("Empty", AccessibilityRole.Button);
    check(editor.labels(AccessibilityRole.Dialog).length == 0, "a new building asks nothing, not even where to save");
    check(editor.visible("2D floor plan", AccessibilityRole.Image), "a new building opens on its plan");
    final status = statusBar(editor);
    check(status.contains("Building"), 'the status bar says "Building", got ' + status.join(" | "));
    for (text in status) check(!text.contains("MuJoCo"), 'a building has no physics backend, got "$text"');

    check(editor.isOn(ROOM_TOOL, AccessibilityRole.Button), "a new building starts with the Room tool");
    for (name in ["Living", "Bedroom", "Kitchen", "Bath", "Hall"]) {
      check(editor.visible(startingWith(editor, name + " preset: "), AccessibilityRole.Button),
        'the Room tool offers the "$name" preset');
    }
    checkSimpleTools(editor, true, " in a new building");

    check(editor.find("Automatic pads") == null, "Foundations start closed");
    editor.clickNode(editor.reveal("Foundations", AccessibilityRole.Button));
    check(editor.find("Automatic pads") != null, "Foundations open on a click");
    editor.clickNode(editor.reveal("Foundations", AccessibilityRole.Button));
    stepAtEverySize("empty building");
  }

  static function checkSimpleTools(editor:UiDriver, simple:Bool, at:String):Void {
    check(editor.visible(TOOL_SET, AccessibilityRole.Button),
      (simple ? "the simple tools lead to all of them" : "all tools lead back to the simple ones") + at);
    check(editor.visible("Show Modify tools", AccessibilityRole.Button) != simple,
      (simple ? "the simple tools leave Modify out" : "all tools include Modify") + at);
  }

  /** A click places a preset room, whose warning leads to the Door tool. */
  function placeWarnedRoom(editor:UiDriver):Void {
    narrate("Choose the Bedroom preset to load its default 4000 by 3500 millimeter dimensions.");
    final preset = startingWith(editor, "Bedroom preset: ");
    editor.click(preset, AccessibilityRole.Button);
    check(editor.isOn(preset, AccessibilityRole.Button), "the clicked preset is the one in use");
    checkField(editor, "Width in mm or metres", "4000", " for a bedroom");
    checkField(editor, "Depth in mm or metres", "3500", " for a bedroom");
    stepAtEverySize("bedroom preset");
    narrate("Click the floor plan to place the bedroom; the toolbar flags one building warning.");
    editor.click("2D floor plan", AccessibilityRole.Image);
    checkWarnings(editor, "1 warning");
    stepAtEverySize("first room");

    narrate("Open Building Checks to see why the room warns about having no clear entrance.");
    editor.click(startingWith(editor, CHECKS), AccessibilityRole.Button);
    check(editor.visible("BUILDING CHECKS", AccessibilityRole.Text), "the warnings button lists the warnings");
    check(editor.visible("Go to Bedroom on Ground: No clear entrance", AccessibilityRole.Button),
      "the list names the room and what is wrong with it");
    check(editor.visible("No clear entrance", AccessibilityRole.Text), "the reason can be read");
    final fix = "Add door to Bedroom on Ground";
    check(editor.visible(fix, AccessibilityRole.Button),
      "a room without an entrance offers a door");
    stepAtEverySize("building checks");

    narrate("Follow the suggested fix to switch straight into the Door placement tool.");
    editor.click(fix, AccessibilityRole.Button);
    check(!editor.visible("BUILDING CHECKS"), "Add door closes the list");
    check(editor.isOn("Place a door", AccessibilityRole.Button)
      && editor.visible("Door type in mm", AccessibilityRole.ComboBox), "Add door leads to the Door tool");
    stepAtEverySize("door tool");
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
    final button = startingWith(editor, CHECKS);
    check(button == CHECKS + count && editor.visible(button), 'the toolbar shows "$count", got "$button"');
  }

  /** The option the drop-down list named `list` shows. */
  static function comboValue(editor:UiDriver, list:String):String
    return editor.require(list, AccessibilityRole.ComboBox).accessibleValue() ?? "";

  /** The texts on the window's bottom line. */
  static function statusBar(editor:UiDriver):Array<String> {
    final result:Array<String> = [];
    editor.tree().walk(node -> {
      final semantics = node.semantics;
      if (semantics == null || !editor.onScreen(node)) return;
      final label = semantics.label;
      if (label != null && label != "" && node.viewportBounds().y >= editor.frame.height - STATUS_BAR_HEIGHT)
        result.push(label);
    });
    return result;
  }

  /** Scrolls to the button and clicks it. */
  static function press(editor:UiDriver, button:String):Void
    editor.clickNode(editor.reveal(button, AccessibilityRole.Button));

  /** The Machine panel says `axis` is at `position`, in millimetres, whether or not it is scrolled to. */
  static function checkAxis(editor:UiDriver, axis:String, position:Float, message:String):Void {
    if (editor.find('$axis · $position mm', AccessibilityRole.Text) != null) return;
    final shown:Array<String> = [];
    editor.tree().walk(node -> {
      if (node.text.startsWith(axis + " · ") && node.text.endsWith(" mm")) shown.push(node.text);
    });
    throw '$message: expected $axis at $position mm, got ' + shown.join(" | ");
  }

  /** Types `text` over the field `label` and presses Enter. */
  static function commit(editor:UiDriver, label:String, text:String):Void {
    editor.replaceText(label, text);
    editor.pressKey(UiKey.Enter);
  }

  // Checks of the audit itself

  /** Each rule reports the mistake it is for, and a correct screen reports nothing. */
  function auditRules():Void {
    final broken = auditOf(Stack([StackChild("unnamed", Button("", box(60.0, 24.0)), 10.0, 10.0),
      StackChild("away", Button("Away", box(60.0, 24.0)), 500.0, 10.0, 0, null, null, false),
      StackChild("flat", Button("Flat", box(60.0, 0.0)), 10.0, 50.0),
      StackChild("text", Text("Much too long for its box", box(40.0, 20.0), null,
      TextStyleOverride.paragraph(TextWrap.None)), 10.0, 80.0),
      StackChild("first", Button("Same", box(60.0, 24.0)), 10.0, 120.0),
      StackChild("second", Button("Same", box(60.0, 24.0)), 100.0, 120.0),
      StackChild("faint", Text("Hard to read", {final s = box(140.0, 24.0);
    s.background = Color.rgba(1.0, 1.0, 1.0, 1.0);
    s;
    }, Color.rgba(0.82, 0.82, 0.82, 1.0)), 10.0, 160.0)]));
    for (rule in [UnlabeledControl, OffscreenControl, ZeroSizeControl, DuplicateLabel, LowContrast])
      check(broken.count(rule) == 1, UiAudit.ruleName(rule) + " is reported once in: " + broken.format());
    check([for (finding in broken.findings) if (finding.rule == TextOverflow
      && finding.subject == 'text "Much too long for its box"') finding].length == 1,
      "text-overflow is reported in: " + broken.format());
    final sound = auditOf(Column([
      Keyed("title", Text("Title")),
      Keyed("save", Button("Save", box(80.0, 28.0))),
      Keyed("open", Button("Open", box(80.0, 28.0)))
    ]));
    check(sound.controls == 2 && sound.findings.length == 0, "a correct screen is clean: " + sound.format());

    final holeDesc = PropertyDescriptor("hole_diameter", "Hole diameter", PropertyType.Float,
      () -> PropertyValue.Float(0.025), (_, _) -> {}, PropertyDescriptorOptions {
        unit = "m",
        description = "Specifies the bore diameter across the mounting flange, measured in metres for CNC drilling."
      });
    final guardDesc = PropertyDescriptor("guard_height", "Guard height", PropertyType.Float,
      () -> PropertyValue.Float(1.1), (_, _) -> {}, PropertyDescriptorOptions {
        unit = "m",
        description = "Vertical clearance required above the finished floor surface for safety rail compliance."
      });
    final editorBox = box(360.0, 300.0);
    final crampedDesktop = auditOf(PropertyEditor([holeDesc], editorBox, null, true, 52.0, false, "", false),
      1400.0, 800.0);
    check(crampedDesktop.count(WrappedFormLabel) == 1,
      "wrapped-form-label fires on cramped form label at desktop width: " + crampedDesktop.format());
    final crampedNarrow = auditOf(PropertyEditor([holeDesc], editorBox, null, true, 52.0, false, "", false),
      900.0, 720.0);
    check(crampedNarrow.count(WrappedFormLabel) == 0,
      "wrapped-form-label stays silent below 1280px: " + crampedNarrow.format());
    final spaciousDesktop = auditOf(PropertyEditor([holeDesc, guardDesc], editorBox, null, true, 140.0, false, "",
      false), 1400.0, 800.0);
    check(spaciousDesktop.count(WrappedFormLabel) == 0,
      "wrapped-form-label stays silent on normal labels and multi-line descriptions: " + spaciousDesktop.format());
  }

  function auditOf(view:View, width:Float = 400.0, height:Float = 300.0):UiAuditReport {
    final ui = UiContext(null, fonts);
    final frame = LayoutFrame(width, height);
    final report = UiAudit.inspect(ui.submit(view, frame), frame, fonts);
    ui.dispose();
    return report;
  }

  static function box(width:Float, height:Float):LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.fixed(width), height = LayoutAxis.fixed(height)};
    return style;
  }

  // Helpers

  /**
   * A fresh editor in a desktop-sized window, with a workspace of its own. Its 3D panel needs a `host`. With `demo` it
   * opens the demo's scene and building.
   */
  function launch(?host:UiHostContext, demo:Bool = false):UiDriver {
    final workspace = directory + "/" + workspaces++;
    std.fs.Files.createDirectory(workspace).unwrap();
    final effectiveHost = recorder != null ? recorder.hostContext() : host;
    final editor = UiDriver(fonts, workspace, 1600.0, 1000.0, {
      host: effectiveHost,
      demo: demo,
      theme: theme(),
      recorder: recorder
    });
    open = editor;
    step("launch");
    return editor;
  }

  /** A fresh editor configured with an explicit `EditorPluginBundle` (e.g. including `SourceEditorExtensionManager`). */
  function launchWithPlugins(plugins:app.core.workbench.EditorPluginBundle, ?host:UiHostContext):UiDriver {
    final workspace = directory + "/" + workspaces++;
    std.fs.Files.createDirectory(workspace).unwrap();
    final effectiveHost = recorder != null ? recorder.hostContext() : host;
    final editor = UiDriver(fonts, workspace, 1600.0, 1000.0, {
      host: effectiveHost,
      demo: false,
      theme: theme(),
      recorder: recorder,
      plugins: plugins
    });
    open = editor;
    return editor;
  }

  /** An editor showing a copy of the part `example`, with a workspace of its own. */
  function launchPart(example:String, ?change:(String) -> String):UiDriver {
    final workspace = directory + "/" + workspaces++;
    std.fs.Files.createDirectory(workspace).unwrap();
    final editor = UiDriver.openPart(fonts, events, workspace, example, 1600.0, 1000.0, {
      change: change,
      host: recorder?.hostContext(),
      theme: theme(),
      recorder: recorder
    });
    open = editor;
    return editor;
  }

  /** An editor showing a fresh copy of `MachineFixture`, opened as a file named at launch is. */
  function launchMachine():UiDriver {
    final workspace = directory + "/" + workspaces++;
    std.fs.Files.createDirectory(workspace).unwrap();
    final path = workspace + "/mill.mtrg";
    MachineFixture.write(path);
    final editor = UiDriver(fonts, workspace, 1600.0, 1000.0, {
      document: path,
      host: recorder != null ? recorder.hostContext() : UiHostContext.detached(fonts, events),
      demo: false,
      theme: theme(),
      recorder: recorder
    });
    open = editor;
    editor.waitFor("the machine to open", _ -> editor.visible("MACHINE CONTROL", AccessibilityRole.Text));
    return editor;
  }

  /** An editor showing the document at `path`, in a workspace folder of its own. */
  function launchDocument(folder:String, path:String):UiDriver {
    final editor = UiDriver(fonts, folder, 1600.0, 1000.0, {
      document: path,
      host: recorder != null ? recorder.hostContext() : UiHostContext.detached(fonts, events),
      demo: false,
      theme: theme(),
      recorder: recorder
    });
    open = editor;
    return editor;
  }

  /** A new folder for one editor's workspace and documents, by its real path. */
  function newFolder():String {
    final folder = directory + "/" + workspaces++;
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
    final found:Array<String> = [];
    editor.tree().walk(node -> {
      final semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.Button) return;
      final label = semantics.label;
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
    final rows = editor.hierarchyRows();
    check(rows.length > 0 && rows[0] == part, 'the Hierarchy leads with "$part"' + at + ", got " + rows.join(" | "));
    final row = editor.require(part, AccessibilityRole.TreeItem).viewportBounds();
    final tools = editor.require("PART TOOLS", AccessibilityRole.Text).viewportBounds();
    check(row.y + row.height <= tools.y, '"$part" is above PART TOOLS' + at);
  }

  static function isEnabledAfterReveal(editor:UiDriver, button:String):Bool
    return UiDriver.isEnabled(editor.reveal(button, AccessibilityRole.Button));

  static function readRepository(path:String):String
    return std.fs.Files.readText(materia.project.scene.RepositoryFiles.resolve(path)).unwrap();

  /** What the opened file holds on disk. */
  static function readFile(editor:UiDriver):String {
    final path = editor.documentPath;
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
    for (name in names) {
      if (editor.visible(name, AccessibilityRole.Button)) return name;
    }
    throw "No visible button is named " + names.join(" or ") + at;
  }

  static function accessibleName(editor:UiDriver, row:String):String {
    final semantics = editor.requireRow(row).semantics;
    final label = semantics?.label;
    return label ?? "";
  }

  /**
   * The row showing `label` has an accessible name, which should be the one a user reads. A row still announced by its
   * internal ID is reported without failing the journey.
   */
  function checkRowName(editor:UiDriver, label:String):Void {
    final name = accessibleName(editor, label);
    check(name.trim() != "", 'the hierarchy row "$label" has an accessible name');
    observe(name.contains(label),
      'the hierarchy row shown as "$label" is announced as "$name", which is not its readable name');
  }

  /** Clicks the tab strip's New tab, whose name ends in the shortcut it has now. */
  static function openNewTab(editor:UiDriver):Void {
    final names = [for (label in editor.labels(AccessibilityRole.Button)) if (label.startsWith("New tab")) label];
    check(names.length == 1, "the tab strip offers one New tab");
    editor.click(names[0], AccessibilityRole.Button);
  }

  /** What the Inspector says of a sketch with something in it; null when the sketch is empty or none is open. */
  static function sketchStatus(editor:UiDriver):Null<String> {
    for (label in editor.labels(AccessibilityRole.Text)) {
      if (label.contains("degrees of freedom")) return label;
    }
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
    final findings = UiAudit.inspect(editor.tree(), editor.frame, fonts).findings;
    for (name in names) {
      check(editor.visible(name, AccessibilityRole.Button) && editor.enabled(name, AccessibilityRole.Button),
        '"$name" is usable' + at);
      final button = UiDriver.describe(editor.require(name, AccessibilityRole.Button));
      for (finding in findings) {
        if (finding.rule != ZeroSizeControl && finding.rule != OffscreenControl && finding.rule != TextOverflow)
          continue;
        // The finding is about the button itself, or about the text inside it.
        check(finding.subject != button && !finding.place.contains(button), finding.toString() + at);
      }
    }
  }

  static function examplesShown(editor:UiDriver):Int {
    editor.reveal("EXAMPLES", AccessibilityRole.Text);
    for (label in editor.labels(AccessibilityRole.Text)) {
      if (!label.endsWith(" examples") && !label.endsWith(" example")) continue;
      return Int.parse(label.split(" ")[0]).unwrap();
    }
    throw "The Start page does not say how many examples it shows";
  }

  static function check(value:Bool, message:String):Void if (!value) throw message;

  /** Notes something that gets in a user's way without stopping the journey. */
  function observe(good:Bool, problem:String):Void if (!good) observations.push(journey + ": " + problem);

  /** Whether this run is actively recording MP4 journey videos. */
  function isRecordingVideo():Bool {
    final rec = recorder;
    return rec != null && rec.options.recordVideo;
  }

  /** Runs `fn` while pausing MP4 video encoding (step PNGs and full strict UiAudit checks still run). */
  function withVideoPaused<T>(fn:() -> T):T {
    final rec = recorder;
    return rec == null ? fn() : rec.withVideoPaused(fn);
  }

  /**
   * Runs off-camera QA verification (such as undo/redo round-trips, persistence reload checks, and narrow-viewport or
   * theme audits) with MP4 video encoding, input badges, and narration paused. All assertions still execute strictly,
   * and any `step(...)` captured inside is saved with `inVideo: false`.
   */
  public function qaCheck(fn:() -> Void):Void withVideoPaused(fn);

  /** Emits a pre-action narration cue so voiceover introduces upcoming actions as the cursor moves. */
  function narrate(text:String):Void recorder?.narrate(text);

  /**
   * Audits the frame the journey has reached. `repeats` are the controls, as `UiDriver.describe` names them, that may
   * share their name with another in this frame; every other rule still holds for them.
   */
  function step(name:String, ?repeats:Array<String>, ?narration:String):Void {
    final editor = open;
    if (editor == null) return;
    if (recorder != null) recorder.finishCameraTransition(editor) else editor.settleCamera();
    audits++;
    final report = UiAudit.inspect(editor.tree(), editor.frame, fonts);
    final actionable:Array<UiFinding> = [];
    for (finding in report.findings) {
      if (repeats != null && finding.rule == DuplicateLabel && repeats.contains(finding.subject)) continue;
      actionable.push(finding);
      final key = finding.key();
      var seen = findings.get(key);
      if (seen == null) {
        seen = SeenFinding(finding);
        findings.set(key, seen);
        findingOrder.push(key);
      }
      seen.steps.push(journey + "/" + name);
    }
    recorder?.captureStep(journey, name, editor, report, actionable, narration);
  }

  /** Audits the frame in each of `PART_WINDOWS`, pausing video for secondary sizes, and leaves the window at the first. */
  function stepAtEverySize(name:String, ?narration:String):Void {
    final editor = open;
    if (editor == null) return;
    for (i in 0...PART_WINDOWS.length) {
      final size = PART_WINDOWS[i];
      if (i == 0) {
        step(name + resizePart(editor, size), null, narration);
      } else {
        withVideoPaused(() -> step(name + resizePart(editor, size), null, narration));
      }
    }
    withVideoPaused(() -> resizePart(editor, PART_WINDOWS[0]));
  }

  function report():Void {
    println('UX audit: $audits frames, ${findingOrder.length} distinct findings');
    for (key in findingOrder) {
      final seen = findings.get(key);
      if (seen == null) continue;
      final steps = seen.steps;
      println("  - " + seen.finding.toString());
      println("      seen in " + steps[0] + (steps.length == 1 ? "" : " and " + (steps.length - 1) + " more"));
    }
    println('Observations: ${observations.length}');
    for (observation in observations) println("  - " + observation);
  }
}
