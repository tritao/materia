package usability;

import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.bim.core.Wall;

/**
 * Doors and windows as someone new to BIM meets them: a door clears the warning of a room without one, a second door
 * swings into the first and is turned from the list of warnings, and both sizes come from a shared type. Every step is
 * audited at both window sizes.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
class BimOpeningsJourney {
  /** How far from the wall's start a door is centred to stand near the room's south-west corner, in mm. */
  static inline final NEAR_CORNER = 850.0;
  static inline final DOOR_WIDTH = "Width (mm)";
  /** The width of a door that has its type's. */
  static inline final TYPED_WIDTH = "Width (type) (mm)";
  /** How the names of the warnings' quick fix and of the type's Edit button start; the element's name follows. */
  static inline final FLIP = "Flip swing of ";
  static inline final EDIT_TYPE = "Edit Entry door #";

  final bim:BimPlanDriver;

  function new(final suite:UsabilitySuite, final editor:UiDriver) {
    bim = BimPlanDriver(suite, editor);
  }

  public static function run(suite:UsabilitySuite):Void {
    final journey = BimOpeningsJourney(suite, suite.launch(UiHostContext.detached(suite.fonts, suite.events)));
    journey.startRoom();
    journey.placeFirstDoor();
    journey.placeWindow();
    journey.turnDoor();
    journey.resolveSwingConflict();
    journey.createDoorType();
    journey.assignDoorType();
    journey.editDoorType();
  }

  function startRoom():Void {
    suite.startEmptyBuilding(editor);
    suite.placeWarnedRoom(editor);
  }

  /** The Door tool, which the room's warning led to, clears it with one click on a wall. */
  function placeFirstDoor():Void {
    final type = UsabilitySuite.comboValue(editor, "Door type in mm");
    UsabilitySuite.check(type.contains("900×2100"), 'the Door tool shows the size it places, got "$type"');
    // The warning brought the room up close, with its walls out of sight.
    suite.narrate("Fit the plan to view and click the south wall to place the entry door and clear the warning.");
    editor.click("Fit plan to view", AccessibilityRole.Button);
    clickWall("south", NEAR_CORNER);
    checkOpenings(1, "a click on the wall places a door");
    checkNoWarnings("the door gives the room its entrance");
    suite.stepAtEverySize("room with a door");
  }

  function placeWindow():Void {
    suite.narrate("Switch to the Window tool to browse available window sizes before placing one.");
    editor.click("Place a window", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible("Window type in mm", AccessibilityRole.ComboBox),
      "the Window tool offers its types");
    suite.stepAtEverySize("window tool");
    suite.narrate("Click along the north wall to add a window without introducing any warnings.");
    clickWall("north", 2000.0);
    checkOpenings(2, "a click on the wall places a window");
    checkNoWarnings("the window is fine where it is");
    suite.stepAtEverySize("room with a window");
  }

  /** The placed door shows its properties, and turns either way from their lists and from the plan's toolbar. */
  function turnDoor():Void {
    suite.narrate("Select the door to inspect its dimensions along with its default hinge and swing.");
    editor.click(UsabilitySuite.startingWith(editor, "Select and edit elements"), AccessibilityRole.Button);
    clickWall("south", NEAR_CORNER);
    checkRevealed("Height (mm)", "2100", " for the placed door");
    checkChosen("Hinge (default)", "start", " for the placed door");
    checkChosen("Swing (default)", "in", " for the placed door");
    checkRevealed(DOOR_WIDTH, "900", " for the placed door");
    suite.stepAtEverySize("selected door");

    // The first choice of each writes a side the door did not have.
    suite.narrate("Change hinge and swing in the Inspector, then return them to their starting sides.");
    bim.pick("Hinge (default)", "end");
    checkChosen("Hinge", "end", " once chosen");
    bim.pick("Swing (default)", "out");
    checkChosen("Swing", "out", " once chosen");
    bim.pick("Hinge", "start");
    checkChosen("Hinge", "start", " once chosen back");
    bim.pick("Swing", "in");
    checkChosen("Swing", "in", " once chosen back");
    suite.stepAtEverySize("door turned from its properties");

    suite.narrate("Use the toolbar Flip hinge and Flip swing buttons to orient the door outward.");
    editor.click("Flip hinge", AccessibilityRole.Button);
    checkChosen("Hinge", "end", " after Flip hinge");
    editor.click("Flip swing", AccessibilityRole.Button);
    checkChosen("Swing", "out", " after Flip swing");
    checkNoWarnings("the turned door is in nobody's way");
    suite.stepAtEverySize("turned door");
    editor.click("Flip swing", AccessibilityRole.Button);
    checkChosen("Swing", "in", " after flipping it back");
  }

  /** Two doors at one corner swing into each other. Each says so, and turning one from the list settles both. */
  function resolveSwingConflict():Void {
    suite.narrate("Place a second door near the corner so both swings collide and open Building Checks.");
    editor.click("Place a door", AccessibilityRole.Button);
    clickWall("west", NEAR_CORNER);
    checkOpenings(3, "a click on the next wall places a second door");
    UsabilitySuite.checkWarnings(editor, "2 warnings");
    editor.click(UsabilitySuite.startingWith(editor, UsabilitySuite.CHECKS), AccessibilityRole.Button);
    final fixes = [for (label in editor.labels(AccessibilityRole.Button)) if (label.startsWith(FLIP)) label];
    UsabilitySuite.check(fixes.length == 2, "each door in the way offers to turn it, got " + fixes.join(" | "));
    UsabilitySuite.check(editor.shows("Swing conflicts with "), "the list says what is wrong with the doors");
    suite.stepAtEverySize("swing warnings");

    suite.narrate("Apply the suggested flip fix to swing one door outward and resolve both warnings.");
    editor.click(fixes[0], AccessibilityRole.Button);
    UsabilitySuite.check(!editor.visible("BUILDING CHECKS"), "Flip swing closes the list");
    checkNoWarnings("turning one door settles both");
    UsabilitySuite.check(editor.visible("Flip hinge", AccessibilityRole.Button), "the turned door is selected");
    checkChosen("Swing", "out", " after the quick fix");
    suite.stepAtEverySize("settled swings");
  }

  /** The library starts empty, and a new type is named and sized before it is created. */
  function createDoorType():Void {
    suite.narrate("Open the Opening types library to create a reusable specification shared across doors.");
    editor.click("Opening types", AccessibilityRole.Button);
    UsabilitySuite.check(editor.shows("Create a shared specification here"), "an empty library says how to start");
    suite.stepAtEverySize("empty opening library");
    suite.narrate("Start a new door type named Entry door and widen it to 1000 millimeters.");
    editor.clickNode(editor.reveal("New door type", AccessibilityRole.Button));
    editor.replaceText("Type name", "Entry door");
    editor.replaceText(DOOR_WIDTH, "1000");
    suite.stepAtEverySize("new door type");
    suite.narrate("Create the type so it joins the library, ready to be assigned to openings.");
    editor.clickNode(editor.reveal("Create type", AccessibilityRole.Button));
    final shown = UsabilitySuite.comboValue(editor, "Opening type");
    UsabilitySuite.check(shown.startsWith("Door · Entry door #"), 'the library shows the new type, got "$shown"');
    UsabilitySuite.check(editor.find("No assigned openings", AccessibilityRole.Text) != null,
      "no opening has the new type yet");
    suite.stepAtEverySize("opening library");
    backToProperties();
  }

  /** The door takes the type's size, and says where it comes from. */
  function assignDoorType():Void {
    suite.narrate("Assign the shared Entry door type so the selected door adopts its 1000 millimeter width.");
    editor.clickNode(editor.reveal("Type", AccessibilityRole.ComboBox));
    final types = [for (label in editor.labels()) if (label.startsWith("Entry door #")) label];
    UsabilitySuite.check(types.length == 1, "the door offers the shared type once, got " + types.join(" | "));
    editor.click(types[0]);
    checkRevealed(TYPED_WIDTH, "1000", " from the type");
    checkNoWarnings("the wider door is in nobody's way");
    suite.stepAtEverySize("typed door");
  }

  /** An edit of the shared type says how many openings it changes, and changes them. */
  function editDoorType():Void {
    suite.narrate("Reopen Opening types to confirm the assigned type shows its usage count and cannot be deleted.");
    editor.click("Opening types", AccessibilityRole.Button);
    final remove = UsabilitySuite.startingWith(editor, "Delete Entry door #");
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, remove), "a type in use cannot be deleted");
    UsabilitySuite.check(editor.shows("Assigned openings (1)"), "the library counts the openings of the type");
    suite.stepAtEverySize("type in use");
    suite.narrate("Edit Entry door to 1100 millimeters; the form previews how many openings update.");
    final edit = UsabilitySuite.startingWith(editor, EDIT_TYPE);
    editor.clickNode(editor.reveal(edit, AccessibilityRole.Button));
    editor.replaceText(DOOR_WIDTH, "1100");
    UsabilitySuite.check(editor.shows("1 of 1 openings change"), "the form says what the edit changes");
    suite.stepAtEverySize("edited door type");
    suite.narrate("Apply the type update and return to properties to see the wider door without warnings.");
    editor.clickNode(editor.reveal("Apply type changes", AccessibilityRole.Button));
    backToProperties();
    checkRevealed(TYPED_WIDTH, "1100", " from the edited type");
    checkNoWarnings("the edited type still fits");
    suite.stepAtEverySize("door of the edited type");
  }

  function backToProperties():Void {
    editor.clickNode(editor.reveal("Back to properties", AccessibilityRole.Button));
    UsabilitySuite.check(editor.visible("Opening types", AccessibilityRole.Button),
      "the library leads back to the door's properties");
  }

  function checkRevealed(label:String, expected:String, at:String):Void {
    _ = editor.reveal(label, AccessibilityRole.TextField);
    UsabilitySuite.checkField(editor, label, expected, at);
  }

  function checkChosen(list:String, expected:String, at:String):Void {
    final shown = bim.choice(list);
    UsabilitySuite.check(shown == expected, '"$list" is "$expected"$at, got "$shown"');
  }

  /** Without a warning the toolbar has no button for them. */
  function checkNoWarnings(message:String):Void {
    final shown = [for (label in editor.labels(AccessibilityRole.Button))
      if (label.startsWith(UsabilitySuite.CHECKS)) label];
    UsabilitySuite.check(shown.length == 0, message + ", got " + shown.join(" | "));
  }

  function checkOpenings(expected:Int, message:String):Void {
    var found = 0;
    for (wall in bim.level().walls) found += wall.openings.length;
    UsabilitySuite.check(found == expected,
      '$message: expected $expected openings, got $found. ${bim.building().message}');
  }

  /** Clicks the room's wall on the `face` side, `along` mm from its start. */
  function clickWall(face:String, along:Float):Void {
    final wall:Null<Wall> = bim.level().walls.find(w -> w.face == face);
    if (wall == null) throw 'The room has no $face wall';
    bim.clickPlan(wall.x + (wall.vertical ? 0.0 : along), wall.y + (wall.vertical ? along : 0.0));
  }
}
