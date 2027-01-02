package usability;

import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * What a finished building is handed over as: schedules of its materials, rooms, doors and windows, one of them saved
 * and placed on a sheet beside the floor plan, and the HXON text behind it all, which is broken, mended and edited while
 * the plan stays as it was. Every step is audited at both window sizes.
 *
 * The CSV and PDF exports are not here: they ask for a file in the system's dialog, which this suite has no window for.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
class BimDeliverablesJourney {
  static inline final VIEW = "Document view";
  static inline final CODE = "HXON source";

  static inline final SCHEDULE = "Schedule";
  static inline final SAVED = "Door schedule";
  static inline final COPY = "Door schedule copy";
  /** What the saved schedule is called after the edit in Code. */
  static inline final RENAMED = "Entry schedule";

  static inline final PLACED = "Viewport on sheet";
  static inline final TO_PLACE = "View to place";
  /** How both lists of the sheet's form name the saved schedule. */
  static inline final TABLE = "Schedule / Door schedule";
  static inline final SHOW_CHAINS = "Show dimension chains";
  static inline final HIDE_CHAINS = "Hide dimension chains";

  /** The apartment's rooms, doors and windows. */
  static inline final ROOMS = 4;
  static inline final DOORS = 4;
  static inline final WINDOWS = 4;

  final bim:BimPlanDriver;

  function new(final suite:UsabilitySuite, final editor:UiDriver) {
    bim = BimPlanDriver(suite, editor);
  }

  public static function run(suite:UsabilitySuite):Void {
    final journey = BimDeliverablesJourney(suite, BimPlanDriver.openExample(suite, UsabilitySuite.BUILDING));
    journey.openBuilding();
    journey.lookThroughSchedules();
    journey.saveSchedule();
    journey.copyAndDeleteSchedule();
    journey.createDrawingSet();
    journey.adjustPlanOnSheet();
    journey.placeSchedule();
    journey.breakAndMendCode();
    journey.renameInCode();
  }

  function openBuilding():Void {
    suite.narrate("Open the starter apartment example to prepare schedules, drawing sheets, and HXON source.");
    checkBuilding("the opened apartment");
    suite.stepAtEverySize("apartment");
  }

  // Schedules

  /** Each kind of schedule counts what the building has, and a picked opening leads to its place on the plan. */
  function lookThroughSchedules():Void {
    suite.narrate("Open schedules and quantities from the Views tab to inspect the building material takeoff.");
    editor.click("Show Views tools", AccessibilityRole.Button);
    editor.click("Inspect schedules and quantities", AccessibilityRole.Button);
    checkChoice(SCHEDULE, "Custom materials", "Quantities opens on the materials");
    checkText("Material quantities   ·   ", "the materials say how many elements they come from");
    suite.stepAtEverySize("material schedule");

    suite.narrate("Switch to Custom rooms to review all four rooms listed on the ground storey.");
    UsabilitySuite.choose(editor, SCHEDULE, "Custom rooms");
    checkText('Rooms ($ROOMS)', "the room schedule counts the rooms");
    final rooms = buttonsWith(" · Ground · ");
    UsabilitySuite.check(rooms.length == ROOMS, "each room has a row, got " + rooms.join(" | "));
    suite.stepAtEverySize("room schedule");

    suite.narrate("Open Custom doors to list every door opening with its storey and tag.");
    UsabilitySuite.choose(editor, SCHEDULE, "Custom doors");
    checkText('$DOORS doors   ·   ', "the door schedule counts the doors");
    checkOpeningRows(DOORS, "door");
    suite.stepAtEverySize("door schedule");

    suite.narrate("Switch to Custom windows and pick one row to reveal the Show in plan action.");
    UsabilitySuite.choose(editor, SCHEDULE, "Custom windows");
    checkText('$WINDOWS windows   ·   ', "the window schedule counts the windows");
    checkOpeningRows(WINDOWS, "window");
    final row = buttonsWith("#d2")[0];
    press(row);
    UsabilitySuite.check(has("Clear  ·  " + row) && has("Show in plan"),
      "a picked window can be let go of, or shown in the plan");
    suite.stepAtEverySize("picked window");
    press("Clear  ·  " + row);
    UsabilitySuite.check(!has("Show in plan"), "Clear lets go of the window");
  }

  /** The door list becomes a schedule of the building once it has a name. */
  function saveSchedule():Void {
    suite.narrate("Return to Custom doors and type Door schedule to enable creating a saved schedule.");
    UsabilitySuite.choose(editor, SCHEDULE, "Custom doors");
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Create"), "a schedule needs a name first");
    editor.replaceText("Schedule name", SAVED);
    UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, "Create"), "a named schedule can be created");
    suite.stepAtEverySize("named schedule");

    suite.narrate("Click Create to save Door schedule directly into the building model.");
    press("Create");
    checkChoice(SCHEDULE, SAVED, "the new schedule is the one shown");
    checkText('$DOORS doors   ·   ', "the saved schedule still lists the doors");
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Update"), "a saved schedule has no changes");
    suite.stepAtEverySize("saved schedule");

    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runCheck = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        if (i == 0)
          suite.narrate("Open the schedule picker to verify Door schedule is listed alongside the built-in views.");
        editor.clickNode(editor.reveal(SCHEDULE, AccessibilityRole.ComboBox));
        UsabilitySuite.check(editor.visible(SAVED, AccessibilityRole.ListItem), "the list offers the schedule" + at);
        suite.step("list of schedules" + at);
        editor.click(SAVED, AccessibilityRole.ListItem);
      };
      if (i == 0) runCheck() else suite.withVideoPaused(runCheck);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));
  }

  /** A copy is deleted in two steps, which can be called off, and the original stays. */
  function copyAndDeleteSchedule():Void {
    suite.narrate("Duplicate Door schedule so we can safely test two-step schedule deletion.");
    press("Duplicate schedule");
    checkChoice(SCHEDULE, COPY, "Duplicate shows the copy");
    suite.stepAtEverySize("copied schedule");

    suite.narrate("Click Delete schedule to show the inline confirmation step, then cancel to keep it.");
    press("Delete schedule");
    checkChoice(SCHEDULE, COPY, "one click on Delete deletes nothing");
    UsabilitySuite.check(has("Confirm delete schedule"), "Delete asks first");
    suite.stepAtEverySize("deleting a schedule");
    press("Cancel deleting schedule");
    UsabilitySuite.check(has("Delete schedule") && !has("Confirm delete schedule"), "Cancel calls the delete off");
    checkChoice(SCHEDULE, COPY, "Cancel keeps the schedule");

    suite.narrate("Confirm deleting the duplicate schedule while keeping the original Door schedule intact.");
    press("Delete schedule");
    press("Confirm delete schedule");
    checkChoice(SCHEDULE, "Custom doors", "deleting a door schedule leaves the doors in view");
    suite.stepAtEverySize("deleted schedule");

    editor.clickNode(editor.reveal(SCHEDULE, AccessibilityRole.ComboBox));
    UsabilitySuite.check(editor.find(COPY, AccessibilityRole.ListItem) == null, "the copy is gone from the list");
    editor.click(SAVED, AccessibilityRole.ListItem);
    checkChoice(SCHEDULE, SAVED, "the original is still there");
  }

  // Sheets

  function createDrawingSet():Void {
    suite.narrate("Switch to Sheet view to see the empty-sheet prompt before generating drawings.");
    UsabilitySuite.choose(editor, VIEW, "Sheet");
    suite.stepAtEverySize("no sheets");
    suite.narrate("Create the starter drawing set to populate sheet A101 with the floor plan.");
    press("Create drawing set from the Inspector");
    UsabilitySuite.checkSheet(editor, "A101", "Floor plans");
    suite.stepAtEverySize("drawing set");
  }

  /** The plan on the sheet hides and shows its dimensions, and dragging it can go without snapping. */
  function adjustPlanOnSheet():Void {
    suite.narrate("Select the Ground floor plan viewport on sheet A101 to inspect its display toggles.");
    editor.clickNode(editor.reveal(PLACED, AccessibilityRole.ComboBox));
    final plans = [for (label in editor.labels(AccessibilityRole.ListItem)) if (label.startsWith("Ground   1:")) label];
    UsabilitySuite.check(plans.length == 1, "the sheet has the floor plan once, got " + plans.join(" | "));
    editor.click(plans[0], AccessibilityRole.ListItem);
    checkChoice(PLACED, plans[0], "the floor plan is selected on the sheet");
    UsabilitySuite.check(has(HIDE_CHAINS), "the drawing set shows the plan's dimensions");
    suite.stepAtEverySize("selected plan on the sheet");

    suite.narrate("Hide dimension chains on the sheet viewport for a cleaner layout preview.");
    toggle(HIDE_CHAINS, SHOW_CHAINS);
    checkChoice(PLACED, plans[0], "the plan stays selected without its dimensions");
    suite.stepAtEverySize("plan without dimension chains");
    suite.narrate("Restore dimension chains so exterior wall measurements reappear on the plan.");
    toggle(SHOW_CHAINS, HIDE_CHAINS);
    suite.stepAtEverySize("plan with dimension chains");

    suite.narrate("Toggle grid snapping off briefly, then turn snapping back on for precise alignment.");
    toggle("Snap on", "Snap off");
    suite.stepAtEverySize("snap off");
    toggle("Snap off", "Snap on");
  }

  /** The saved schedule has no room beside the plan on A3. The form says so, and larger paper takes it. */
  function placeSchedule():Void {
    suite.narrate("Choose our saved Door schedule in View to place so we can add it onto the sheet.");
    UsabilitySuite.choose(editor, TO_PLACE, TABLE);
    suite.stepAtEverySize("schedule to place");
    suite.narrate("Attempt placing the schedule on A3 paper to verify it reports insufficient room.");
    press("Place schedule");
    checkText("No room for this schedule.", "a full sheet says why it refuses the schedule");
    suite.stepAtEverySize("no room for the schedule");

    suite.narrate("Increase the sheet paper size to A2 to make space beside the floor plan.");
    UsabilitySuite.choose(editor, "Paper size", "A2");
    checkText("Not applied yet.", "the new paper size waits to be applied");
    suite.stepAtEverySize("larger paper");
    suite.narrate("Place the Door schedule onto the A2 sheet and confirm the warning clears.");
    press("Place schedule");
    checkChoice(PLACED, TABLE, "the placed schedule is selected on the sheet");
    checkChoice("Paper size", "A2", "placing applies the paper size");
    UsabilitySuite.check(has("Remove schedule") && !has(HIDE_CHAINS) && !has(SHOW_CHAINS),
      "a schedule can be removed, and has no dimensions to show");
    UsabilitySuite.check(textStarting("No room for this schedule.") == null, "the refusal is gone");
    suite.stepAtEverySize("schedule on the sheet");
  }

  // Code

  /** A syntax error is reported and leaves the building alone, and Revert brings the applied text back. */
  function breakAndMendCode():Void {
    UsabilitySuite.choose(editor, VIEW, "Plan");
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runCheck = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        if (i == 0)
          suite.narrate("Open the Code tab to inspect the synced HXON source behind the building and schedule.");
        editor.click("Code", AccessibilityRole.Tab);
        final accepted = editor.fieldValue(CODE);
        for (part in ['Building "Apartment"', 'schedule "$SAVED"', 'sheet "Floor plans"'])
          UsabilitySuite.check(accepted.contains(part), 'Code shows $part' + at);
        UsabilitySuite.check(editor.visible("In sync", AccessibilityRole.Text), "Code matches the building" + at);
        suite.step("code" + at);

        if (i == 0)
          suite.narrate("Introduce a syntax error and press Ctrl+Enter to confirm the draft error is flagged.");
        editor.replaceText(CODE, accepted + "\nlevel {");
        editor.pressKey(UiKey.Enter, UiModifier.Control);
        UsabilitySuite.check(editor.visible("Draft has errors", AccessibilityRole.Text), "a broken text says so" + at);
        final error = UsabilitySuite.startingWith(editor, "Not applied: Line ");
        UsabilitySuite.check(editor.visible(error, AccessibilityRole.Button), "the error names its line" + at);
        suite.step("code error" + at);

        if (i == 0)
          suite.narrate("Switch back to 2D Plan to confirm the live building remains intact despite the error.");
        showPlan("with an error in Code" + at);
        suite.observe(editor.shows("Not applied"), "the 2D Plan does not say that Code has an error" + at);
        suite.step("plan with an error in Code" + at);

        if (i == 0) suite.narrate("Return to Code and click Revert to restore the last valid HXON source.");
        editor.click("Code", AccessibilityRole.Tab);
        UsabilitySuite.check(editor.fieldValue(CODE) == accepted + "\nlevel {", "the broken text is kept" + at);
        editor.click("Revert", AccessibilityRole.Button);
        UsabilitySuite.check(editor.visible("In sync", AccessibilityRole.Text) && !editor.visible("Draft has errors")
          && editor.fieldValue(CODE) == accepted, "Revert brings the applied text back" + at);
        suite.step("mended code" + at);
        if (i == 0) suite.narrate("Check the 2D Plan again after reverting to confirm everything stays synchronized.");
        showPlan("after the error" + at);
        suite.step("plan after the error" + at);
      };
      if (i == 0) runCheck() else suite.withVideoPaused(runCheck);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));
  }

  /** A valid edit in Code reaches the panels: the schedule goes by its new name, and lists the same doors. */
  function renameInCode():Void {
    suite.narrate("Rename Door schedule to Entry schedule directly in HXON Code and apply with Ctrl+Enter.");
    editor.click("Code", AccessibilityRole.Tab);
    final renamed = editor.fieldValue(CODE).replace('schedule "$SAVED"', 'schedule "$RENAMED"');
    editor.replaceText(CODE, renamed);
    editor.pressKey(UiKey.Enter, UiModifier.Control);
    UsabilitySuite.check(editor.visible("In sync", AccessibilityRole.Text) && editor.fieldValue(CODE) == renamed,
      "a valid edit is applied");
    suite.stepAtEverySize("renamed in code");

    suite.narrate("Switch to Quantities to confirm the updated Entry schedule name appears with all four doors.");
    showPlan("after the edit in Code");
    UsabilitySuite.choose(editor, VIEW, "Quantities");
    checkChoice(SCHEDULE, RENAMED, "Quantities shows the schedule by its new name");
    checkText('$DOORS doors   ·   ', "the renamed schedule still lists the doors");
    suite.stepAtEverySize("renamed schedule");
    suite.narrate("Return to the floor plan view to finish the building deliverables walkthrough.");
    UsabilitySuite.choose(editor, VIEW, "Plan");
    checkBuilding("the plan at the end");
    suite.step("back to the plan");
  }

  // Helpers

  function showPlan(when:String):Void {
    editor.click("2D Plan", AccessibilityRole.Tab);
    UsabilitySuite.check(editor.visible(BimPlanDriver.PLAN, AccessibilityRole.Image), "the plan is shown " + when);
    checkBuilding("the plan " + when);
  }

  /** The plan is one picture without a control for each room, so the building it draws is read here. */
  function checkBuilding(what:String):Void {
    final level = bim.level();
    var openings = 0;
    for (wall in level.walls) openings += wall.openings.length;
    UsabilitySuite.check(level.spaces.length == ROOMS && openings == DOORS + WINDOWS,
      '$what has all its rooms and openings, got ${level.spaces.length} and $openings');
  }

  /** Clicks a button of a panel, scrolling to it first. */
  function press(label:String):Void
    editor.clickNode(editor.reveal(label, AccessibilityRole.Button));

  /** Clicks a button that then goes by the name of the opposite action. */
  function toggle(from:String, to:String):Void {
    press(from);
    UsabilitySuite.check(has(to) && !has(from), '"$from" becomes "$to"');
  }

  /** Whether a panel has the button, in sight or scrolled out of it. */
  function has(button:String):Bool return editor.find(button, AccessibilityRole.Button) != null;

  function buttonsWith(fragment:String):Array<String> {
    final result:Array<String> = [];
    editor.tree().walk(node -> {
      final semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.Button) return;
      final label = semantics.label;
      if (label != null && label.contains(fragment)) result.push(label);
    });
    return result;
  }

  /** The openings of the apartment are #d1 to #d8, and each has a row that ends in its storey. */
  function checkOpeningRows(count:Int, kind:String):Void {
    final rows = [for (label in buttonsWith("  #d")) if (label.endsWith("  ·  Ground")) label];
    UsabilitySuite.check(rows.length == count, 'each $kind has a row, got ' + rows.join(" | "));
  }

  /** The text that starts with `start`, in sight or scrolled out of it. */
  function textStarting(start:String):Null<String> {
    var result:Null<String> = null;
    editor.tree().walk(node -> {
      final semantics = node.semantics;
      if (result != null || semantics == null || semantics.role != AccessibilityRole.Text) return;
      final label = semantics.label;
      if (label != null && label.startsWith(start)) result = label;
    });
    return result;
  }

  function checkText(start:String, message:String):Void
    UsabilitySuite.check(textStarting(start) != null, message + "; the window shows: " + editor.labels().join(" | "));

  function checkChoice(list:String, expected:String, message:String):Void {
    final shown = UsabilitySuite.comboValue(editor, list);
    UsabilitySuite.check(shown == expected, '$message, got "$shown"');
  }
}
