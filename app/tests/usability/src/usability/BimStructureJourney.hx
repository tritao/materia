package usability;

import app.ArchitectureSession;
import app.FloorPlanEdit.PlanFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * A second storey, its roof, and the structure that carries it, as someone new to BIM adds them to a building with
 * rooms: columns and the beam across them, a copied level under a roof whose form changes, the stair that the copy makes
 * possible, and the foundations. Every step is audited at both window sizes.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.Main.ReferenceEditorApp)
class BimStructureJourney {
  static inline var PLAN = "2D floor plan";
  static inline var BEAM_NEEDS = "Beams span two columns. Place two on this level first.";
  static inline var STAIR_NEEDS = "Stairs need a level above this one.";
  static inline var PADS = "Automatic pads";
  static inline var STRIP_DEPTH = "Strip depth (mm)";
  static inline var RAFT_THICKNESS = "Raft thickness (mm)";

  /** Points in the starter apartment, in millimetres: two in its kitchen, and a stair along its living room. */
  static final COLUMNS = [{x: 5600.0, y: 1500.0}, {x: 7400.0, y: 1500.0}];
  static final STAIR = {x: 1300.0, y: 2000.0, endX: 3800.0};

  final suite:UsabilitySuite;
  final editor:UiDriver;

  function new(suite:UsabilitySuite, editor:UiDriver) {
    this.suite = suite;
    this.editor = editor;
  }

  public static function run(suite:UsabilitySuite):Void {
    var journey = new BimStructureJourney(suite, suite.launch(UiHostContext.detached(suite.fonts, suite.events)));
    journey.startApartment();
    journey.frameKitchen();
    journey.addUpperLevel();
    journey.roofUpperLevel();
    journey.climbFromGround();
    journey.setFoundations();
  }

  /** A building with rooms, showing every structural tool. */
  function startApartment():Void {
    editor.click("More editor actions");
    editor.click("Show Start page", AccessibilityRole.MenuItem);
    editor.reveal("NEW BUILDING", AccessibilityRole.Text);
    editor.click("Apartment", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible(PLAN, AccessibilityRole.Image), "the apartment opens on its plan");
    if (!editor.visible("Show Modify tools", AccessibilityRole.Button))
      editor.click(UsabilitySuite.TOOL_SET, AccessibilityRole.Button);
    showTools("Structure");
    for (name in [
      "View foundations and edit support along a wall",
      "Place a column",
      "Span a beam",
      "Click an exterior wall to place a balcony",
      "Click an exterior wall to place a terrace",
      "Add or edit a roof",
      "Place a stair",
      "Import or edit site terrain"
    ])
      UsabilitySuite.check(editor.visible(UsabilitySuite.startingWith(editor, name), AccessibilityRole.Button),
        'Structure offers "$name"');
    suite.stepAtEverySize("structure tools");

    chooseTool("View foundations and edit support along a wall");
    UsabilitySuite.check(editor.visible("Wall support", AccessibilityRole.ComboBox), "Bearing names its choice");
    suite.stepAtEverySize("bearing tool");
  }

  /** Beam says it needs two columns until there are two, and then spans them. */
  function frameKitchen():Void {
    chooseTool("Span a beam");
    UsabilitySuite.check(editor.visible(BEAM_NEEDS, AccessibilityRole.Text), "Beam says what it needs");
    suite.stepAtEverySize("beam without columns");

    chooseTool("Place a column");
    UsabilitySuite.check(editor.visible("Top storey (inclusive)", AccessibilityRole.ComboBox),
      "Column asks how high it goes");
    UsabilitySuite.checkField(editor, "Column width in mm or metres", "300", " for a new column");
    suite.stepAtEverySize("column tool");
    clickPlan(COLUMNS[0].x, COLUMNS[0].y);
    checkAccepted("the first column");
    chooseTool("Span a beam");
    UsabilitySuite.check(editor.visible(BEAM_NEEDS, AccessibilityRole.Text), "one column is not enough for a beam");
    chooseTool("Place a column");
    clickPlan(COLUMNS[1].x, COLUMNS[1].y);
    checkAccepted("the second column");
    suite.stepAtEverySize("two columns");

    chooseTool("Span a beam");
    UsabilitySuite.check(!editor.visible(BEAM_NEEDS), "two columns are enough for a beam");
    UsabilitySuite.checkField(editor, "Beam depth in mm or metres", "450", " for a new beam");
    for (column in COLUMNS) clickPlan(column.x, column.y);
    checkAccepted("the beam");
    suite.stepAtEverySize("beam");

    editor.click("Done", AccessibilityRole.Button);
    clickPlan(COLUMNS[0].x, COLUMNS[0].y);
    editor.reveal("Column height", AccessibilityRole.TextField);
    suite.stepAtEverySize("column properties");
    clickPlan((COLUMNS[0].x + COLUMNS[1].x) / 2, COLUMNS[0].y);
    editor.reveal("Clear span", AccessibilityRole.TextField);
    suite.stepAtEverySize("beam properties");
  }

  /** The copied level comes to the front, over an underlay of the one it was copied from. */
  function addUpperLevel():Void {
    editor.click("Duplicate level", AccessibilityRole.Button);
    checkAccepted("the copied level");
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level").startsWith("Level 2"),
      "the plan shows the copied level");
    suite.stepAtEverySize("second level");
    editor.click("Plan display options", AccessibilityRole.Button);
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Reference level") == "Ground",
      "the ground level is the underlay by itself");
    suite.stepAtEverySize("underlay");
    editor.click("Plan display options", AccessibilityRole.Button);
  }

  /** A roof is chosen by its form. The toolbar and the Inspector change it alike, with a pitch that suits it. */
  function roofUpperLevel():Void {
    chooseTool("Add or edit a roof");
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Roof form") == "Add roof", "the level has no roof yet");
    suite.stepAtEverySize("roof tool");
    UsabilitySuite.choose(editor, "Roof form", "Gable");
    checkAccepted("the gable roof");
    checkRoof("Gable", "gable", "30");
    suite.stepAtEverySize("gable roof");

    editor.click("Turn roof ridge, now along X", AccessibilityRole.Button);
    UsabilitySuite.check(inspectorChoice("Ridge") == "y", "the Inspector shows the turned ridge");
    UsabilitySuite.commit(editor, "Pitch (%)", "35");
    checkAccepted("a steeper pitch");
    UsabilitySuite.commit(editor, "Overhang (mm)", "500");
    checkAccepted("a wider overhang");
    checkRoof("Gable", "gable", "35");
    UsabilitySuite.checkField(editor, "Overhang (mm)", "500", " after the edit");
    suite.stepAtEverySize("roof properties");

    UsabilitySuite.choose(editor, "Form", "hip");
    checkAccepted("the hip roof");
    checkRoof("Hip", "hip", "35");
    UsabilitySuite.check(editor.find("Ridge", AccessibilityRole.ComboBox) == null, "a hip roof finds its own ridge");
    suite.stepAtEverySize("hip roof");

    UsabilitySuite.choose(editor, "Form", "flat");
    checkAccepted("the flat roof");
    checkRoof("Flat", "flat", "0");
    suite.stepAtEverySize("flat roof");
    UsabilitySuite.choose(editor, "Roof form", "Mono");
    checkAccepted("the mono roof");
    checkRoof("Mono", "mono", "30");
    suite.stepAtEverySize("mono roof");
    UsabilitySuite.choose(editor, "Roof form", "Gable");
    checkRoof("Gable", "gable", "30");
    editor.click("Done", AccessibilityRole.Button);
  }

  /** The stair the top level cannot have is drawn from the ground level, and its shape is picked from lists. */
  function climbFromGround():Void {
    chooseTool("Place a stair");
    UsabilitySuite.check(editor.visible(STAIR_NEEDS, AccessibilityRole.Text), "the top level has nowhere to climb to");
    suite.stepAtEverySize("stair on the top level");
    showGround();
    UsabilitySuite.check(!editor.visible(STAIR_NEEDS), "the level above makes the stair possible");
    UsabilitySuite.check(editor.visible("Stair layout", AccessibilityRole.ComboBox), "Stair offers its layouts");
    UsabilitySuite.checkField(editor, "Stair width in mm or metres", "1000", " for a new stair");
    suite.stepAtEverySize("stair tool");
    dragPlan(STAIR.x, STAIR.y, STAIR.endX, STAIR.y);
    checkAccepted("the stair");
    suite.stepAtEverySize("stair");

    editor.click("Done", AccessibilityRole.Button);
    clickPlan(STAIR.x + 500.0, STAIR.y - 300.0);
    UsabilitySuite.check(inspectorChoice("Direction") == "east", "the Inspector shows which way the stair climbs");
    UsabilitySuite.check(inspectorChoice("Layout") == "straight", "the Inspector shows the stair's layout");
    suite.stepAtEverySize("stair properties");
    UsabilitySuite.commit(editor, "Width (mm)", "900");
    checkAccepted("a narrower stair");
    UsabilitySuite.checkField(editor, "Width (mm)", "900", " after the edit");
    suite.stepAtEverySize("narrower stair");
  }

  /** A ground floor's Inspector has the foundations below it, closed until a click, and they can be set there. */
  function setFoundations():Void {
    clickPlan(6500.0, 3300.0);
    UsabilitySuite.check(editor.find(PADS, AccessibilityRole.Checkbox) == null, "Foundations start closed");
    editor.clickNode(editor.reveal("Foundations", AccessibilityRole.Button));
    editor.reveal(PADS, AccessibilityRole.Checkbox);
    for (label in [STRIP_DEPTH, RAFT_THICKNESS]) {
      var field = editor.reveal(label, AccessibilityRole.TextField);
      UsabilitySuite.check(UiDriver.isEnabled(field), '"$label" can be edited');
    }
    suite.stepAtEverySize("foundations");

    UsabilitySuite.commit(editor, STRIP_DEPTH, "600");
    checkAccepted("a deeper strip");
    UsabilitySuite.checkField(editor, STRIP_DEPTH, "600", " after the edit");
    editor.clickNode(editor.reveal(PADS, AccessibilityRole.Checkbox));
    checkAccepted("pads under the columns");
    UsabilitySuite.check(editor.isOn(PADS, AccessibilityRole.Checkbox), "the columns get pads");
    suite.stepAtEverySize("pads and strip depth");
    editor.clickNode(editor.reveal(PADS, AccessibilityRole.Checkbox));
    checkAccepted("no pads");

    UsabilitySuite.commit(editor, RAFT_THICKNESS, "300");
    checkAccepted("the raft");
    UsabilitySuite.checkField(editor, RAFT_THICKNESS, "300", " after the edit");
    editor.reveal("Raft projection (mm)", AccessibilityRole.TextField);
    suite.stepAtEverySize("raft");
  }

  // Helpers

  /** Brings a ribbon tab to the front; a click on the one already there would collapse the ribbon. */
  function showTools(tab:String):Void {
    var name = 'Show $tab tools';
    if (editor.visible(name, AccessibilityRole.Button)) editor.click(name, AccessibilityRole.Button);
  }

  /** Clicks the Structure tool whose hint starts with `hint`; the hint may go on with why it cannot work yet. */
  function chooseTool(hint:String):Void {
    showTools("Structure");
    var name = UsabilitySuite.startingWith(editor, hint);
    editor.click(name, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(name, AccessibilityRole.Button), '"$name" is the tool in use');
  }

  function showGround():Void {
    editor.clickNode(editor.reveal("Active level", AccessibilityRole.ComboBox));
    var levels = [for (label in editor.labels()) if (label.startsWith("Ground · ")) label];
    UsabilitySuite.check(levels.length == 1, "the level list offers Ground once, got " + levels.join(" | "));
    editor.click(levels[0]);
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level") == levels[0], "the plan shows Ground");
  }

  /** The toolbar and the Inspector agree on the roof. */
  function checkRoof(shown:String, form:String, pitch:String):Void {
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Roof form") == shown, 'the toolbar shows "$shown"');
    UsabilitySuite.check(inspectorChoice("Form") == form, 'the Inspector shows "$form"');
    UsabilitySuite.checkField(editor, "Pitch (%)", pitch, " on a " + form + " roof");
  }

  /** What the Inspector's drop-down list `label` shows, once scrolled to. */
  function inspectorChoice(label:String):String
    return editor.reveal(label, AccessibilityRole.ComboBox).accessibleValue() ?? "";

  function building():ArchitectureSession {
    var open = editor.app.session.architecture;
    if (open == null) throw "No building is open";
    return open;
  }

  /** The building took the last edit; otherwise it says why not. */
  function checkAccepted(what:String):Void {
    var message = building().message;
    UsabilitySuite.check(message == "", 'the building accepts $what, got "$message"');
  }

  /** Clicks the plan where it shows the point `x`, `y`, in millimetres. */
  function clickPlan(x:Float, y:Float):Void {
    var at = planPoint(x, y);
    editor.clock += UiDriver.CLICK_SPACING;
    editor.press(at, 0, 0.0);
    editor.settle();
  }

  /** Drags over the plan between two points in millimetres. */
  function dragPlan(x:Float, y:Float, endX:Float, endY:Float):Void {
    var from = planPoint(x, y), to = planPoint(endX, endY);
    editor.clock += UiDriver.CLICK_SPACING;
    var ui = editor.ui, held = UiModifier.empty(), at = editor.clock;
    ui.pointerMove(from.x, from.y);
    editor.submit();
    ui.pointerDown(from.x, from.y, 0, held, 0, null, at);
    editor.submit();
    ui.pointerMove(to.x, to.y);
    editor.submit();
    ui.pointerUp(to.x, to.y, 0, held, 0, null, at + 0.3);
    editor.settle();
  }

  /** Where in the window the plan shows a point; fails when it is out of sight or under another control. */
  function planPoint(x:Float, y:Float):{x:Float, y:Float} {
    var session = building(), plan = editor.require(PLAN, AccessibilityRole.Image), bounds = plan.viewportBounds();
    // The plan leaves its bottom 30 pixels to the scale bar.
    var frame = new PlanFrame(session.plan.levels[session.floorIndex], bounds.width, bounds.height - 30.0,
      session.camera, session.basis, session.referenceFloor(), session.plan.building.columns);
    var at = {x: bounds.x + frame.x(x), y: bounds.y + frame.y(y)};
    var shown = UiDriver.shownBounds(plan, editor.frame);
    if (at.x < shown.x || at.y < shown.y || at.x >= shown.x + shown.width || at.y >= shown.y + shown.height)
      throw 'The plan point $x, $y is outside the plan';
    var over:Null<RenderNode> = null;
    for (hit in editor.ui.events.hitTestPath(at.x, at.y)) if (hit.semantics != null) over = hit;
    if (over != plan)
      throw 'The plan point $x, $y is under ' + (over == null ? "nothing" : UiDriver.describe(over));
    return at;
  }
}
