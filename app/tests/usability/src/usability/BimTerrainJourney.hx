package usability;

import app.ArchitectureSession;
import app.FloorPlanEdit.PlanFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * A building on surveyed ground, as someone preparing its site meets it. On a sloping garden the building is turned on
 * its plot, the ground is graded, limited to a platform, given a second one and held by a retaining wall. On a site
 * that drains badly the warnings are located, the raft is excavated and backfilled, and a channel is drawn across it.
 * Every step is audited at both window sizes.
 *
 * Importing a survey is not here: it is offered only with the system's file dialogs, which this suite has no window for.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.Main.ReferenceEditorApp)
class BimTerrainJourney {
  static inline var EXAMPLES = "aec/archkit/examples/";
  /** A studio whose downpipe runs into a channel, on ground without earthworks. */
  static inline var GARDEN = "roof-to-site.hxon";
  /** Two rooms on a raft, beside a hollow that no channel reaches. */
  static inline var DRAINAGE = "site-drainage.hxon";

  static inline var PLAN = "2D floor plan";
  static inline var TERRAIN = "Import or edit site terrain";
  static inline var TARGET = "Site, platform or survey point";
  static inline var LINES = "Edit survey lines";
  static inline var COMPARE = "Compare surveyed ground with the displayed terrain stage";
  static inline var RUNOFF = "Show runoff";
  static inline var GRADE = "Grade site";
  static inline var LIMIT = "Limit to platform";
  static inline var EDGE = "Edge treatment";
  static inline var STAGE = "Terrain stage";
  static inline var WARNINGS = "Locate warning";

  /** The corners of a second platform south of the studio, in millimetres. */
  static final LAWN = [
    {x: 2000.0, y: -2600.0},
    {x: 6000.0, y: -2600.0},
    {x: 6000.0, y: -1400.0},
    {x: 2000.0, y: -1400.0}
  ];
  /** The survey points a channel can join on the drained site: its north edge, and the hollow. */
  static final NORTH = {x: 4000.0, y: 8500.0};
  static final HOLLOW = {x: 4000.0, y: 2500.0};

  final suite:UsabilitySuite;
  final editor:UiDriver;

  function new(suite:UsabilitySuite, editor:UiDriver) {
    this.suite = suite;
    this.editor = editor;
  }

  public static function run(suite:UsabilitySuite):Void {
    final garden = open(suite, GARDEN);
    garden.openTerrain();
    garden.placeBuilding();
    garden.inspectPoint();
    garden.limitFirst();
    garden.gradeSite();
    garden.addPlatform();
    garden.compareStages();
    garden.retainEdges();
    suite.closeEditor();
    final drained = open(suite, DRAINAGE);
    drained.openTerrain();
    drained.locateWarnings();
    drained.excavateRaft();
    drained.drawChannel();
    drained.leaveTerrain();
  }

  /** An editor showing a copy of the example `name`, which opens without a complaint. */
  static function open(suite:UsabilitySuite, name:String):BimTerrainJourney {
    final folder = suite.newFolder(), path = folder + "/" + name;
    std.fs.Files.writeText(path, UsabilitySuite.readRepository(EXAMPLES + name)).unwrap();
    final editor = suite.launchDocument(folder, path);
    editor.waitFor("the building to open", _ -> editor.visible(PLAN, AccessibilityRole.Image));
    final journey = new BimTerrainJourney(suite, editor);
    journey.checkAccepted("the example " + name);
    if (name == DRAINAGE) {
      UsabilitySuite.check(editor.visible(UsabilitySuite.CHECKS + "3 warnings", AccessibilityRole.Button),
        name + " surfaces its 3 drainage warnings in Building checks");
    } else {
      UsabilitySuite.check(!editor.labels(AccessibilityRole.Button)
        .exists(label -> label.startsWith(UsabilitySuite.CHECKS)), name + " has no building checks to resolve");
    }
    UsabilitySuite.check(editor.row("Existing terrain") != null, name + " lists its terrain");
    suite.stepAtEverySize(name);
    return journey;
  }

  /** Structure, Terrain shows the site's tools over the plan and its survey and drainage in the Inspector. */
  function openTerrain():Void {
    editor.click("Show Structure tools", AccessibilityRole.Button);
    editor.click(TERRAIN, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(TERRAIN, AccessibilityRole.Button), "Terrain is the tool in use");
    UsabilitySuite.check(editor.find(COMPARE) == null, "ground without earthworks has nothing to compare");
    eachSize("terrain tool", at -> {
      checkSiteTools(at);
      for (name in [RUNOFF, "Cut channels", GRADE, LIMIT, "Excavate foundations"])
        checkReached(name, AccessibilityRole.Checkbox, at);
      for (name in [
        "Building datum (mm)",
        "Contour interval (mm)",
        "Trapped catchment",
        "Channel length",
        "Survey area",
        "Survey points"
      ]) checkReached(name, AccessibilityRole.TextField, at);
    });
    UsabilitySuite.check(editor.isOn(RUNOFF, AccessibilityRole.Checkbox), "the example shows its runoff");
  }

  /** Place turns the building on its plot, and Done leads back to the terrain. */
  function placeBuilding():Void {
    editor.click("Place building", AccessibilityRole.Button);
    eachSize("place building", at -> {
      suite.checkUsable(editor, ["Rotate 90°", "Reset position", "Done"], at);
      for (name in ["Site X (mm)", "Site Y (mm)", "Rotation (°)", "Ground floor elevation (mm)"])
        checkReached(name, AccessibilityRole.TextField, at);
    });
    editor.click("Rotate 90°", AccessibilityRole.Button);
    checkAccepted("the turned building");
    UsabilitySuite.check(editor.visible("Place building · 90°", AccessibilityRole.Text), "the toolbar names the angle");
    UsabilitySuite.checkField(editor, "Rotation (°)", "90", " after a turn");
    suite.stepAtEverySize("turned building");
    editor.click("Reset position", AccessibilityRole.Button);
    checkAccepted("the building back in place");
    UsabilitySuite.checkField(editor, "Rotation (°)", "0", " after a reset");
    editor.click("Done", AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(TERRAIN, AccessibilityRole.Button), "Done leads back to the terrain");
  }

  /** A survey point picked from the list shows its coordinates; the site is picked the same way. */
  function inspectPoint():Void {
    pick(TARGET, "Channel head");
    eachSize("survey point", at -> {
      suite.checkUsable(editor, ["Remove point"], at);
      for (name in ["Easting (mm)", "Northing (mm)", "Elevation (mm)", "Point ID"])
        checkReached(name, AccessibilityRole.TextField, at);
    });
    UsabilitySuite.checkField(editor, "Point ID", "a71", " for the channel's head");
    pick(TARGET, "Site");
    UsabilitySuite.check(editor.find("Easting (mm)") == null, "the site has no coordinates of one point");
  }

  /** A platform set up before grading can stay clear of the channel, so the runoff stays on. Undo takes it all back. */
  function limitFirst():Void {
    checkOn(GRADE, false, " before the platform");
    toggle(LIMIT);
    checkAccepted("a platform on ungraded ground");
    eachSize("platform before grading", at -> {
      for (name in ["Southwest Z (mm)", "South Y (mm)", "Depth (mm)"])
        checkReached(name, AccessibilityRole.TextField, at);
    });
    UsabilitySuite.commit(editor, "South Y (mm)", "0");
    checkAccepted("a platform north of the channel");
    UsabilitySuite.commit(editor, "Depth (mm)", "6000");
    checkAccepted("a shorter platform");
    toggle(GRADE);
    checkAccepted("grading beside the channel");
    checkOn(GRADE, true, " beside the channel");
    checkOn(RUNOFF, true, " on the graded platform");
    checkReading("Total graded footprint", "60 m²");
    suite.stepAtEverySize("graded beside the channel");

    for (_ in 0...4) editor.pressKey(UiKey.Z, UiModifier.Control);
    checkOn(GRADE, false, " after Undo");
    checkOn(LIMIT, false, " after Undo");
  }

  /** Level ground would stop the channel, which is said and changes nothing. Without runoff the site can be graded. */
  function gradeSite():Void {
    toggle(GRADE);
    UsabilitySuite.check(building().message.indexOf("Channel must fall downhill") >= 0
      && editor.shows("Channel must fall downhill"), 'the refusal is shown, got "${building().message}"');
    checkOn(GRADE, false, " once refused");
    suite.stepAtEverySize("grading refused");

    toggle(RUNOFF);
    checkAccepted("no runoff");
    UsabilitySuite.check(editor.find("Trapped catchment") == null, "without runoff its results are gone");
    toggle(GRADE);
    checkAccepted("the graded site");
    checkOn(GRADE, true, " once accepted");
    UsabilitySuite.check(editor.showsUnsaved(), "grading is an edit");
    checkReading("Cut", "21.6 m³");
    checkReading("Fill", "9.6 m³");
    eachSize("graded site", at -> {
      checkSiteTools(at);
      suite.checkUsable(editor, [COMPARE], at);
      checkReached("Local grade Z (mm)", AccessibilityRole.TextField, at);
      checkReached(LIMIT, AccessibilityRole.Checkbox, at);
    });

    toggle(LIMIT);
    checkAccepted("the platform");
    checkReading("Total graded footprint", "70 m²");
    eachSize("platform", at -> {
      for (name in ["Southwest Z (mm)", "West X (mm)", "Width (mm)", "Slope along X (%)"])
        checkReached(name, AccessibilityRole.TextField, at);
      checkReached(EDGE, AccessibilityRole.ComboBox, at);
    });
  }

  /** A second platform is drawn on the plan by its corners, selected by its name and removed again. */
  function addPlatform():Void {
    pick(LINES, "Add platform");
    eachSize("new platform", at -> {
      for (name in ["Platform name", "Southwest grade in mm"]) checkReached(name, AccessibilityRole.TextField, at);
      suite.checkUsable(editor, ["Cancel"], at);
      UsabilitySuite.check(!editor.enabled("Apply", AccessibilityRole.Button), "a platform needs corners first" + at);
    });
    editor.replaceText("Platform name", "Lower lawn");
    editor.replaceText("Southwest grade in mm", "-500");
    for (corner in LAWN) clickPlan(corner.x, corner.y);
    checkAccepted("the corners");
    eachSize("platform corners", at -> suite.checkUsable(editor, ["Back", "Restart", "Cancel", "Apply"], at));
    editor.click("Apply", AccessibilityRole.Button);
    checkAccepted("the second platform");
    UsabilitySuite.check(value(TARGET) == "Lower lawn", "the new platform is selected, got " + value(TARGET));
    UsabilitySuite.checkField(editor, "Southwest Z (mm)", "-500", " on the new platform");
    checkReading("Selected footprint", "4.8 m²");
    eachSize("second platform", at -> suite.checkUsable(editor, ["Remove platform"], at));
    editor.click("Remove platform", AccessibilityRole.Button);
    checkAccepted("the platform's removal");
    UsabilitySuite.check(value(TARGET) == "Site", "the site is selected again, got " + value(TARGET));
  }

  /** Cut / fill adds a legend whose volumes are the Inspector's, and takes it away again. */
  function compareStages():Void {
    final cut = "Cut " + reading("Cut"), fill = "Fill " + reading("Fill");
    editor.click(COMPARE, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(COMPARE, AccessibilityRole.Button), "Cut / fill is on");
    eachSize("cut and fill", at -> {
      checkSiteTools(at);
      for (text in ["Proposed terrain", cut, fill]) checkReached(text, AccessibilityRole.Text, at);
    });
    editor.click(COMPARE, AccessibilityRole.Button);
    UsabilitySuite.check(editor.find(cut, AccessibilityRole.Text) == null, "Cut / fill takes its legend away");
  }

  /** Each edge treatment brings its own dimensions, and a wall with a base is dug and then finished. */
  function retainEdges():Void {
    pick(EDGE, "batter");
    checkAccepted("battered edges");
    eachSize("battered edges", at -> checkReached("Edge batter (H:1V)", AccessibilityRole.TextField, at));

    pick(EDGE, "retained");
    checkAccepted("retained edges");
    UsabilitySuite.check(editor.find("Edge batter (H:1V)") == null, "a retained edge has no batter");
    checkReading("Length", "34 m");
    eachSize("retaining wall", at -> {
      for (name in ["Stem thickness (mm)", "Exposed area", "Stem volume"])
        checkReached(name, AccessibilityRole.TextField, at);
    });

    toggle("Wall base");
    checkAccepted("the wall's base");
    checkReading("Base width", "950 mm");
    eachSize("wall base", at -> {
      for (name in ["Base thickness (mm)", "Toe, low side (mm)", "Heel, high side (mm)", "Base excavation"])
        checkReached(name, AccessibilityRole.TextField, at);
    });
    checkStages("wall stages");
  }

  /** The Inspector lists what drains badly; choosing a warning finds it on the plan and changes nothing. */
  function locateWarnings():Void {
    checkReading("Trapped catchment", "126 m²");
    checkReading("Channel length", "14.08 m");
    final warnings = options(WARNINGS);
    UsabilitySuite.check(warnings.length == 4 && warnings[0] == "All warnings (3)",
      "the site has three drainage warnings, got " + warnings.join(" | "));
    for (i in 1...warnings.length) {
      pick(WARNINGS, warnings[i]);
      UsabilitySuite.check(value(WARNINGS) == warnings[i], '"${warnings[i]}" is located, got ' + value(WARNINGS));
      suite.stepAtEverySize("drainage warning " + i);
    }
    pick(WARNINGS, warnings[0]);
    UsabilitySuite.check(!editor.showsUnsaved(), "looking at warnings changes nothing");
  }

  /** The raft is dug with room to work and sloped sides, and backfilled in the finished stage. */
  function excavateRaft():Void {
    toggle("Excavate foundations");
    checkAccepted("the excavation");
    eachSize("excavation", at -> {
      checkSiteTools(at);
      suite.checkUsable(editor, [COMPARE], at);
      for (name in ["Working clearance (mm)", "Pit batter (H:1V)", "Total excavation", "Buried concrete", "Backfill"])
        checkReached(name, AccessibilityRole.TextField, at);
    });
    final upright = reading("Total excavation");
    UsabilitySuite.commit(editor, "Pit batter (H:1V)", "1");
    checkAccepted("sloped sides");
    UsabilitySuite.check(reading("Total excavation") != upright, "sloped sides change the excavation from " + upright);
    checkStages("excavation stages");
  }

  /** A channel follows survey points downhill, says what it would do before Apply, and one Undo removes it. */
  function drawChannel():Void {
    toggle("Cut channels");
    checkAccepted("cut channels");
    eachSize("cut channels", at -> {
      for (name in ["Bed width (mm)", "Channel depth (mm)", "Side slope (H:1V)", "Channel cut"])
        checkReached(name, AccessibilityRole.TextField, at);
    });

    pick(LINES, "Pick outlets");
    UsabilitySuite.check(editor.visible("Outlets · 1", AccessibilityRole.Text), "the toolbar counts the outlets");
    eachSize("outlets", at -> suite.checkUsable(editor, ["Clear", "Cancel", "Apply"], at));
    editor.click("Cancel", AccessibilityRole.Button);

    pick(LINES, "Draw channel");
    UsabilitySuite.check(!editor.enabled("Apply", AccessibilityRole.Button), "a channel needs two points");
    suite.stepAtEverySize("new channel");
    clickPlan(NORTH.x, NORTH.y);
    checkAccepted("the channel's start");
    clickPlan(HOLLOW.x, HOLLOW.y);
    checkAccepted("the channel's end");
    UsabilitySuite.check(editor.visible("Channel 2 · 2", AccessibilityRole.Text), "the toolbar counts the points");
    checkReading("Channel length", "21.29 m");
    eachSize("channel preview", at -> {
      suite.checkUsable(editor, ["Back", "Restart", "Cancel", "Apply"], at);
      for (name in ["Trapped catchment", "Channel cut", "Warnings", "Warning 1"])
        checkReached(name, AccessibilityRole.TextField, at);
    });
    editor.click("Apply", AccessibilityRole.Button);
    checkAccepted("the channel");
    checkReading("Channel length", "21.29 m");

    final clash = options(WARNINGS).find(name -> name.endsWith("Channel 2 intersects raft"));
    if (clash == null) throw "The channel through the raft is not a warning: " + options(WARNINGS).join(" | ");
    pick(WARNINGS, clash);
    eachSize("channel through the raft", at -> suite.checkUsable(editor, ["Show section"], at));
    pick(WARNINGS, options(WARNINGS)[0]);

    editor.pressKey(UiKey.Z, UiModifier.Control);
    checkReading("Channel length", "14.08 m");
  }

  /** Done puts the terrain's tools away. */
  function leaveTerrain():Void {
    editor.click("Done", AccessibilityRole.Button);
    UsabilitySuite.check(!editor.isOn(TERRAIN, AccessibilityRole.Button) && editor.find(TARGET) == null,
      "the terrain's tools are gone");
    suite.stepAtEverySize("terrain done");
  }

  // Helpers

  /** Terrain with foundations or wall bases has two stages, and the comparison names the one shown. */
  function checkStages(name:String):Void {
    editor.click(COMPARE, AccessibilityRole.Button);
    for (stage in [
      {option: "finished", label: "Finished terrain"},
      {option: "excavation", label: "Foundation excavation"}
    ]) {
      pick(STAGE, stage.option);
      checkAccepted("the stage " + stage.option);
      eachSize(name + " " + stage.option, at -> {
        checkSiteTools(at);
        checkReached(stage.label, AccessibilityRole.Text, at);
      });
    }
    editor.click(COMPARE, AccessibilityRole.Button);
  }

  /** The tools every site has can be used, and leave the plan and the properties a place. */
  function checkSiteTools(at:String):Void {
    suite.checkUsable(editor, ["Place building", "Remove site", "Done"], at);
    for (name in [TARGET, LINES]) checkReached(name, AccessibilityRole.ComboBox, at);
    UsabilitySuite.check(editor.visible(PLAN, AccessibilityRole.Image), "the plan stays in sight" + at);
    UsabilitySuite.check(editor.visible("HXON properties", AccessibilityRole.ScrollArea),
      "the properties stay in sight" + at);
  }

  /** Checks and audits the screen at each window size, and leaves the window at the first. */
  function eachSize(name:String, check:String->Void):Void {
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      check(at);
      suite.step(name + at);
    }
    _ = UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]);
  }

  /** The control is on screen, or its panel scrolls to it. */
  function checkReached(name:String, role:AccessibilityRole, at:String):Void
    UsabilitySuite.check(editor.onScreen(editor.reveal(name, role)), '"$name" can be reached' + at);

  /** Clicks a checkbox of the Inspector, once scrolled to. */
  function toggle(name:String):Void
    editor.clickNode(editor.reveal(name, AccessibilityRole.Checkbox));

  function checkOn(name:String, on:Bool, at:String):Void
    UsabilitySuite.check(editor.isOn(name, AccessibilityRole.Checkbox) == on, '"$name" is ${on ? "on" : "off"}' + at);

  /** A result the Inspector shows, such as a volume with its unit. */
  function reading(name:String):String {
    _ = editor.reveal(name, AccessibilityRole.TextField);
    return editor.fieldValue(name);
  }

  function checkReading(name:String, expected:String):Void {
    final shown = reading(name);
    UsabilitySuite.check(shown == expected, '"$name" is $expected, got $shown');
  }

  function value(list:String):String {
    _ = editor.reveal(list, AccessibilityRole.ComboBox);
    return UsabilitySuite.comboValue(editor, list);
  }

  /** What the list named `list` offers; it is closed again. */
  function options(list:String):Array<String> {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    final result = editor.labels(AccessibilityRole.ListItem);
    editor.pressKey(UiKey.Escape);
    return result;
  }

  /** Chooses from a list by its option alone: the same words may be on screen elsewhere. */
  function pick(list:String, option:String):Void {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    editor.clickNode(editor.reveal(option, AccessibilityRole.ListItem));
  }

  function building():ArchitectureSession {
    final open = editor.app.session.architecture;
    if (open == null) throw "No building is open";
    return open;
  }

  /** The building took the last edit; otherwise it says why not. */
  function checkAccepted(what:String):Void {
    final message = building().message;
    UsabilitySuite.check(message == "", 'the building accepts $what, got "$message"');
  }

  /** Clicks the plan where the Terrain tool shows the point `x`, `y`, in the building's millimetres. */
  function clickPlan(x:Float, y:Float):Void {
    final session = building(), plan = editor.require(PLAN, AccessibilityRole.Image), bounds = plan.viewportBounds();
    // The plan leaves its bottom 30 pixels to the scale bar.
    final frame = new PlanFrame(session.plan.levels[session.floorIndex], bounds.width, bounds.height - 30.0,
      session.camera, session.basis, session.referenceFloor(), session.plan.building.columns,
      session.plan.building.terrain);
    final at = {x: bounds.x + frame.x(x), y: bounds.y + frame.y(y)};
    final shown = UiDriver.shownBounds(plan, editor.frame);
    if (at.x < shown.x || at.y < shown.y || at.x >= shown.x + shown.width || at.y >= shown.y + shown.height)
      throw 'The plan point $x, $y is outside the plan';
    var over:Null<RenderNode> = null;
    for (hit in editor.ui.events.hitTestPath(at.x, at.y)) if (hit.semantics != null) over = hit;
    if (over != plan)
      throw 'The plan point $x, $y is under ' + (over == null ? "nothing" : UiDriver.describe(over));
    editor.clock += UiDriver.CLICK_SPACING;
    editor.press(at, 0, 0.0);
    editor.settle();
  }
}
