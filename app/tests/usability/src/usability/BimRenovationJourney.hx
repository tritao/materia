package usability;

import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.bim.core.Space;

/**
 * Changing rooms that are already there, as someone renovating a building does: a room is split, joined again, extended,
 * copied and moved. A room drawn corner by corner fits beside them. A level of its own then takes another, and after it
 * walls that become a room.
 * Every step is audited at both window sizes.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
class BimRenovationJourney {

  static inline final PARTITION = "Split a room with a partition";
  static inline final MERGE = "Merge adjacent rooms";
  static inline final EXTEND = "Extend a room";
  static inline final TRANSFORM = "Move, copy or mirror rooms";
  static inline final POLYGON = "Click the corners of a room";
  static inline final WALL = "Click to draw walls";
  static inline final PROMOTE = "Promote enclosed walls to a room";

  static inline final MERGE_NEEDS = "Merge needs two adjacent rooms on this level.";
  static inline final PARTITION_NEEDS = "Draw a room first. Partition splits one in two.";
  static inline final PARTITION_LIMIT = "Partition works on rectangular rooms.";

  static inline final WIDTH = "Width in mm or metres";
  static inline final DEPTH = "Depth in mm or metres";
  static inline final WALL_LENGTH = "Wall length in mm or metres";
  static inline final MODE = "Move, copy or array";
  static inline final MIRROR = "Mirror about selection centre";
  static inline final ROTATION = "Rotate counterclockwise about selection centre";
  static inline final OFFSET_X = "X offset in mm";
  static inline final OFFSET_Y = "Y offset in mm";

  /** The corners of a room with one slanted wall, in millimetres. */
  static final OUTLINE = [
    {x: 1000.0, y: 1000.0},
    {x: 7000.0, y: 1000.0},
    {x: 7000.0, y: 3000.0},
    {x: 5000.0, y: 5000.0},
    {x: 1000.0, y: 5000.0}
  ];

  /** A room with a slanted side in the gap between the two rooms, clear of their walls. */
  static final GAP_OUTLINE = [
    {x: 7000.0, y: 2000.0},
    {x: 7800.0, y: 2000.0},
    {x: 7800.0, y: 4000.0},
    {x: 7000.0, y: 3000.0}
  ];

  final bim:BimPlanDriver;

  function new(final suite:UsabilitySuite, final editor:UiDriver) {
    bim = BimPlanDriver(suite, editor);
  }

  public static function run(suite:UsabilitySuite):Void {
    final journey = BimRenovationJourney(suite, suite.launch(UiHostContext.detached(suite.fonts, suite.events)));
    journey.drawRoom();
    journey.splitRoom();
    journey.mergeRooms();
    journey.extendRoom();
    journey.cancelTransform();
    journey.typeOffset();
    journey.copyRoom();
    journey.moveRoom();
    journey.drawPolygonBesideRooms();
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
    suite.narrate("Show all tool tabs and drag out a 6 by 4 meter room to renovate.");
    editor.click(UsabilitySuite.TOOL_SET, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(UsabilitySuite.ROOM_TOOL, AccessibilityRole.Button),
      "showing all tools keeps the Room tool");
    bim.dragPlan(1000, 1000, 7000, 5000);
    bim.checkAccepted("the first room");
    checkRooms(1, "a drag draws a room");
    suite.stepAtEverySize("room to renovate");
  }

  /** A drag that starts outside every room is refused with a reason; one inside splits the room along it. */
  function splitRoom():Void {
    suite.narrate("Select the Partition tool from Model to split the room into two spaces.");
    bim.chooseTool("Model", PARTITION);
    UsabilitySuite.check(!editor.visible(PARTITION_NEEDS), "one room is enough to split");
    suite.stepAtEverySize("partition tool");
    suite.narrate("Drag outside the room first to confirm Partition refuses to start in open space.");
    bim.dragPlan(700, 700, 700, 1500);
    checkRefused("Start inside a room");
    checkRooms(1, "a refused partition changes nothing");
    suite.stepAtEverySize("refused partition");

    suite.narrate("Drag vertically inside the room to split it cleanly into 2 meter and 4 meter rooms.");
    bim.dragPlan(3000, 2000, 3000, 4000);
    bim.checkAccepted("the partition");
    checkRooms(2, "the partition makes two rooms of one");
    UsabilitySuite.check(rooms()[0].width == 2000 && rooms()[1].width == 4000, "the split is where the drag was");
    suite.stepAtEverySize("split room");
  }

  /** Only a wall between two rooms joins them, and with one room left Merge says that it needs two. */
  function mergeRooms():Void {
    suite.narrate("Switch to Merge adjacent rooms to join the partitioned spaces back together.");
    bim.chooseTool("Model", MERGE);
    UsabilitySuite.check(!editor.visible(MERGE_NEEDS), "two rooms are enough to merge");
    suite.stepAtEverySize("merge tool");
    suite.narrate("Click an exterior wall to see Merge refuse walls that do not separate two rooms.");
    bim.clickPlan(1000, 3000);
    checkRefused("Select an interior wall to merge rooms");
    checkRooms(2, "an outer wall joins nothing");
    suite.stepAtEverySize("refused merge");

    suite.narrate("Click the shared interior partition wall to merge both spaces back into one room.");
    bim.clickPlan(3000, 3000);
    bim.checkAccepted("the merge");
    checkRooms(1, "a click on the shared wall joins the rooms");
    UsabilitySuite.check(rooms()[0].width == 6000, "the joined room is as wide as before the split");
    UsabilitySuite.check(editor.visible(MERGE_NEEDS, AccessibilityRole.Text), "Merge says what it needs");
    suite.stepAtEverySize("merged rooms");
  }

  /** A typed size is drawn from where the drag leaves the room's edge, and holds for that one extension. */
  function extendRoom():Void {
    suite.narrate("Select Extend a room under Modify to add an alcove using exact dimensions.");
    bim.chooseTool("Modify", EXTEND);
    for (label in [WIDTH, DEPTH]) UsabilitySuite.checkField(editor, label, "", " before an extension");
    checkDone();
    suite.stepAtEverySize("extend tool");
    suite.narrate("Type a 2000 millimeter width and 1.5 meter depth, which converts live to 1500 millimeters.");
    editor.replaceText(WIDTH, "2000");
    editor.replaceText(DEPTH, "1.5m");
    UsabilitySuite.check(editor.visible("= 1500 mm", AccessibilityRole.Text), "a size in metres is shown in mm");
    suite.stepAtEverySize("extension size");

    suite.narrate("Drag outward from the room edge to apply the typed extension and clear the fields.");
    bim.dragPlan(3000, 5000, 3200, 5300);
    bim.checkAccepted("the extension");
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
    final before = bim.building().accepted;
    suite.narrate("Open the Move, copy, or mirror tool to see its options before selecting a room.");
    bim.chooseTool("Modify", TRANSFORM);
    UsabilitySuite.check(editor.visible("0 selected", AccessibilityRole.Text), "Transform starts with no selection");
    UsabilitySuite.check(!editor.enabled("Apply", AccessibilityRole.Button), "there is nothing to apply yet");
    for (list in [MODE, MIRROR, ROTATION])
      UsabilitySuite.check(editor.visible(list, AccessibilityRole.ComboBox), 'Transform offers "$list"');
    for (field in [OFFSET_X, OFFSET_Y]) UsabilitySuite.checkField(editor, field, "0", " before a transform");
    suite.stepAtEverySize("transform tool");

    suite.narrate("Click the room to select it and enable Apply for the transform controls.");
    bim.clickPlan(4000, 2500);
    UsabilitySuite.check(editor.visible("1 selected", AccessibilityRole.Text), "a click selects the room");
    UsabilitySuite.check(editor.enabled("Apply", AccessibilityRole.Button), "a selection can be applied");
    suite.stepAtEverySize("transform selection");
    suite.narrate("Press Escape to cancel the transform and leave the room completely unchanged.");
    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves Transform");
    UsabilitySuite.check(editor.find("1 selected") == null, "the transform's controls are gone");
    UsabilitySuite.check(bim.building().accepted == before, "a cancelled transform changes nothing");
    suite.stepAtEverySize("cancelled transform");
  }

  /** Enter in an offset's field applies the transform, as it does in the plan. */
  function typeOffset():Void {
    suite.narrate("Reopen Transform, select the room, and enter a negative 500 millimeter X offset.");
    bim.chooseTool("Modify", TRANSFORM);
    bim.clickPlan(4000, 2500);
    editor.replaceText(OFFSET_X, "-500");
    editor.pressKey(UiKey.Enter);
    bim.checkAccepted("the typed move");
    UsabilitySuite.check(rooms()[0].x == 500, 'Enter moves the room by the typed offset, got ${rooms()[0].x}');
    checkTool("Select", "Enter in a field leaves Transform");
    suite.stepAtEverySize("typed offset");
  }

  /** A mirrored and turned copy beside the room, set in the toolbar and applied with its button. */
  function copyRoom():Void {
    suite.narrate("Configure Copy mode with horizontal mirror, 90 degree rotation, and a 7500 millimeter X offset.");
    bim.chooseTool("Modify", TRANSFORM);
    bim.clickPlan(4000, 2500);
    pick(MODE, "Copy");
    pick(MIRROR, "Mirror left/right");
    pick(ROTATION, "90°");
    editor.replaceText(OFFSET_X, "7500");
    UsabilitySuite.check(editor.visible("1 selected", AccessibilityRole.Text), "the choices keep the selection");
    suite.stepAtEverySize("copy with mirror and rotation");
    suite.narrate("Click Apply to create the rotated mirrored copy right beside the original room.");
    editor.click("Apply", AccessibilityRole.Button);
    bim.checkAccepted("the copy");
    checkRooms(2, "the copy is a room of its own");
    UsabilitySuite.check(rooms()[1].width == 5500 && rooms()[1].depth == 6000, "the copy is turned");
    checkTool("Select", "Apply leaves Transform");
    final name = rooms()[0].label + " copy";
    UsabilitySuite.check(rooms()[1].label == name, 'the copy is named "$name", got "${rooms()[1].label}"');
    suite.stepAtEverySize("copied room");
  }

  /** A drag in the plan fills in the offset, and Enter applies it. */
  function moveRoom():Void {
    suite.narrate("Drag the copied room upward on the plan to preview its new Y offset before confirming.");
    bim.chooseTool("Modify", TRANSFORM);
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, MODE) == "Move", "a new transform is a move again");
    final room = rooms()[1];
    final from = room.y;
    final x = room.labelPart.x + room.labelPart.width / 2;
    final y = room.labelPart.y + room.labelPart.depth / 2;
    bim.dragPlan(x, y, x, y + 1000);
    UsabilitySuite.check(editor.fieldValue(OFFSET_Y) != "0", "the toolbar shows how far the room was dragged");
    UsabilitySuite.check(rooms()[1].y == from, "nothing moves before Enter");
    suite.stepAtEverySize("dragged room");
    suite.narrate("Press Enter to commit the dragged move and return to Select.");
    editor.pressKey(UiKey.Enter);
    bim.checkAccepted("the move");
    checkRooms(2, "a move adds no room");
    UsabilitySuite.check(rooms()[1].y > from, "the room has moved up the plan");
    checkTool("Select", "Enter leaves Transform");
    suite.stepAtEverySize("moved room");
  }

  /** A polygon room over another room is refused with a reason. One beside the rooms shares their level. */
  function drawPolygonBesideRooms():Void {
    suite.narrate("Choose the Polygon room tool to draw an irregular room corner by corner.");
    bim.chooseTool("Model", POLYGON);
    UsabilitySuite.check(editor.visible("0 corners", AccessibilityRole.Text), "Polygon is ready on a used level");
    suite.stepAtEverySize("polygon on a used level");
    suite.narrate("Trace corners that overlap an existing room to confirm Polygon rejects the outline.");
    for (corner in OUTLINE) bim.clickPlan(corner.x, corner.y);
    editor.pressKey(UiKey.Enter);
    UsabilitySuite.check(bim.building().message.contains("overlaps"),
      'the refusal says that rooms overlap, got "${bim.building().message}"');
    UsabilitySuite.check(bim.level().polygons.length == 0, "an overlapping polygon changes nothing");
    checkTool("Polygon", "a refused outline stays open");
    suite.stepAtEverySize("polygon over a room");
    editor.pressKey(UiKey.Escape);

    suite.narrate("Draw a slanted polygon room inside the clear gap between the two existing rooms.");
    bim.chooseTool("Model", POLYGON);
    for (corner in GAP_OUTLINE) bim.clickPlan(corner.x, corner.y);
    checkCorners(GAP_OUTLINE.length, "the gap takes every corner");
    editor.pressKey(UiKey.Enter);
    bim.checkAccepted("a polygon room beside rectangular rooms");
    UsabilitySuite.check(bim.level().polygons.length == 1, "the polygon room is on the level of the others");
    checkRooms(2, "the rectangular rooms are still there");
    suite.stepAtEverySize("polygon room beside rooms");
    suite.qaCheck(() -> {
      editor.pressKey(UiKey.Z, UiModifier.Control);
      UsabilitySuite.check(bim.level().polygons.length == 0, "Undo removes only the polygon room");
      checkRooms(2, "Undo keeps the rectangular rooms");
    });
  }

  /** A new level, added while Polygon is in use, takes a polygon room of its own. */
  function addPolygonLevel():Void {
    suite.narrate("Add an empty upper level while keeping the Polygon tool ready for a new outline.");
    bim.chooseTool("Model", POLYGON);
    editor.click("Add level", AccessibilityRole.Button);
    bim.checkAccepted("the empty level");
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level").startsWith("Level 2"),
      "the plan shows the new level");
    checkTool("Polygon", "the new level keeps the tool");
    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves Polygon after a level is added");
    bim.chooseTool("Model", POLYGON);
    suite.stepAtEverySize("polygon tool");

    // The ribbon's button still has the keyboard here, before the first click in the plan.
    bim.chooseTool("Model", POLYGON);
    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves a tool before the plan is clicked");
  }

  /** Backspace takes the last corner back, too few corners are refused, and Escape drops the outline. */
  function takeBackCorners():Void {
    final before = bim.building().accepted;
    suite.narrate("Place three corners on Level 2 to start tracing a polygon outline.");
    bim.chooseTool("Model", POLYGON);
    for (i in 0...3) bim.clickPlan(OUTLINE[i].x, OUTLINE[i].y);
    checkCorners(3, "each click adds a corner");
    suite.stepAtEverySize("polygon corners");
    suite.narrate("Press Backspace to remove the last corner, then Enter to confirm two corners are refused.");
    editor.pressKey(UiKey.Backspace);
    checkCorners(2, "Backspace removes the last corner");
    editor.pressKey(UiKey.Enter);
    UsabilitySuite.check(bim.building().message != "", "two corners are refused with a reason");
    checkTool("Polygon", "a refused outline stays open");
    checkCorners(2, "a refused outline keeps its corners");
    suite.stepAtEverySize("polygon with two corners");

    suite.narrate("Press Escape to discard the incomplete outline and clear the refusal message.");
    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves Polygon");
    checkCorners(0, "Escape drops the outline");
    UsabilitySuite.check(bim.building().message == "", "Escape clears the refusal");
    UsabilitySuite.check(bim.building().accepted == before, "a cancelled outline changes nothing");
    suite.stepAtEverySize("cancelled polygon");
  }

  function closePolygon():Void {
    suite.narrate("Click all five corners and press Enter to close them into a polygon room.");
    bim.chooseTool("Model", POLYGON);
    for (corner in OUTLINE) bim.clickPlan(corner.x, corner.y);
    checkCorners(OUTLINE.length, "every corner is on the outline");
    editor.pressKey(UiKey.Enter);
    bim.checkAccepted("the polygon room");
    final polygons = bim.level().polygons;
    UsabilitySuite.check(polygons.length == 1 && polygons[0].corners.length == OUTLINE.length,
      "Enter closes the outline into a room");
    checkTool("Select", "a closed outline leaves Polygon");
    suite.stepAtEverySize("polygon room");

    suite.narrate("Select the completed polygon room to inspect its usable area in the Inspector.");
    bim.clickPlan(3000, 3000);
    editor.reveal("Usable area", AccessibilityRole.TextField);
    suite.stepAtEverySize("polygon room properties");
  }

  /**
   * A room is there, so Partition says which rooms it splits instead of asking for one. Undo then empties the level,
   * which stays on the plan.
   */
  function undoPolygon():Void {
    suite.narrate("Select Partition beside the polygon room to see that it applies only to rectangular rooms.");
    bim.chooseTool("Model", PARTITION);
    UsabilitySuite.check(!editor.visible(PARTITION_NEEDS), "Partition does not ask for a room that is there");
    UsabilitySuite.check(editor.visible(PARTITION_LIMIT, AccessibilityRole.Text),
      "Partition says which rooms it splits");
    suite.stepAtEverySize("partition beside a polygon room");
    suite.qaCheck(() -> {
      editor.pressKey(UiKey.Z, UiModifier.Control);
      UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level").startsWith("Level 2"),
        "undoing a room on Level 2 stays on Level 2");
      UsabilitySuite.check(bim.level().polygons.length == 0, "Undo removes the polygon room");
      checkRooms(0, "the level is empty again");
      checkWalls(0, "no wall is left on the level");
      suite.stepAtEverySize("undone polygon room");
    });
  }

  /** Four walls on the empty level, clear of the rooms below, one with a typed length, each starting where the last one ends. */
  function drawWalls():Void {
    suite.narrate("Switch to the Wall tool on Level 2 to enclose a space with standalone walls.");
    bim.chooseTool("Model", WALL);
    UsabilitySuite.checkField(editor, WALL_LENGTH, "", " for a new wall");
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Wall assembly") == "Envelope",
      "Wall shows what it builds with");
    checkDone();
    suite.stepAtEverySize("wall tool");
    suite.narrate("Click start and end points on the plan to draw the first wall segment.");
    bim.clickPlan(1000, 1000);
    checkWalls(0, "the first click only starts a wall");
    bim.clickPlan(5000, 1000);
    checkWalls(1, "the second click ends it");
    suite.stepAtEverySize("first wall");

    suite.narrate("Type a 3000 millimeter length to constrain the next vertical wall segment accurately.");
    editor.replaceText(WALL_LENGTH, "3000");
    suite.stepAtEverySize("typed wall length");
    suite.narrate("Continue drawing the remaining three walls to enclose a closed perimeter on Level 2.");
    bim.clickPlan(5000, 2500);
    checkWalls(2, "the next click continues from there");
    UsabilitySuite.check(bim.level().walls.exists(w -> w.vertical && w.length == 3000),
      "the wall has its typed length");
    UsabilitySuite.checkField(editor, WALL_LENGTH, "", " after the wall it was for");
    bim.clickPlan(1000, 4000);
    bim.clickPlan(1000, 1000);
    checkWalls(4, "the walls enclose an area");
    checkRooms(0, "walls alone are not a room");
    editor.pressKey(UiKey.Escape);
    checkTool("Select", "Escape leaves Wall");
    suite.stepAtEverySize("enclosing walls");
  }

  /** A click between the walls makes a room of them, once it has a name. */
  function promoteWalls():Void {
    suite.narrate("Select Promote enclosed walls to turn the four standalone walls into a named room.");
    bim.chooseTool("Modify", PROMOTE);
    UsabilitySuite.checkField(editor, "Room name", "", " before a room is named");
    checkDone();
    suite.stepAtEverySize("promote tool");
    suite.narrate("Click inside the walls without a name first to confirm Promote asks for one.");
    bim.clickPlan(3000, 2500);
    checkRefused("Enter a room name");
    checkTool("Promote", "a refused room keeps the tool");
    suite.stepAtEverySize("promote without a name");

    suite.narrate("Name the room Studio and click inside again to promote the enclosure into a room.");
    editor.replaceText("Room name", "Studio");
    bim.clickPlan(3000, 2500);
    bim.checkAccepted("the promoted room");
    checkRooms(1, "the enclosed area is a room");
    UsabilitySuite.check(rooms()[0].label == "Studio", "the room has the typed name");
    checkTool("Select", "the new room leaves Promote");
    suite.stepAtEverySize("promoted room");
  }

  // Helpers

  /** Chooses from a list, which then shows the choice. */
  function pick(list:String, option:String):Void {
    bim.pick(list, option);
    final shown = UsabilitySuite.comboValue(editor, list);
    UsabilitySuite.check(shown == option, '"$list" shows "$option", got "$shown"');
  }

  function rooms():Array<Space> return bim.level().spaces;

  function checkRooms(expected:Int, message:String):Void
    checkCount(rooms().length, expected, "rooms", message);

  function checkWalls(expected:Int, message:String):Void
    checkCount(bim.level().walls.count(w -> w.independent()), expected, "walls", message);

  function checkCorners(expected:Int, message:String):Void
    checkCount(bim.building().polygonDraft.length, expected, "corners", message);

  function checkCount(found:Int, expected:Int, what:String, message:String):Void
    UsabilitySuite.check(found == expected,
      '$message: expected $expected $what, got $found. ${bim.building().message}');

  function checkTool(expected:String, message:String):Void {
    final tool = bim.building().tool;
    UsabilitySuite.check(tool == expected, '$message: expected the $expected tool, got $tool');
  }

  function checkDone():Void
    UsabilitySuite.check(editor.visible("Done", AccessibilityRole.Button), "the tool can be left with Done");

  /** The building refused the last edit, and the window says why. */
  function checkRefused(reason:String):Void {
    final message = bim.building().message;
    UsabilitySuite.check(message == reason, 'the refusal is "$reason", got "$message"');
    UsabilitySuite.check(editor.shows(reason), '"$reason" can be read');
  }
}
