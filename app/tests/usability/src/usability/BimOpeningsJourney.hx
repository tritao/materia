package usability;

import app.ArchitectureSession;
import app.FloorPlanEdit.PlanFrame;
import bimkit.core.Wall;
import haxeon.ui.core.RenderNode;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * Doors and windows as someone new to BIM meets them: a door clears the warning of a room without one, a second door
 * swings into the first and is turned from the list of warnings, and both sizes come from a shared type. Every step is
 * audited at both window sizes.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.ReferenceEditorApp)
class BimOpeningsJourney {
  static inline var PLAN = "2D floor plan";
  /** The strip below the drawing that holds the plan's caption. */
  static inline var CAPTION_HEIGHT = 30.0;
  /** How far from the wall's start a door is centred to stand near the room's south-west corner, in mm. */
  static inline var NEAR_CORNER = 850.0;
  static inline var DOOR_WIDTH = "Width (mm)";
  /** The width of a door that has its type's. */
  static inline var TYPED_WIDTH = "Width (type) (mm)";
  /** How the names of the warnings' quick fix and of the type's Edit button start; the element's name follows. */
  static inline var FLIP = "Flip swing of ";
  static inline var EDIT_TYPE = "Edit Entry door #";

  public static function run(suite:UsabilitySuite):Void {
    var editor = suite.launch(UiHostContext.detached(suite.fonts, suite.events));
    suite.startEmptyBuilding(editor);
    suite.placeWarnedRoom(editor);
    placeFirstDoor(suite, editor);
    placeWindow(suite, editor);
    turnDoor(suite, editor);
    resolveSwingConflict(suite, editor);
    createDoorType(suite, editor);
    assignDoorType(suite, editor);
    editDoorType(suite, editor);
  }

  /** The Door tool, which the room's warning led to, clears it with one click on a wall. */
  static function placeFirstDoor(suite:UsabilitySuite, editor:UiDriver):Void {
    var type = UsabilitySuite.comboValue(editor, "Door type in mm");
    UsabilitySuite.check(type.indexOf("900×2100") >= 0, 'the Door tool shows the size it places, got "$type"');
    // The warning brought the room up close, with its walls out of sight.
    editor.click("Fit plan to view", AccessibilityRole.Button);
    clickWall(editor, "south", NEAR_CORNER);
    checkOpenings(editor, 1, "a click on the wall places a door");
    checkNoWarnings(editor, "the door gives the room its entrance");
    suite.stepAtEverySize("room with a door");
  }

  static function placeWindow(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.click("Place a window", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible("Window type in mm", AccessibilityRole.ComboBox),
      "the Window tool offers its types");
    suite.stepAtEverySize("window tool");
    clickWall(editor, "north", 2000.0);
    checkOpenings(editor, 2, "a click on the wall places a window");
    checkNoWarnings(editor, "the window is fine where it is");
    suite.stepAtEverySize("room with a window");
  }

  /** The placed door shows its properties, and turns either way from their lists and from the plan's toolbar. */
  static function turnDoor(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.click(UsabilitySuite.startingWith(editor, "Select and edit elements"), AccessibilityRole.Button);
    clickWall(editor, "south", NEAR_CORNER);
    checkRevealed(editor, "Height (mm)", "2100", " for the placed door");
    checkChosen(editor, "Hinge (default)", "start", " for the placed door");
    checkChosen(editor, "Swing (default)", "in", " for the placed door");
    checkRevealed(editor, DOOR_WIDTH, "900", " for the placed door");
    suite.stepAtEverySize("selected door");

    // The first choice of each writes a side the door did not have.
    pick(editor, "Hinge (default)", "end");
    checkChosen(editor, "Hinge", "end", " once chosen");
    pick(editor, "Swing (default)", "out");
    checkChosen(editor, "Swing", "out", " once chosen");
    pick(editor, "Hinge", "start");
    checkChosen(editor, "Hinge", "start", " once chosen back");
    pick(editor, "Swing", "in");
    checkChosen(editor, "Swing", "in", " once chosen back");
    suite.stepAtEverySize("door turned from its properties");

    editor.click("Flip hinge", AccessibilityRole.Button);
    checkChosen(editor, "Hinge", "end", " after Flip hinge");
    editor.click("Flip swing", AccessibilityRole.Button);
    checkChosen(editor, "Swing", "out", " after Flip swing");
    checkNoWarnings(editor, "the turned door is in nobody's way");
    suite.stepAtEverySize("turned door");
    editor.click("Flip swing", AccessibilityRole.Button);
    checkChosen(editor, "Swing", "in", " after flipping it back");
  }

  /** Two doors at one corner swing into each other. Each says so, and turning one from the list settles both. */
  static function resolveSwingConflict(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.click("Place a door", AccessibilityRole.Button);
    clickWall(editor, "west", NEAR_CORNER);
    checkOpenings(editor, 3, "a click on the next wall places a second door");
    UsabilitySuite.checkWarnings(editor, "2 warnings");
    editor.click(UsabilitySuite.startingWith(editor, UsabilitySuite.CHECKS), AccessibilityRole.Button);
    var fixes = [for (label in editor.labels(AccessibilityRole.Button)) if (label.startsWith(FLIP)) label];
    UsabilitySuite.check(fixes.length == 2, "each door in the way offers to turn it, got " + fixes.join(" | "));
    UsabilitySuite.check(editor.shows("Swing conflicts with "), "the list says what is wrong with the doors");
    suite.stepAtEverySize("swing warnings");

    editor.click(fixes[0], AccessibilityRole.Button);
    UsabilitySuite.check(!editor.visible("BUILDING CHECKS"), "Flip swing closes the list");
    checkNoWarnings(editor, "turning one door settles both");
    UsabilitySuite.check(editor.visible("Flip hinge", AccessibilityRole.Button), "the turned door is selected");
    checkChosen(editor, "Swing", "out", " after the quick fix");
    suite.stepAtEverySize("settled swings");
  }

  /** The library starts empty, and a new type is named and sized before it is created. */
  static function createDoorType(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.click("Opening types", AccessibilityRole.Button);
    UsabilitySuite.check(editor.shows("Create a shared specification here"), "an empty library says how to start");
    suite.stepAtEverySize("empty opening library");
    editor.clickNode(editor.reveal("New door type", AccessibilityRole.Button));
    editor.replaceText("Type name", "Entry door");
    editor.replaceText(DOOR_WIDTH, "1000");
    suite.stepAtEverySize("new door type");
    editor.clickNode(editor.reveal("Create type", AccessibilityRole.Button));
    var shown = UsabilitySuite.comboValue(editor, "Opening type");
    UsabilitySuite.check(shown.startsWith("Door · Entry door #"), 'the library shows the new type, got "$shown"');
    UsabilitySuite.check(editor.find("No assigned openings", AccessibilityRole.Text) != null,
      "no opening has the new type yet");
    suite.stepAtEverySize("opening library");
    backToProperties(editor);
  }

  /** The door takes the type's size, and says where it comes from. */
  static function assignDoorType(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.clickNode(editor.reveal("Type", AccessibilityRole.ComboBox));
    var types = [for (label in editor.labels()) if (label.startsWith("Entry door #")) label];
    UsabilitySuite.check(types.length == 1, "the door offers the shared type once, got " + types.join(" | "));
    editor.click(types[0]);
    checkRevealed(editor, TYPED_WIDTH, "1000", " from the type");
    checkNoWarnings(editor, "the wider door is in nobody's way");
    suite.stepAtEverySize("typed door");
  }

  /** An edit of the shared type says how many openings it changes, and changes them. */
  static function editDoorType(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.click("Opening types", AccessibilityRole.Button);
    var remove = UsabilitySuite.startingWith(editor, "Delete Entry door #");
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, remove), "a type in use cannot be deleted");
    UsabilitySuite.check(editor.shows("Assigned openings (1)"), "the library counts the openings of the type");
    suite.stepAtEverySize("type in use");
    var edit = UsabilitySuite.startingWith(editor, EDIT_TYPE);
    editor.clickNode(editor.reveal(edit, AccessibilityRole.Button));
    editor.replaceText(DOOR_WIDTH, "1100");
    UsabilitySuite.check(editor.shows("1 of 1 openings change"), "the form says what the edit changes");
    suite.stepAtEverySize("edited door type");
    editor.clickNode(editor.reveal("Apply type changes", AccessibilityRole.Button));
    backToProperties(editor);
    checkRevealed(editor, TYPED_WIDTH, "1100", " from the edited type");
    checkNoWarnings(editor, "the edited type still fits");
    suite.stepAtEverySize("door of the edited type");
  }

  static function backToProperties(editor:UiDriver):Void {
    editor.clickNode(editor.reveal("Back to properties", AccessibilityRole.Button));
    UsabilitySuite.check(editor.visible("Opening types", AccessibilityRole.Button),
      "the library leads back to the door's properties");
  }

  static function checkRevealed(editor:UiDriver, label:String, expected:String, at:String):Void {
    _ = editor.reveal(label, AccessibilityRole.TextField);
    UsabilitySuite.checkField(editor, label, expected, at);
  }

  /** Chooses from a list by its option alone: the same words may be on screen elsewhere. */
  static function pick(editor:UiDriver, list:String, option:String):Void {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    editor.clickNode(editor.reveal(option, AccessibilityRole.ListItem));
  }

  static function checkChosen(editor:UiDriver, list:String, expected:String, at:String):Void {
    _ = editor.reveal(list, AccessibilityRole.ComboBox);
    var shown = UsabilitySuite.comboValue(editor, list);
    UsabilitySuite.check(shown == expected, '"$list" is "$expected"$at, got "$shown"');
  }

  /** Without a warning the toolbar has no button for them. */
  static function checkNoWarnings(editor:UiDriver, message:String):Void {
    var shown = [for (label in editor.labels(AccessibilityRole.Button))
      if (label.startsWith(UsabilitySuite.CHECKS)) label];
    UsabilitySuite.check(shown.length == 0, message + ", got " + shown.join(" | "));
  }

  static function checkOpenings(editor:UiDriver, expected:Int, message:String):Void {
    var state = building(editor), found = 0;
    for (wall in state.plan.levels[state.floorIndex].walls) found += wall.openings.length;
    UsabilitySuite.check(found == expected, '$message: expected $expected openings, got $found. ${state.message}');
  }

  static function building(editor:UiDriver):ArchitectureSession {
    var state = editor.app.session.architecture;
    if (state == null) throw "The open document is not a building";
    return state;
  }

  /**
   * Clicks the room's wall on the `face` side, `along` mm from its start. The plan is one picture without a control for
   * each wall, so its camera is read to aim, as `UiDriver.clickSketch` does in the 3D view.
   */
  static function clickWall(editor:UiDriver, face:String, along:Float):Void {
    var state = building(editor);
    var level = state.plan.levels[state.floorIndex];
    var wall:Null<Wall> = level.walls.find(w -> w.face == face);
    if (wall == null) throw 'The room has no $face wall';
    var node = editor.require(PLAN, AccessibilityRole.Image);
    var bounds = node.viewportBounds();
    var frame = new PlanFrame(level, bounds.width, bounds.height - CAPTION_HEIGHT, state.camera, state.basis,
      state.referenceFloor(), state.plan.building.columns);
    var at = {
      x: bounds.x + frame.x(wall.x + (wall.vertical ? 0.0 : along)),
      y: bounds.y + frame.y(wall.y + (wall.vertical ? along : 0.0))
    };
    var over:Null<RenderNode> = null;
    for (hit in editor.ui.events.hitTestPath(at.x, at.y)) if (hit.semantics != null) over = hit;
    if (over != node) throw 'The $face wall is out of sight or under '
      + (over == null ? "nothing" : UiDriver.describe(over));
    editor.clock += UiDriver.CLICK_SPACING;
    editor.press(at, 0, 0.0);
    _ = editor.settle();
  }
}
