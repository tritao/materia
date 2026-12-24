package usability;

import app.ArchitectureSession;
import app.FloorPlanEdit.PlanFrame;
import bimkit.core.Space;
import bimkit.core.Storey;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * Changing rooms that are already there, as someone renovating a building does: a room is split, joined again, extended,
 * copied and moved. A level of its own then takes a room drawn corner by corner, and after it walls that become a room.
 * Every step is audited at both window sizes.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.Main.ReferenceEditorApp)
class BimRenovationJourney {
  static inline var PLAN = "2D floor plan";
  /** The strip below the drawing that holds the plan's caption. */
  static inline var CAPTION_HEIGHT = 30.0;

  static inline var PARTITION = "Split a room with a partition";
  static inline var MERGE = "Merge adjacent rooms";
  static inline var EXTEND = "Extend a room";
  static inline var TRANSFORM = "Move, copy or mirror rooms";
  static inline var POLYGON = "Click the corners of a room";
  static inline var WALL = "Click to draw walls";
  static inline var PROMOTE = "Promote enclosed walls to a room";

  static inline var MERGE_NEEDS = "Merge needs two adjacent rooms on this level.";
  static inline var POLYGON_NEEDS = "Polygon rooms need a level without rectangular rooms or walls.";
  static inline var PARTITION_NEEDS = "Draw a room first. Partition splits one in two.";
  static inline var PARTITION_LIMIT = "Partition works on rectangular rooms.";

  static inline var WIDTH = "Width in mm or metres";
  static inline var DEPTH = "Depth in mm or metres";
  static inline var WALL_LENGTH = "Wall length in mm or metres";
  static inline var MODE = "Move, copy or array";
  static inline var MIRROR = "Mirror about selection centre";
  static inline var ROTATION = "Rotate counterclockwise about selection centre";
  static inline var OFFSET_X = "X offset in mm";
  static inline var OFFSET_Y = "Y offset in mm";

  /** The corners of a room with one slanted wall, in millimetres. */
  static final OUTLINE = [
    {x: 1000.0, y: 1000.0},
    {x: 7000.0, y: 1000.0},
    {x: 7000.0, y: 3000.0},
    {x: 5000.0, y: 5000.0},
    {x: 1000.0, y: 5000.0}
  ];

  final suite:UsabilitySuite;
  final editor:UiDriver;

  function new(suite:UsabilitySuite, editor:UiDriver) {
    this.suite = suite;
    this.editor = editor;
  }

  public static function run(suite:UsabilitySuite):Void {
    var journey = new BimRenovationJourney(suite, suite.launch(UiHostContext.detached(suite.fonts, suite.events)));
    journey.drawRoom();
    journey.splitRoom();
    journey.mergeRooms();
    journey.extendRoom();
    journey.cancelTransform();
    journey.typeOffset();
    journey.copyRoom();
    journey.moveRoom();
    journey.addPolygonLevel();
    journey.takeBackCorners();
    journey.closePolygon();
    journey.undoPolygon();
    journey.drawWalls();
    journey.promoteWalls();
  }

  /** The room to renovate, 6 by 4 m, with every tool at hand. */
  function drawRoom():Void {
    suite.startEmptyBuilding(editor);
    editor.click(UsabilitySuite.TOOL_SET, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(UsabilitySuite.ROOM_TOOL, AccessibilityRole.Button),
      "showing all tools keeps the Room tool");
    dragPlan(1000, 1000, 7000, 5000);
    checkAccepted("the first room");
    checkRooms(1, "a drag draws a room");
    suite.stepAtEverySize("room to renovate");
  }

  /** A drag that starts outside every room is refused with a reason; one inside splits the room along it. */
  function splitRoom():Void {
    chooseTool("Model", PARTITION);
    UsabilitySuite.check(!editor.visible(PARTITION_NEEDS), "one room is enough to split");
    suite.stepAtEverySize("partition tool");
    dragPlan(700, 700, 700, 1500);
    checkRefused("Start inside a room");
    checkRooms(1, "a refused partition changes nothing");
    suite.stepAtEverySize("refused partition");

    dragPlan(3000, 2000, 3000, 4000);
    checkAccepted("the partition");
    checkRooms(2, "the partition makes two rooms of one");
    UsabilitySuite.check(rooms()[0].width == 2000 && rooms()[1].width == 4000, "the split is where the drag was");
    suite.stepAtEverySize("split room");
  }

  /** Only a wall between two rooms joins them, and with one room left Merge says that it needs two. */
  function mergeRooms():Void {
    chooseTool("Model", MERGE);
    UsabilitySuite.check(!editor.visible(MERGE_NEEDS), "two rooms are enough to merge");
    suite.stepAtEverySize("merge tool");
    clickPlan(1000, 3000);
    checkRefused("Select an interior wall to merge rooms");
    checkRooms(2, "an outer wall joins nothing");
    suite.stepAtEverySize("refused merge");

    clickPlan(3000, 3000);
    checkAccepted("the merge");
    checkRooms(1, "a click on the shared wall joins the rooms");
    UsabilitySuite.check(rooms()[0].width == 6000, "the joined room is as wide as before the split");
    UsabilitySuite.check(editor.visible(MERGE_NEEDS, AccessibilityRole.Text), "Merge says what it needs");
    suite.stepAtEverySize("merged rooms");
  }

  /** A typed size is drawn from where the drag leaves the room's edge, and holds for that one extension. */
  function extendRoom():Void {
    chooseTool("Modify", EXTEND);
    for (label in [WIDTH, DEPTH]) UsabilitySuite.checkField(editor, label, "", " before an extension");
    checkDone();
    suite.stepAtEverySize("extend tool");
    editor.replaceText(WIDTH, "2000");
    editor.replaceText(DEPTH, "1.5m");
    UsabilitySuite.check(editor.visible("= 1500 mm", AccessibilityRole.Text), "a size in metres is shown in mm");
    suite.stepAtEverySize("extension size");

    dragPlan(3000, 5000, 3200, 5300);
    checkAccepted("the extension");
    checkRooms(1, "an extension belongs to its room");
    UsabilitySuite.check(rooms()[0].parts.length == 2 && rooms()[0].depth == 5500,
      "the room grows by the typed size");
    for (label in [WIDTH, DEPTH]) UsabilitySuite.checkField(editor, label, "", " after the extension");
    suite.stepAtEverySize("extended room");
    editor.click("Done", AccessibilityRole.Button);
    checkTool("Select", "Done leaves Extend");
  }

  /** Transform has nothing to apply without a selection, and Escape drops the selection and the tool alike. */
  function cancelTransform():Void {
    final before = building().accepted;
    chooseTool("Modify", TRANSFORM);
    UsabilitySuite.check(editor.visible("0 selected", AccessibilityRole.Text), "Transform starts with no selection");
    UsabilitySuite.check(!editor.enabled("Apply", AccessibilityRole.Button), "there is nothing to apply yet");
    for (list in [MODE, MIRROR, ROTATION])
      UsabilitySuite.check(editor.visible(list, AccessibilityRole.ComboBox), 'Transform offers "$list"');
    for (field in [OFFSET_X, OFFSET_Y]) UsabilitySuite.checkField(editor, field, "0", " before a transform");
    suite.stepAtEverySize("transform tool");

    clickPlan(4000, 2500);
    UsabilitySuite.check(editor.visible("1 selected", AccessibilityRole.Text), "a click selects the room");
    UsabilitySuite.check(editor.enabled("Apply", AccessibilityRole.Button), "a selection can be applied");
    suite.stepAtEverySize("transform selection");
    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves Transform");
    UsabilitySuite.check(editor.find("1 selected") == null, "the transform's controls are gone");
    UsabilitySuite.check(building().accepted == before, "a cancelled transform changes nothing");
    suite.stepAtEverySize("cancelled transform");
  }

  /** Enter in an offset's field applies the transform, as it does in the plan. */
  function typeOffset():Void {
    chooseTool("Modify", TRANSFORM);
    clickPlan(4000, 2500);
    editor.replaceText(OFFSET_X, "-500");
    editor.pressKey(UiKey.Enter);
    checkAccepted("the typed move");
    UsabilitySuite.check(rooms()[0].x == 500, 'Enter moves the room by the typed offset, got ${rooms()[0].x}');
    checkTool("Select", "Enter in a field leaves Transform");
    suite.stepAtEverySize("typed offset");
  }

  /** A mirrored and turned copy beside the room, set in the toolbar and applied with its button. */
  function copyRoom():Void {
    chooseTool("Modify", TRANSFORM);
    clickPlan(4000, 2500);
    pick(MODE, "Copy");
    pick(MIRROR, "Mirror left/right");
    pick(ROTATION, "90°");
    editor.replaceText(OFFSET_X, "7500");
    UsabilitySuite.check(editor.visible("1 selected", AccessibilityRole.Text), "the choices keep the selection");
    suite.stepAtEverySize("copy with mirror and rotation");
    editor.click("Apply", AccessibilityRole.Button);
    checkAccepted("the copy");
    checkRooms(2, "the copy is a room of its own");
    UsabilitySuite.check(rooms()[1].width == 5500 && rooms()[1].depth == 6000, "the copy is turned");
    checkTool("Select", "Apply leaves Transform");
    final name = rooms()[0].label + " copy";
    UsabilitySuite.check(rooms()[1].label == name, 'the copy is named "$name", got "${rooms()[1].label}"');
    suite.stepAtEverySize("copied room");
  }

  /** A drag in the plan fills in the offset, and Enter applies it. */
  function moveRoom():Void {
    chooseTool("Modify", TRANSFORM);
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, MODE) == "Move", "a new transform is a move again");
    final room = rooms()[1], from = room.y;
    final x = room.labelPart.x + room.labelPart.width / 2, y = room.labelPart.y + room.labelPart.depth / 2;
    dragPlan(x, y, x, y + 1000);
    UsabilitySuite.check(editor.fieldValue(OFFSET_Y) != "0", "the toolbar shows how far the room was dragged");
    UsabilitySuite.check(rooms()[1].y == from, "nothing moves before Enter");
    suite.stepAtEverySize("dragged room");
    editor.pressKey(UiKey.Enter);
    checkAccepted("the move");
    checkRooms(2, "a move adds no room");
    UsabilitySuite.check(rooms()[1].y > from, "the room has moved up the plan");
    checkTool("Select", "Enter leaves Transform");
    suite.stepAtEverySize("moved room");
  }

  /** Polygon rooms cannot share a level with these rooms. The tool says so, and adds the level it needs. */
  function addPolygonLevel():Void {
    chooseTool("Model", POLYGON);
    UsabilitySuite.check(editor.visible(POLYGON_NEEDS, AccessibilityRole.Text), "Polygon says what it needs");
    suite.stepAtEverySize("polygon on a used level");
    editor.click("Add empty level", AccessibilityRole.Button);
    checkAccepted("the empty level");
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level").startsWith("Level 2"),
      "the plan shows the new level");
    UsabilitySuite.check(!editor.visible(POLYGON_NEEDS), "the empty level is what Polygon needs");
    checkTool("Polygon", "the new level keeps the tool");
    // The button is gone, and the keyboard focus with it.
    UsabilitySuite.check(editor.find("Add empty level", AccessibilityRole.Button) == null,
      "the empty level needs no button to add one");
    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves Polygon after its button disappears");
    chooseTool("Model", POLYGON);
    suite.stepAtEverySize("polygon tool");

    // The ribbon's button still has the keyboard here, before the first click in the plan.
    chooseTool("Model", POLYGON);
    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves a tool before the plan is clicked");
  }

  /** Backspace takes the last corner back, too few corners are refused, and Escape drops the outline. */
  function takeBackCorners():Void {
    final before = building().accepted;
    chooseTool("Model", POLYGON);
    for (i in 0...3) clickPlan(OUTLINE[i].x, OUTLINE[i].y);
    checkCorners(3, "each click adds a corner");
    suite.stepAtEverySize("polygon corners");
    editor.pressKey(UiKey.Backspace);
    checkCorners(2, "Backspace removes the last corner");
    editor.pressKey(UiKey.Enter);
    UsabilitySuite.check(building().message != "", "two corners are refused with a reason");
    checkTool("Polygon", "a refused outline stays open");
    checkCorners(2, "a refused outline keeps its corners");
    suite.stepAtEverySize("polygon with two corners");

    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves Polygon");
    checkCorners(0, "Escape drops the outline");
    UsabilitySuite.check(building().message == "", "Escape clears the refusal");
    UsabilitySuite.check(building().accepted == before, "a cancelled outline changes nothing");
    suite.stepAtEverySize("cancelled polygon");
  }

  function closePolygon():Void {
    chooseTool("Model", POLYGON);
    for (corner in OUTLINE) clickPlan(corner.x, corner.y);
    checkCorners(OUTLINE.length, "every corner is on the outline");
    editor.pressKey(UiKey.Enter);
    checkAccepted("the polygon room");
    final polygons = level().polygons;
    UsabilitySuite.check(polygons.length == 1 && polygons[0].corners.length == OUTLINE.length,
      "Enter closes the outline into a room");
    checkTool("Select", "a closed outline leaves Polygon");
    suite.stepAtEverySize("polygon room");

    clickPlan(3000, 3000);
    editor.reveal("Usable area", AccessibilityRole.TextField);
    suite.stepAtEverySize("polygon room properties");
  }

  /**
   * A room is there, so Partition says which rooms it splits instead of asking for one. Undo then empties the level,
   * which stays on the plan.
   */
  function undoPolygon():Void {
    chooseTool("Model", PARTITION);
    UsabilitySuite.check(!editor.visible(PARTITION_NEEDS), "Partition does not ask for a room that is there");
    UsabilitySuite.check(editor.visible(PARTITION_LIMIT, AccessibilityRole.Text),
      "Partition says which rooms it splits");
    suite.stepAtEverySize("partition beside a polygon room");
    editor.pressKey(UiKey.Z, UiModifier.Control);
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level").startsWith("Level 2"),
      "undoing a room on Level 2 stays on Level 2");
    UsabilitySuite.check(level().polygons.length == 0, "Undo removes the polygon room");
    checkRooms(0, "the level is empty again");
    checkWalls(0, "no wall is left on the level");
    suite.stepAtEverySize("undone polygon room");
  }

  /** Four walls on the empty level, clear of the rooms below, one with a typed length, each starting where the last one ends. */
  function drawWalls():Void {
    chooseTool("Model", WALL);
    UsabilitySuite.checkField(editor, WALL_LENGTH, "", " for a new wall");
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Wall assembly") == "Envelope",
      "Wall shows what it builds with");
    checkDone();
    suite.stepAtEverySize("wall tool");
    clickPlan(1000, 1000);
    checkWalls(0, "the first click only starts a wall");
    clickPlan(5000, 1000);
    checkWalls(1, "the second click ends it");
    suite.stepAtEverySize("first wall");

    editor.replaceText(WALL_LENGTH, "3000");
    suite.stepAtEverySize("typed wall length");
    clickPlan(5000, 2500);
    checkWalls(2, "the next click continues from there");
    UsabilitySuite.check(level().walls.exists(w -> w.vertical && w.length == 3000), "the wall has its typed length");
    UsabilitySuite.checkField(editor, WALL_LENGTH, "", " after the wall it was for");
    clickPlan(1000, 4000);
    clickPlan(1000, 1000);
    checkWalls(4, "the walls enclose an area");
    checkRooms(0, "walls alone are not a room");
    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves Wall");
    suite.stepAtEverySize("enclosing walls");
  }

  /** A click between the walls makes a room of them, once it has a name. */
  function promoteWalls():Void {
    chooseTool("Modify", PROMOTE);
    UsabilitySuite.checkField(editor, "Room name", "", " before a room is named");
    checkDone();
    suite.stepAtEverySize("promote tool");
    clickPlan(3000, 2500);
    checkRefused("Enter a room name");
    checkTool("Promote", "a refused room keeps the tool");
    suite.stepAtEverySize("promote without a name");

    editor.replaceText("Room name", "Studio");
    clickPlan(3000, 2500);
    checkAccepted("the promoted room");
    checkRooms(1, "the enclosed area is a room");
    UsabilitySuite.check(rooms()[0].label == "Studio", "the room has the typed name");
    checkTool("Select", "the new room leaves Promote");
    suite.stepAtEverySize("promoted room");
  }

  // Helpers

  /** Clicks the tool whose hint starts with `hint` on the ribbon tab `tab`; the hint may go on with what it lacks. */
  function chooseTool(tab:String, hint:String):Void {
    // The tab in front is not named so; a click on it would collapse the ribbon.
    var show = 'Show $tab tools';
    if (editor.visible(show, AccessibilityRole.Button)) editor.click(show, AccessibilityRole.Button);
    var name = UsabilitySuite.startingWith(editor, hint);
    editor.click(name, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(name, AccessibilityRole.Button), '"$name" is the tool in use');
  }

  /** Chooses from a list by its option alone: the same words may be on screen elsewhere. */
  function pick(list:String, option:String):Void {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    editor.clickNode(editor.reveal(option, AccessibilityRole.ListItem));
    var shown = UsabilitySuite.comboValue(editor, list);
    UsabilitySuite.check(shown == option, '"$list" shows "$option", got "$shown"');
  }

  function building():ArchitectureSession {
    var open = editor.app.session.architecture;
    if (open == null) throw "No building is open";
    return open;
  }

  /** The level on the plan. */
  function level():Storey {
    var session = building();
    return session.plan.levels[session.floorIndex];
  }

  function rooms():Array<Space> return level().spaces;

  function checkRooms(expected:Int, message:String):Void
    checkCount(rooms().length, expected, "rooms", message);

  function checkWalls(expected:Int, message:String):Void
    checkCount(level().walls.filter(w -> w.independent()).length, expected, "walls", message);

  function checkCorners(expected:Int, message:String):Void
    checkCount(building().polygonDraft.length, expected, "corners", message);

  function checkCount(found:Int, expected:Int, what:String, message:String):Void
    UsabilitySuite.check(found == expected,
      '$message: expected $expected $what, got $found. ${building().message}');

  function checkTool(expected:String, message:String):Void {
    var tool = building().tool;
    UsabilitySuite.check(tool == expected, '$message: expected the $expected tool, got $tool');
  }

  function checkDone():Void
    UsabilitySuite.check(editor.visible("Done", AccessibilityRole.Button), "the tool can be left with Done");

  /** The building took the last edit; otherwise it says why not. */
  function checkAccepted(what:String):Void {
    var message = building().message;
    UsabilitySuite.check(message == "", 'the building accepts $what, got "$message"');
  }

  /** The building refused the last edit, and the window says why. */
  function checkRefused(reason:String):Void {
    var message = building().message;
    UsabilitySuite.check(message == reason, 'the refusal is "$reason", got "$message"');
    UsabilitySuite.check(editor.shows(reason), '"$reason" can be read');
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
    var frame = new PlanFrame(level(), bounds.width, bounds.height - CAPTION_HEIGHT, session.camera, session.basis,
      session.referenceFloor(), session.plan.building.columns);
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
