package usability;

import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * A second storey, its roof, and the structure that carries it, as someone new to BIM adds them to a building with
 * rooms: columns and the beam across them, a copied level under a roof whose form changes, the stair that the copy makes
 * possible, and the foundations. Every step is audited at both window sizes.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
class BimStructureJourney {
  static inline final BEAM_NEEDS = "Beams span two columns. Place two on this level first.";
  static inline final STAIR_NEEDS = "Stairs need a level above this one.";
  static inline final PADS = "Automatic pads";
  static inline final STRIP_DEPTH = "Strip depth (mm)";
  static inline final RAFT_THICKNESS = "Raft thickness (mm)";

  /** Points in the starter apartment, in millimetres: two in its kitchen, and a stair along its living room. */
  static final COLUMNS = [{x: 5600.0, y: 1500.0}, {x: 7400.0, y: 1500.0}];
  static final STAIR = {x: 1300.0, y: 2000.0, endX: 3800.0};

  final bim:BimPlanDriver;

  function new(final suite:UsabilitySuite, final editor:UiDriver) {
    bim = BimPlanDriver(suite, editor);
  }

  public static function run(suite:UsabilitySuite):Void {
    final journey = BimStructureJourney(suite, suite.launch(UiHostContext.detached(suite.fonts, suite.events)));
    journey.startApartment();
    journey.frameKitchen();
    journey.addUpperLevel();
    journey.roofUpperLevel();
    journey.climbFromGround();
    journey.setFoundations();
  }

  /** A building with rooms, showing every structural tool. */
  function startApartment():Void {
    suite.narrate("Open the starter Apartment building from the Start page and switch to the Structure ribbon tab.");
    editor.click("More editor actions");
    editor.click("Show Start page", AccessibilityRole.MenuItem);
    editor.reveal("NEW BUILDING", AccessibilityRole.Text);
    editor.click("Apartment", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible(BimPlanDriver.PLAN, AccessibilityRole.Image),
      "the apartment opens on its plan");
    if (!editor.visible("Show Modify tools", AccessibilityRole.Button))
      editor.click(UsabilitySuite.TOOL_SET, AccessibilityRole.Button);
    bim.showTools("Structure");
    for (name in [
      "View foundations and edit support along a wall",
      "Place a column",
      "Span a beam",
      "Click an exterior wall to place a balcony",
      "Click an exterior wall to place a terrace",
      "Add or edit a roof",
      "Place a stair",
      "Import or edit site terrain"
    ]) {
      UsabilitySuite.check(editor.visible(UsabilitySuite.startingWith(editor, name), AccessibilityRole.Button),
        'Structure offers "$name"');
    }
    suite.stepAtEverySize("structure tools");

    suite.narrate("Select the Bearing tool to inspect wall support and foundation options.");
    bim.chooseTool("Structure", "View foundations and edit support along a wall");
    UsabilitySuite.check(editor.visible("Wall support", AccessibilityRole.ComboBox), "Bearing names its choice");
    suite.stepAtEverySize("bearing tool");
  }

  /** Beam says it needs two columns until there are two, and then spans them. */
  function frameKitchen():Void {
    suite.narrate("Choose Span a beam before adding columns to see its requirement message.");
    bim.chooseTool("Structure", "Span a beam");
    UsabilitySuite.check(editor.visible(BEAM_NEEDS, AccessibilityRole.Text), "Beam says what it needs");
    suite.stepAtEverySize("beam without columns");

    suite.narrate("Switch to Place a column to review its default 300 millimeter width and top storey.");
    bim.chooseTool("Structure", "Place a column");
    UsabilitySuite.check(editor.visible("Top storey (inclusive)", AccessibilityRole.ComboBox),
      "Column asks how high it goes");
    UsabilitySuite.checkField(editor, "Column width in mm or metres", "300", " for a new column");
    suite.stepAtEverySize("column tool");
    suite.narrate("Place two columns across the kitchen; one alone is not enough for a beam.");
    bim.clickPlan(COLUMNS[0].x, COLUMNS[0].y);
    bim.checkAccepted("the first column");
    bim.chooseTool("Structure", "Span a beam");
    UsabilitySuite.check(editor.visible(BEAM_NEEDS, AccessibilityRole.Text), "one column is not enough for a beam");
    bim.chooseTool("Structure", "Place a column");
    bim.clickPlan(COLUMNS[1].x, COLUMNS[1].y);
    bim.checkAccepted("the second column");
    suite.stepAtEverySize("two columns");

    suite.narrate("Select the Beam tool and click both columns to span a 450 millimeter beam.");
    bim.chooseTool("Structure", "Span a beam");
    UsabilitySuite.check(!editor.visible(BEAM_NEEDS), "two columns are enough for a beam");
    UsabilitySuite.checkField(editor, "Beam depth in mm or metres", "450", " for a new beam");
    for (column in COLUMNS) bim.clickPlan(column.x, column.y);
    bim.checkAccepted("the beam");
    suite.stepAtEverySize("beam");

    suite.narrate("Exit the tool and select the first column to inspect its height property.");
    editor.click("Done", AccessibilityRole.Button);
    bim.clickPlan(COLUMNS[0].x, COLUMNS[0].y);
    editor.reveal("Column height", AccessibilityRole.TextField);
    suite.stepAtEverySize("column properties");
    suite.narrate("Click the midpoint of the beam to read its calculated clear span.");
    bim.clickPlan((COLUMNS[0].x + COLUMNS[1].x) / 2, COLUMNS[0].y);
    editor.reveal("Clear span", AccessibilityRole.TextField);
    suite.stepAtEverySize("beam properties");
  }

  /** The copied level comes to the front, over an underlay of the one it was copied from. */
  function addUpperLevel():Void {
    suite.narrate("Duplicate the ground storey to add Level 2 above the apartment footprint.");
    editor.click("Duplicate level", AccessibilityRole.Button);
    bim.checkAccepted("the copied level");
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level").startsWith("Level 2"),
      "the plan shows the copied level");
    suite.stepAtEverySize("second level");
    suite.narrate("Open Plan display options to confirm the ground level appears as the automatic underlay.");
    editor.click("Plan display options", AccessibilityRole.Button);
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Reference level") == "Ground",
      "the ground level is the underlay by itself");
    suite.stepAtEverySize("underlay");
    editor.click("Plan display options", AccessibilityRole.Button);
  }

  /** A roof is chosen by its form. The toolbar and the Inspector change it alike, with a pitch that suits it. */
  function roofUpperLevel():Void {
    suite.narrate("Open the Roof tool on Level 2 to choose a roof form.");
    bim.chooseTool("Structure", "Add or edit a roof");
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Roof form") == "Add roof", "the level has no roof yet");
    suite.stepAtEverySize("roof tool");
    suite.narrate("Add a gable roof with its default 30 percent pitch across the upper storey.");
    UsabilitySuite.choose(editor, "Roof form", "Gable");
    bim.checkAccepted("the gable roof");
    checkRoof("Gable", "gable", "30");
    suite.stepAtEverySize("gable roof");

    suite.narrate("Rotate the ridge to the Y axis, steepen pitch to 35 percent, and widen overhang to 500 millimeters.");
    editor.click("Turn roof ridge, now along X", AccessibilityRole.Button);
    UsabilitySuite.check(bim.choice("Ridge") == "y", "the Inspector shows the turned ridge");
    UsabilitySuite.commit(editor, "Pitch (%)", "35");
    bim.checkAccepted("a steeper pitch");
    UsabilitySuite.commit(editor, "Overhang (mm)", "500");
    bim.checkAccepted("a wider overhang");
    checkRoof("Gable", "gable", "35");
    UsabilitySuite.checkField(editor, "Overhang (mm)", "500", " after the edit");
    suite.stepAtEverySize("roof properties");

    suite.narrate("Switch the roof form to hip in the Inspector; it computes its own ridge automatically.");
    UsabilitySuite.choose(editor, "Form", "hip");
    bim.checkAccepted("the hip roof");
    checkRoof("Hip", "hip", "35");
    UsabilitySuite.check(editor.find("Ridge", AccessibilityRole.ComboBox) == null, "a hip roof finds its own ridge");
    suite.stepAtEverySize("hip roof");

    suite.narrate("Switch to a flat roof to see the pitch drop automatically to zero percent.");
    UsabilitySuite.choose(editor, "Form", "flat");
    bim.checkAccepted("the flat roof");
    checkRoof("Flat", "flat", "0");
    suite.stepAtEverySize("flat roof");
    suite.narrate("Preview a mono-pitched roof before switching back to gable.");
    UsabilitySuite.choose(editor, "Roof form", "Mono");
    bim.checkAccepted("the mono roof");
    checkRoof("Mono", "mono", "30");
    suite.stepAtEverySize("mono roof");
    UsabilitySuite.choose(editor, "Roof form", "Gable");
    checkRoof("Gable", "gable", "30");
    editor.click("Done", AccessibilityRole.Button);
  }

  /** The stair the top level cannot have is drawn from the ground level, and its shape is picked from lists. */
  function climbFromGround():Void {
    suite.narrate("Select Place a stair on Level 2 to see why stairs require another level above.");
    bim.chooseTool("Structure", "Place a stair");
    UsabilitySuite.check(editor.visible(STAIR_NEEDS, AccessibilityRole.Text), "the top level has nowhere to climb to");
    suite.stepAtEverySize("stair on the top level");
    suite.narrate("Switch down to the Ground level where the Stair tool unlocks with layout and width options.");
    showGround();
    UsabilitySuite.check(!editor.visible(STAIR_NEEDS), "the level above makes the stair possible");
    UsabilitySuite.check(editor.visible("Stair layout", AccessibilityRole.ComboBox), "Stair offers its layouts");
    UsabilitySuite.checkField(editor, "Stair width in mm or metres", "1000", " for a new stair");
    suite.stepAtEverySize("stair tool");
    suite.narrate("Drag along the living room to place a straight stair climbing toward the east.");
    bim.dragPlan(STAIR.x, STAIR.y, STAIR.endX, STAIR.y);
    bim.checkAccepted("the stair");
    suite.stepAtEverySize("stair");

    suite.narrate("Select the new stair to inspect its direction and straight layout properties.");
    editor.click("Done", AccessibilityRole.Button);
    bim.clickPlan(STAIR.x + 500.0, STAIR.y - 300.0);
    UsabilitySuite.check(bim.choice("Direction") == "east", "the Inspector shows which way the stair climbs");
    UsabilitySuite.check(bim.choice("Layout") == "straight", "the Inspector shows the stair's layout");
    suite.stepAtEverySize("stair properties");
    suite.narrate("Narrow the stair width from 1000 to 900 millimeters and verify the updated value.");
    UsabilitySuite.commit(editor, "Width (mm)", "900");
    bim.checkAccepted("a narrower stair");
    UsabilitySuite.checkField(editor, "Width (mm)", "900", " after the edit");
    suite.stepAtEverySize("narrower stair");
  }

  /** A ground floor's Inspector has the foundations below it, closed until a click, and they can be set there. */
  function setFoundations():Void {
    suite.narrate("Select the ground floor slab and expand the Foundations section in the Inspector.");
    bim.clickPlan(6500.0, 3300.0);
    UsabilitySuite.check(editor.find(PADS, AccessibilityRole.Checkbox) == null, "Foundations start closed");
    editor.clickNode(editor.reveal("Foundations", AccessibilityRole.Button));
    editor.reveal(PADS, AccessibilityRole.Checkbox);
    for (label in [STRIP_DEPTH, RAFT_THICKNESS]) {
      final field = editor.reveal(label, AccessibilityRole.TextField);
      UsabilitySuite.check(UiDriver.isEnabled(field), '"$label" can be edited');
    }
    suite.stepAtEverySize("foundations");

    suite.narrate("Deepen the strip foundation to 600 millimeters and enable automatic pads under both columns.");
    UsabilitySuite.commit(editor, STRIP_DEPTH, "600");
    bim.checkAccepted("a deeper strip");
    UsabilitySuite.checkField(editor, STRIP_DEPTH, "600", " after the edit");
    editor.clickNode(editor.reveal(PADS, AccessibilityRole.Checkbox));
    bim.checkAccepted("pads under the columns");
    UsabilitySuite.check(editor.isOn(PADS, AccessibilityRole.Checkbox), "the columns get pads");
    suite.stepAtEverySize("pads and strip depth");
    editor.clickNode(editor.reveal(PADS, AccessibilityRole.Checkbox));
    bim.checkAccepted("no pads");

    suite.narrate("Turn off automatic pads and specify a 300 millimeter raft foundation slab.");
    UsabilitySuite.commit(editor, RAFT_THICKNESS, "300");
    bim.checkAccepted("the raft");
    UsabilitySuite.checkField(editor, RAFT_THICKNESS, "300", " after the edit");
    editor.reveal("Raft projection (mm)", AccessibilityRole.TextField);
    suite.stepAtEverySize("raft");
  }

  // Helpers

  function showGround():Void {
    editor.clickNode(editor.reveal("Active level", AccessibilityRole.ComboBox));
    final levels = [for (label in editor.labels()) if (label.startsWith("Ground · ")) label];
    UsabilitySuite.check(levels.length == 1, "the level list offers Ground once, got " + levels.join(" | "));
    editor.click(levels[0]);
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level") == levels[0], "the plan shows Ground");
  }

  /** The toolbar and the Inspector agree on the roof. */
  function checkRoof(shown:String, form:String, pitch:String):Void {
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Roof form") == shown, 'the toolbar shows "$shown"');
    UsabilitySuite.check(bim.choice("Form") == form, 'the Inspector shows "$form"');
    UsabilitySuite.checkField(editor, "Pitch (%)", pitch, " on a " + form + " roof");
  }
}
