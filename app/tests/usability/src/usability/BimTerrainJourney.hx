package usability;

import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * A building on surveyed ground, as someone preparing its site meets it. On a sloping garden the building is turned on
 * its plot, the ground is graded, limited to a platform, given a second one and held by a retaining wall. On a site
 * that drains badly the warnings are located, outlets and channels are changed by the names of their points, a platform is graded beside the channel, the raft is excavated and backfilled, and a channel is drawn across it.
 * Every step is audited at both window sizes.
 *
 * Importing a survey is not here: it is offered only with the system's file dialogs, which this suite has no window for.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
class BimTerrainJourney {
  static inline final EXAMPLES = "aec/arch/examples/";
  /** A studio whose downpipe runs into a channel, on ground without earthworks. */
  static inline final GARDEN = "roof-to-site.hxon";
  /** Two rooms on a raft, beside a hollow that no channel reaches. */
  static inline final DRAINAGE = "site-drainage.hxon";

  static inline final TERRAIN = "Import or edit site terrain";
  static inline final TARGET = "Site, platform or survey point";
  static inline final LINES = "Edit survey lines";
  static inline final COMPARE = "Compare surveyed ground with the displayed terrain stage";
  static inline final RUNOFF = "Show runoff";
  static inline final GRADE = "Grade site";
  static inline final LIMIT = "Limit to platform";
  static inline final EDGE = "Edge treatment";
  static inline final STAGE = "Terrain stage";
  static inline final WARNINGS = "Locate warning";
  static inline final ADD_OUTLET = "Add outlet";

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

  final bim:BimPlanDriver;

  function new(final suite:UsabilitySuite, final editor:UiDriver) {
    bim = BimPlanDriver(suite, editor);
  }

  public static function run(suite:UsabilitySuite):Void {
    final garden = open(suite, GARDEN);
    garden.openTerrain(false);
    garden.placeBuilding();
    garden.inspectPoint();
    garden.limitFirst();
    garden.gradeSite();
    garden.addPlatform();
    garden.compareStages();
    garden.retainEdges();
    suite.closeEditor();
    final drained = open(suite, DRAINAGE);
    drained.openTerrain(true);
    drained.locateWarnings();
    drained.changeOutlets();
    drained.removeChannel();
    drained.gradeDrained();
    drained.excavateRaft();
    drained.drawChannel();
    drained.leaveTerrain();
  }

  /** An editor showing a copy of the example `name`, which opens without a complaint. */
  static function open(suite:UsabilitySuite, name:String):BimTerrainJourney {
    final editor = BimPlanDriver.openExample(suite, EXAMPLES + name);
    final journey = BimTerrainJourney(suite, editor);
    journey.bim.checkAccepted("the example " + name);
    if (name == DRAINAGE) {
      UsabilitySuite.check(editor.visible(UsabilitySuite.CHECKS + "3 warnings", AccessibilityRole.Button),
        name + " surfaces its 3 drainage warnings in Building checks");
      suite.narrate("Open the site drainage example, which highlights three drainage warnings right in Building checks.");
    } else {
      UsabilitySuite.check(!editor.labels(AccessibilityRole.Button)
        .exists(label -> label.startsWith(UsabilitySuite.CHECKS)), name + " has no building checks to resolve");
      suite.narrate("Open the sloping garden example with an existing survey and no building warnings.");
    }
    UsabilitySuite.check(editor.row("Existing terrain") != null, name + " lists its terrain");
    suite.stepAtEverySize(name);
    return journey;
  }

  /** Structure, Terrain shows the site's tools over the plan and its survey and drainage in the Inspector. */
  function openTerrain(drained:Bool):Void {
    suite.narrate(drained
      ? "Switch to the Terrain tool to inspect trapped runoff and drainage controls on the second site."
      : "Open the Structure tab and activate Terrain to review earthworks, contour, and drainage settings.");
    editor.click("Show Structure tools", AccessibilityRole.Button);
    editor.click(TERRAIN, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(TERRAIN, AccessibilityRole.Button), "Terrain is the tool in use");
    UsabilitySuite.check(editor.find(COMPARE) == null, "ground without earthworks has nothing to compare");
    bim.eachSize("terrain tool", at -> {
      checkSiteTools(at);
      for (name in [RUNOFF, "Cut channels", GRADE, LIMIT, "Excavate foundations"])
        bim.checkReached(name, AccessibilityRole.Checkbox, at);
      for (name in [
        "Building datum (mm)",
        "Contour interval (mm)",
        "Trapped catchment",
        "Channel length",
        "Survey area",
        "Survey points"
      ]) {
        bim.checkReached(name, AccessibilityRole.TextField, at);
      }
    });
    UsabilitySuite.check(editor.isOn(RUNOFF, AccessibilityRole.Checkbox), "the example shows its runoff");
    for (raw in ["Outlet IDs", "Channel paths"])
      UsabilitySuite.check(editor.find(raw) == null, 'nobody has to type "$raw"');
  }

  /** Place turns the building on its plot, and Done leads back to the terrain. */
  function placeBuilding():Void {
    suite.narrate("Click Place building to inspect positioning and ground floor elevation fields on the plot.");
    editor.click("Place building", AccessibilityRole.Button);
    bim.eachSize("place building", at -> {
      suite.checkUsable(editor, ["Rotate 90°", "Reset position", "Done"], at);
      for (name in ["Site X (mm)", "Site Y (mm)", "Rotation (°)", "Ground floor elevation (mm)"])
        bim.checkReached(name, AccessibilityRole.TextField, at);
    });
    suite.narrate("Rotate the building 90 degrees on its site, then reset it back to zero.");
    editor.click("Rotate 90°", AccessibilityRole.Button);
    bim.checkAccepted("the turned building");
    UsabilitySuite.check(editor.visible("Place building · 90°", AccessibilityRole.Text), "the toolbar names the angle");
    UsabilitySuite.checkField(editor, "Rotation (°)", "90", " after a turn");
    suite.stepAtEverySize("turned building");
    editor.click("Reset position", AccessibilityRole.Button);
    bim.checkAccepted("the building back in place");
    UsabilitySuite.checkField(editor, "Rotation (°)", "0", " after a reset");
    editor.click("Done", AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(TERRAIN, AccessibilityRole.Button), "Done leads back to the terrain");
  }

  /** A survey point picked from the list shows its coordinates; the site is picked the same way. */
  function inspectPoint():Void {
    suite.narrate("Pick the Channel head survey point to inspect its easting, northing, and elevation.");
    bim.pick(TARGET, "Channel head");
    bim.eachSize("survey point", at -> {
      suite.checkUsable(editor, ["Remove point"], at);
      for (name in ["Easting (mm)", "Northing (mm)", "Elevation (mm)", "Point ID"])
        bim.checkReached(name, AccessibilityRole.TextField, at);
    });
    UsabilitySuite.checkField(editor, "Point ID", "a71", " for the channel's head");
    bim.pick(TARGET, "Site");
    UsabilitySuite.check(editor.find("Easting (mm)") == null, "the site has no coordinates of one point");
  }

  /** A platform set up before grading can stay clear of the channel, so the runoff stays on. Undo takes it all back. */
  function limitFirst():Void {
    checkOn(GRADE, false, " before the platform");
    suite.narrate("Enable Limit to platform before grading so earthworks stay clear of the runoff channel.");
    toggle(LIMIT);
    bim.checkAccepted("a platform on ungraded ground");
    bim.eachSize("platform before grading", at -> {
      for (name in ["Southwest Z (mm)", "South Y (mm)", "Depth (mm)"])
        bim.checkReached(name, AccessibilityRole.TextField, at);
    });
    suite.narrate("Shorten the platform north of the channel and turn on Grade site with runoff active.");
    UsabilitySuite.commit(editor, "South Y (mm)", "0");
    bim.checkAccepted("a platform north of the channel");
    UsabilitySuite.commit(editor, "Depth (mm)", "6000");
    bim.checkAccepted("a shorter platform");
    toggle(GRADE);
    bim.checkAccepted("grading beside the channel");
    checkOn(GRADE, true, " beside the channel");
    checkOn(RUNOFF, true, " on the graded platform");
    checkReading("Total graded footprint", "60 m²");
    suite.stepAtEverySize("graded beside the channel");

    suite.qaCheck(() -> {
      for (_ in 0...4) editor.pressKey(UiKey.Z, UiModifier.Control);
      checkOn(GRADE, false, " after Undo");
      checkOn(LIMIT, false, " after Undo");
    });
  }

  /** Level ground would stop the channel, which is said and changes nothing. Without runoff the site can be graded. */
  function gradeSite():Void {
    suite.narrate("Try grading the whole site with runoff enabled to confirm it refuses flattening the channel.");
    toggle(GRADE);
    UsabilitySuite.check(bim.building().message.contains("Channel must fall downhill")
      && editor.shows("Channel must fall downhill"), 'the refusal is shown, got "${bim.building().message}"');
    checkOn(GRADE, false, " once refused");
    suite.stepAtEverySize("grading refused");

    suite.narrate("Turn off runoff and grade the full site to calculate cut and fill volumes.");
    toggle(RUNOFF);
    bim.checkAccepted("no runoff");
    UsabilitySuite.check(editor.find("Trapped catchment") == null, "without runoff its results are gone");
    toggle(GRADE);
    bim.checkAccepted("the graded site");
    checkOn(GRADE, true, " once accepted");
    UsabilitySuite.check(editor.showsUnsaved(), "grading is an edit");
    checkReading("Cut", "21.6 m³");
    checkReading("Fill", "9.6 m³");
    bim.eachSize("graded site", at -> {
      checkSiteTools(at);
      suite.checkUsable(editor, [COMPARE], at);
      bim.checkReached("Local grade Z (mm)", AccessibilityRole.TextField, at);
      bim.checkReached(LIMIT, AccessibilityRole.Checkbox, at);
    });

    suite.narrate("Limit grading to a 70 square meter building platform and inspect its edge options.");
    toggle(LIMIT);
    bim.checkAccepted("the platform");
    checkReading("Total graded footprint", "70 m²");
    bim.eachSize("platform", at -> {
      for (name in ["Southwest Z (mm)", "West X (mm)", "Width (mm)", "Slope along X (%)"])
        bim.checkReached(name, AccessibilityRole.TextField, at);
      bim.checkReached(EDGE, AccessibilityRole.ComboBox, at);
    });
  }

  /** A second platform is drawn on the plan by its corners, selected by its name and removed again. */
  function addPlatform():Void {
    suite.narrate("Choose Add platform to sketch a second graded terrace south of the studio.");
    bim.pick(LINES, "Add platform");
    bim.eachSize("new platform", at -> {
      for (name in ["Platform name", "Southwest grade in mm"]) bim.checkReached(name, AccessibilityRole.TextField, at);
      suite.checkUsable(editor, ["Cancel"], at);
      UsabilitySuite.check(!editor.enabled("Apply", AccessibilityRole.Button), "a platform needs corners first" + at);
    });
    suite.narrate("Name the platform Lower lawn, set its grade elevation, and click all four corners.");
    editor.replaceText("Platform name", "Lower lawn");
    editor.replaceText("Southwest grade in mm", "-500");
    for (corner in LAWN) bim.clickPlan(corner.x, corner.y);
    bim.checkAccepted("the corners");
    bim.eachSize("platform corners", at -> suite.checkUsable(editor, ["Back", "Restart", "Cancel", "Apply"], at));
    suite.narrate("Apply the Lower lawn platform to inspect its footprint, then remove it to clean up.");
    editor.click("Apply", AccessibilityRole.Button);
    bim.checkAccepted("the second platform");
    UsabilitySuite.check(bim.choice(TARGET) == "Lower lawn", "the new platform is selected, got " + bim.choice(TARGET));
    UsabilitySuite.checkField(editor, "Southwest Z (mm)", "-500", " on the new platform");
    checkReading("Selected footprint", "4.8 m²");
    bim.eachSize("second platform", at -> suite.checkUsable(editor, ["Remove platform"], at));
    editor.click("Remove platform", AccessibilityRole.Button);
    bim.checkAccepted("the platform's removal");
    UsabilitySuite.check(bim.choice(TARGET) == "Site", "the site is selected again, got " + bim.choice(TARGET));
  }

  /** Cut / fill adds a legend whose volumes are the Inspector's, and takes it away again. */
  function compareStages():Void {
    final cut = "Cut " + reading("Cut");
    final fill = "Fill " + reading("Fill");
    suite.narrate("Toggle the cut and fill comparison overlay to check proposed terrain volumes against the survey.");
    editor.click(COMPARE, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(COMPARE, AccessibilityRole.Button), "Cut / fill is on");
    bim.eachSize("cut and fill", at -> {
      checkSiteTools(at);
      for (text in ["Proposed terrain", cut, fill]) bim.checkReached(text, AccessibilityRole.Text, at);
    });
    editor.click(COMPARE, AccessibilityRole.Button);
    UsabilitySuite.check(editor.find(cut, AccessibilityRole.Text) == null, "Cut / fill takes its legend away");
  }

  /** Each edge treatment brings its own dimensions, and a wall with a base is dug and then finished. */
  function retainEdges():Void {
    suite.narrate("Switch the platform edge treatment to batter to reveal its side slope setting.");
    bim.pick(EDGE, "batter");
    bim.checkAccepted("battered edges");
    bim.eachSize("battered edges", at -> bim.checkReached("Edge batter (H:1V)", AccessibilityRole.TextField, at));

    suite.narrate("Change edges to retained to generate a perimeter retaining wall with stem quantities.");
    bim.pick(EDGE, "retained");
    bim.checkAccepted("retained edges");
    UsabilitySuite.check(editor.find("Edge batter (H:1V)") == null, "a retained edge has no batter");
    checkReading("Length", "34 m");
    bim.eachSize("retaining wall", at -> {
      for (name in ["Stem thickness (mm)", "Exposed area", "Stem volume"])
        bim.checkReached(name, AccessibilityRole.TextField, at);
    });

    suite.narrate("Enable a retaining wall base footing to inspect toe, heel, and excavation dimensions.");
    toggle("Wall base");
    bim.checkAccepted("the wall's base");
    checkReading("Base width", "950 mm");
    bim.eachSize("wall base", at -> {
      for (name in ["Base thickness (mm)", "Toe, low side (mm)", "Heel, high side (mm)", "Base excavation"])
        bim.checkReached(name, AccessibilityRole.TextField, at);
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
    UsabilitySuite.check(warnings.exists(name -> name.endsWith("Trapped runoff at C · 126 m²")),
      "a warning names its survey point, got " + warnings.join(" | "));
    final cues = [
      "Locate the first drainage warning to focus the plan directly on the affected area.",
      "Jump to the second drainage warning to inspect its site condition without editing.",
      "Locate the third drainage warning to verify every trapped runoff issue on the plan."
    ];
    for (i in 1...warnings.length) {
      suite.narrate(cues[i - 1]);
      bim.pick(WARNINGS, warnings[i]);
      UsabilitySuite.check(bim.choice(WARNINGS) == warnings[i],
        '"${warnings[i]}" is located, got ' + bim.choice(WARNINGS));
      suite.stepAtEverySize("drainage warning " + i);
    }
    bim.pick(WARNINGS, warnings[0]);
    UsabilitySuite.check(!editor.showsUnsaved(), "looking at warnings changes nothing");
  }

  /** An outlet is added and removed by its survey point's name, and drains the hollow while it is there. */
  function changeOutlets():Void {
    checkChoice("Outlet 1", "SW");
    checkChoice(ADD_OUTLET, "Choose point");
    final offered = options(ADD_OUTLET);
    UsabilitySuite.check(offered.contains("C") && !offered.contains("SW") && !offered.contains("SE"),
      "only points that are no outlet and start no channel are offered, got " + offered.join(" | "));

    suite.narrate("Add survey point C as a second outlet to drain the trapped hollow down to zero.");
    bim.pick(ADD_OUTLET, "C");
    bim.checkAccepted("the hollow as an outlet");
    checkChoice("Outlet 1", "SW");
    checkChoice("Outlet 2", "C");
    checkChoice(ADD_OUTLET, "Choose point");
    checkReading("Trapped catchment", "0 m²");
    bim.eachSize("two outlets", at -> {
      for (name in ["Outlet 1", "Outlet 2", ADD_OUTLET, "Channel 1"])
        bim.checkReached(name, AccessibilityRole.ComboBox, at);
    });

    // The outlet left moves up, and must not show the choice that removed the other.
    bim.pick("Outlet 1", "Remove outlet");
    bim.checkAccepted("an outlet's removal");
    checkChoice("Outlet 1", "C");
    UsabilitySuite.check(editor.find("Outlet 2") == null, "one outlet is left");

    suite.qaCheck(() -> {
      for (_ in 0...2) editor.pressKey(UiKey.Z, UiModifier.Control);
      checkChoice("Outlet 1", "SW");
      checkReading("Trapped catchment", "126 m²");
    });
  }

  /** A channel is listed by where it starts and ends, and can be removed there. */
  function removeChannel():Void {
    suite.narrate("Remove Channel 1 from the Inspector list to confirm channel length drops to zero.");
    checkChoice("Channel 1", "SE → SW");
    bim.pick("Channel 1", "Remove channel");
    bim.checkAccepted("the channel's removal");
    UsabilitySuite.check(editor.find("Channel 1") == null, "the channel is gone");
    checkReading("Channel length", "0 m");
    suite.stepAtEverySize("no channels");

    suite.qaCheck(() -> {
      editor.pressKey(UiKey.Z, UiModifier.Control);
      checkChoice("Channel 1", "SE → SW");
      checkReading("Channel length", "14.08 m");
    });
  }

  /** The platform offered first stays clear of the channel, so the site grades at once and keeps its channel. */
  function gradeDrained():Void {
    suite.narrate("Limit grading to the default platform and grade beside the channel while keeping runoff on.");
    toggle(LIMIT);
    bim.checkAccepted("a platform on the drained site");
    toggle(GRADE);
    bim.checkAccepted("grading beside the drained site's channel");
    checkOn(GRADE, true, " on the drained site");
    checkOn(RUNOFF, true, " on the graded, drained site");
    checkReading("Total graded footprint", "70 m²");
    checkReading("Channel length", "14.08 m");
    suite.stepAtEverySize("drained site graded");

    suite.qaCheck(() -> {
      for (_ in 0...2) editor.pressKey(UiKey.Z, UiModifier.Control);
      checkOn(GRADE, false, " after Undo");
      checkOn(LIMIT, false, " after Undo");
    });
  }

  /** The raft is dug with room to work and sloped sides, and backfilled in the finished stage. */
  function excavateRaft():Void {
    suite.narrate("Turn on Excavate foundations to compute dig volume, buried concrete, and backfill quantities.");
    toggle("Excavate foundations");
    bim.checkAccepted("the excavation");
    bim.eachSize("excavation", at -> {
      checkSiteTools(at);
      suite.checkUsable(editor, [COMPARE], at);
      for (name in ["Working clearance (mm)", "Pit batter (H:1V)", "Total excavation", "Buried concrete", "Backfill"])
        bim.checkReached(name, AccessibilityRole.TextField, at);
    });
    final upright = reading("Total excavation");
    UsabilitySuite.commit(editor, "Pit batter (H:1V)", "1");
    bim.checkAccepted("sloped sides");
    UsabilitySuite.check(reading("Total excavation") != upright, "sloped sides change the excavation from " + upright);
    checkStages("excavation stages");
  }

  /** A channel follows survey points downhill, says what it would do before Apply, and one Undo removes it. */
  function drawChannel():Void {
    suite.narrate("Enable Cut channels to inspect bed width, depth, and side slope settings.");
    toggle("Cut channels");
    bim.checkAccepted("cut channels");
    bim.eachSize("cut channels", at -> {
      for (name in ["Bed width (mm)", "Channel depth (mm)", "Side slope (H:1V)", "Channel cut"])
        bim.checkReached(name, AccessibilityRole.TextField, at);
    });

    suite.narrate("Open Pick outlets briefly to view the active outlet count on the plan toolbar.");
    bim.pick(LINES, "Pick outlets");
    UsabilitySuite.check(editor.visible("Outlets · 1", AccessibilityRole.Text), "the toolbar counts the outlets");
    bim.eachSize("outlets", at -> suite.checkUsable(editor, ["Clear", "Cancel", "Apply"], at));
    editor.click("Cancel", AccessibilityRole.Button);

    suite.narrate("Switch to Draw channel, noting Apply stays disabled until at least two points are picked.");
    bim.pick(LINES, "Draw channel");
    UsabilitySuite.check(!editor.enabled("Apply", AccessibilityRole.Button), "a channel needs two points");
    suite.stepAtEverySize("new channel");
    suite.narrate("Click the north edge and hollow points to preview the new drainage channel and its warning.");
    bim.clickPlan(NORTH.x, NORTH.y);
    bim.checkAccepted("the channel's start");
    bim.clickPlan(HOLLOW.x, HOLLOW.y);
    bim.checkAccepted("the channel's end");
    UsabilitySuite.check(editor.visible("Channel 2 · 2", AccessibilityRole.Text), "the toolbar counts the points");
    checkReading("Channel length", "21.29 m");
    bim.eachSize("channel preview", at -> {
      suite.checkUsable(editor, ["Back", "Restart", "Cancel", "Apply"], at);
      for (name in ["Trapped catchment", "Channel cut", "Warnings", "Warning 1"])
        bim.checkReached(name, AccessibilityRole.TextField, at);
    });
    suite.narrate("Apply Channel 2 so both channels appear in the Inspector list.");
    editor.click("Apply", AccessibilityRole.Button);
    bim.checkAccepted("the channel");
    checkReading("Channel length", "21.29 m");
    checkChoice("Channel 1", "SE → SW");
    checkChoice("Channel 2", "N → C");
    bim.eachSize("two channels", at -> {
      for (name in ["Channel 1", "Channel 2"]) bim.checkReached(name, AccessibilityRole.ComboBox, at);
    });

    suite.narrate("Select the warning where Channel 2 crosses the raft to expose the Show section action.");
    final clash = options(WARNINGS).find(name -> name.endsWith("Channel 2 intersects raft"));
    if (clash == null) throw "The channel through the raft is not a warning: " + options(WARNINGS).join(" | ");
    bim.pick(WARNINGS, clash);
    bim.eachSize("channel through the raft", at -> suite.checkUsable(editor, ["Show section"], at));
    bim.pick(WARNINGS, options(WARNINGS)[0]);

    suite.qaCheck(() -> {
      editor.pressKey(UiKey.Z, UiModifier.Control);
      checkReading("Channel length", "14.08 m");
    });
  }

  /** Done puts the terrain's tools away. */
  function leaveTerrain():Void {
    suite.narrate("Click Done to exit terrain editing and hide the site tools cleanly.");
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
      {
        option: "finished",
        label: "Finished terrain",
        cue: "Compare the finished terrain stage with the original surveyed ground."
      },
      {
        option: "excavation",
        label: "Foundation excavation",
        cue: "Switch the comparison view to inspect the foundation excavation stage."
      }
    ]) {
      suite.narrate(stage.cue);
      bim.pick(STAGE, stage.option);
      bim.checkAccepted("the stage " + stage.option);
      bim.eachSize(name + " " + stage.option, at -> {
        checkSiteTools(at);
        bim.checkReached(stage.label, AccessibilityRole.Text, at);
      });
    }
    editor.click(COMPARE, AccessibilityRole.Button);
  }

  /** The tools every site has can be used, and leave the plan and the properties a place. */
  function checkSiteTools(at:String):Void {
    suite.checkUsable(editor, ["Place building", "Remove site", "Done"], at);
    for (name in [TARGET, LINES]) bim.checkReached(name, AccessibilityRole.ComboBox, at);
    UsabilitySuite.check(editor.visible(BimPlanDriver.PLAN, AccessibilityRole.Image), "the plan stays in sight" + at);
    UsabilitySuite.check(editor.visible("HXON properties", AccessibilityRole.ScrollArea),
      "the properties stay in sight" + at);
  }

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

  /** What a list of the Inspector shows. */
  function checkChoice(list:String, expected:String):Void {
    final shown = bim.choice(list);
    UsabilitySuite.check(shown == expected, '"$list" shows $expected, got $shown');
  }

  /** What the list named `list` offers; it is closed again. */
  function options(list:String):Array<String> {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    final result = editor.labels(AccessibilityRole.ListItem);
    editor.pressKey(UiKey.Escape);
    return result;
  }
}
