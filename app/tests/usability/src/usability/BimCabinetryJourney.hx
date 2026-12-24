package usability;

import app.ArchitectureSession;
import app.FloorPlanEdit.PlanFrame;
import bimkit.core.CabinetRun;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * A straight kitchen, as someone fitting it out meets it: the wall that carries the run of base cabinets, the panels of
 * one cabinet, a run that is too long for its wall, a shorter one moved along it and turned to the other side, and the
 * schedules. Every step is audited at both window sizes.
 *
 * A run has no controls of its own: it is a section of its wall's properties. Its cabinets have one standard size, so
 * their number, place and side are all there is to edit.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.ReferenceEditorApp)
class BimCabinetryJourney {
  static inline var KITCHEN = "aec/cabinetrykit/examples/kitchen.hxon";
  static inline var PLAN = "2D floor plan";
  static inline var PROPERTIES = "HXON properties";
  /** The strip below the drawing that holds the plan's caption. */
  static inline var CAPTION_HEIGHT = 30.0;

  static inline var WALL = "Base cabinet host";
  static inline var RUN = "Kitchen base run";
  static inline var COUNT = "Count";
  static inline var ALONG = "Along (mm)";
  static inline var SIDE = "Side";
  /** How the scene names the panels of the run's cabinets; the cabinet's number and the panel follow. */
  static inline var PANELS = "hxon:a1:derived:c1/cabinet/";
  /** A cabinet's two sides, bottom, top, back and plinth rail. */
  static inline var PANELS_EACH = 6;
  static inline var LEFT_SIDE = "Left side";

  final suite:UsabilitySuite;
  final editor:UiDriver;

  function new(suite:UsabilitySuite, editor:UiDriver) {
    this.suite = suite;
    this.editor = editor;
  }

  public static function run(suite:UsabilitySuite):Void {
    final folder = suite.newFolder(), path = folder + "/kitchen.hxon";
    std.fs.Files.writeText(path, UsabilitySuite.readRepository(KITCHEN)).unwrap();
    final editor = suite.launchDocument(folder, path);
    editor.waitFor("the kitchen to open", _ -> editor.visible(PLAN, AccessibilityRole.Image));
    final journey = new BimCabinetryJourney(suite, editor);
    journey.lookAround();
    journey.inspectRun();
    journey.inspectPanel();
    journey.refuseLongRun();
    journey.shortenRun();
    journey.moveRun();
    journey.turnRun();
    journey.readSchedules();
  }

  /** The kitchen opens on its plan, beside the model, the Hierarchy and the Inspector. */
  function lookAround():Void {
    checkRun(4, 250, true, "as authored");
    _ = editor.requireRow(WALL);
    eachSize("kitchen", at -> {
      UsabilitySuite.check(editor.visible(PLAN, AccessibilityRole.Image), "the plan is in sight" + at);
      UsabilitySuite.check(editor.visible(PROPERTIES, AccessibilityRole.ScrollArea),
        "the properties are in sight" + at);
      suite.observe(editor.visible(UiDriver.MODEL_VIEW, AccessibilityRole.Image), "the 3D view is out of sight" + at);
      suite.observe(editor.row(WALL) != null, "the Hierarchy does not show the cabinets' wall" + at);
    });
  }

  /** The wall shows its run's properties, whether it is chosen in the Hierarchy or on the plan. */
  function inspectRun():Void {
    editor.clickNode(editor.requireRow(WALL));
    eachSize("wall from the Hierarchy", at -> checkRunShown("4", "250", "positive", at));

    clickPlan(1000.0, 700.0);
    UsabilitySuite.check(editor.find(COUNT, AccessibilityRole.TextField) == null,
      "a click beside the wall lets go of it");
    clickPlan(1000.0, 0.0);
    eachSize("wall from the plan", at -> checkRunShown("4", "250", "positive", at));
  }

  /** The keyboard leads from the wall to a cabinet and its panels, and a panel shows the run it belongs to. */
  function inspectPanel():Void {
    editor.clickNode(editor.requireRow(WALL));
    editor.pressKey(UiKey.Right);
    for (number in 1...5) _ = editor.requireRow(cabinetRow(number));
    UsabilitySuite.check(editor.row(LEFT_SIDE) == null, "the wall lists its cabinets and not their panels");
    suite.stepAtEverySize("cabinets in the Hierarchy");

    editor.pressKey(UiKey.Right);
    editor.pressKey(UiKey.Right);
    _ = editor.requireRow(LEFT_SIDE);
    final sides = [for (label in editor.labels(AccessibilityRole.TreeItem)) if (label.startsWith(LEFT_SIDE)) label];
    UsabilitySuite.check(sides.length == 1, "one open cabinet lists its own panels alone, got " + sides.join(" | "));
    suite.stepAtEverySize("cabinet panels in the Hierarchy");

    editor.pressKey(UiKey.Right);
    final selected = building().currentScene().selectedId;
    UsabilitySuite.check(selected.startsWith(PANELS),
      'Right selects the first panel of the first cabinet, got "$selected"');
    eachSize("cabinet panel", at -> checkRunShown("4", "250", "positive", at));
    editor.clickNode(editor.requireRow(WALL));
  }

  /** Five cabinets are longer than the wall. The Inspector says so, and the building stays as it was. */
  function refuseLongRun():Void {
    final before = building().accepted;
    UsabilitySuite.commit(editor, COUNT, "5");
    final reason = building().message;
    UsabilitySuite.check(reason.indexOf("does not fit its host wall") >= 0, 'the run is refused, got "$reason"');
    UsabilitySuite.check(reason.indexOf(RUN) >= 0, 'the refusal names the run, got "$reason"');
    UsabilitySuite.check(building().accepted == before, "a refused run changes nothing");
    checkRun(4, 250, true, "after the refusal");
    eachSize("run longer than its wall",
      at -> UsabilitySuite.check(editor.visible(reason, AccessibilityRole.Text), "the reason can be read" + at));
  }

  function shortenRun():Void {
    final before = building().accepted;
    UsabilitySuite.commit(editor, COUNT, "3");
    checkAccepted("three cabinets");
    checkRun(3, 250, true, "after the edit");
    eachSize("three cabinets", at -> checkRunShown("3", "250", "positive", at));

    editor.click("Undo", AccessibilityRole.Button);
    UsabilitySuite.check(building().accepted == before, "Undo brings back the building as it was");
    checkRun(4, 250, true, "after Undo");
    eachSize("undone count", at -> checkRunShown("4", "250", "positive", at));
    editor.click("Redo", AccessibilityRole.Button);
    checkRun(3, 250, true, "after Redo");
    eachSize("redone count", at -> checkRunShown("3", "250", "positive", at));
  }

  /** The shorter run has room to move, up to the end of the wall. */
  function moveRun():Void {
    UsabilitySuite.commit(editor, ALONG, "800");
    checkAccepted("a run that ends with the wall");
    checkRun(3, 800, true, "once moved");
    eachSize("moved run", at -> checkRunShown("3", "800", "positive", at));
    editor.click("Undo", AccessibilityRole.Button);
    checkRun(3, 250, true, "after undoing the move alone");
    editor.click("Redo", AccessibilityRole.Button);
    checkRun(3, 800, true, "after redoing the move");
  }

  function turnRun():Void {
    UsabilitySuite.check(editor.find(SIDE, AccessibilityRole.ComboBox) != null, "a list offers the sides of a run");
    UsabilitySuite.choose(editor, SIDE, "negative");
    checkAccepted("the other side of the wall");
    checkRun(3, 800, false, "once turned");
    eachSize("turned run", at -> checkRunShown("3", "800", "negative", at));
    editor.click("Undo", AccessibilityRole.Button);
    checkRun(3, 800, true, "after undoing the turn");
    checkRunShown("3", "800", "positive", " after undoing the turn");
  }

  /** The schedules open in place of the plan: the wall's material, and no rooms or doors, since there are none. */
  function readSchedules():Void {
    editor.click("Show Views tools", AccessibilityRole.Button);
    editor.click("Inspect schedules and quantities", AccessibilityRole.Button);
    UsabilitySuite.check(editor.shows("Material quantities"), "the quantities open on the building's materials");
    eachSize("material quantities", at -> {
      for (list in ["Schedule", "storeys", "types", "assemblies", "materials"])
        checkReached(list, AccessibilityRole.ComboBox, at);
      checkReached("Back to plan", AccessibilityRole.Button, at);
    });

    for (schedule in [
      {option: "Custom rooms", empty: "No rooms match these filters."},
      {option: "Custom doors", empty: "No doors match this storey."}
    ]) {
      UsabilitySuite.choose(editor, "Schedule", schedule.option);
      eachSize(schedule.option, at -> checkReached(schedule.empty, AccessibilityRole.Text, at));
    }
    editor.clickNode(editor.reveal("Back to plan", AccessibilityRole.Button));
    UsabilitySuite.check(editor.visible(PLAN, AccessibilityRole.Image), "the schedules lead back to the plan");
    suite.stepAtEverySize("back to the plan");
  }

  // Helpers

  /** Checks and audits the screen at each window size, and leaves the window at the first. */
  function eachSize(name:String, check:String->Void):Void {
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      check(at);
      suite.step(name + at);
    }
    _ = UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]);
  }

  /** How the Hierarchy shows the group of a cabinet's panels: its number in the run, and how many there are. */
  static function cabinetRow(number:Int):String return 'Cabinet $number ($PANELS_EACH)';

  /** The control is on screen, or its panel scrolls to it. */
  function checkReached(name:String, role:AccessibilityRole, at:String):Void
    UsabilitySuite.check(editor.onScreen(editor.reveal(name, role)), '"$name" can be reached' + at);

  /** The Inspector has the run under its own heading, with these values, all open to edits. */
  function checkRunShown(count:String, along:String, side:String, at:String):Void {
    checkReached(RUN, AccessibilityRole.Button, at);
    for (entry in [{label: ALONG, value: along}, {label: COUNT, value: count}]) {
      final field = editor.reveal(entry.label, AccessibilityRole.TextField);
      UsabilitySuite.check(UiDriver.isEnabled(field), '"${entry.label}" can be edited' + at);
      UsabilitySuite.checkField(editor, entry.label, entry.value, at);
    }
    _ = editor.reveal(SIDE, AccessibilityRole.ComboBox);
    final shown = UsabilitySuite.comboValue(editor, SIDE);
    UsabilitySuite.check(shown == side, 'the run is on the $side side' + at + ', got "$shown"');
  }

  /** The building has the run, and the model a full set of panels for each of its cabinets. */
  function checkRun(count:Int, along:Int, positive:Bool, when:String):Void {
    final run = cabinetRun();
    UsabilitySuite.check(run.count == count && run.along == along && run.positiveSide == positive,
      'the run has $count cabinets from $along mm $when, got ${run.count} from ${run.along} mm');
    final panels = [for (item in building().currentScene().items()) if (item.id.startsWith(PANELS)) item.id].length;
    UsabilitySuite.check(panels == count * PANELS_EACH, 'the model shows $count cabinets $when, got $panels panels');
  }

  function cabinetRun():CabinetRun {
    for (level in building().plan.levels) for (wall in level.walls) {
      final run = wall.cabinetRun;
      if (run != null) return run;
    }
    throw "The kitchen has no cabinets";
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

  /**
   * Clicks the plan where it shows the point `x`, `y`, in millimetres. The plan is one picture without a control for
   * the wall, so its camera is read to aim.
   */
  function clickPlan(x:Float, y:Float):Void {
    final state = building(), node = editor.require(PLAN, AccessibilityRole.Image), bounds = node.viewportBounds();
    final frame = new PlanFrame(state.plan.levels[state.floorIndex], bounds.width, bounds.height - CAPTION_HEIGHT,
      state.camera, state.basis, state.referenceFloor(), state.plan.building.columns);
    final at = {x: bounds.x + frame.x(x), y: bounds.y + frame.y(y)};
    var over:Null<RenderNode> = null;
    for (hit in editor.ui.events.hitTestPath(at.x, at.y)) if (hit.semantics != null) over = hit;
    if (over != node) throw 'The plan point $x, $y is out of sight or under '
      + (over == null ? "nothing" : UiDriver.describe(over));
    editor.clock += UiDriver.CLICK_SPACING;
    editor.press(at, 0, 0.0);
    _ = editor.settle();
  }
}
