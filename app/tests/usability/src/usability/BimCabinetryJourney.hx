package usability;

import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.bim.core.CabinetRun;
import materia.cabinetry.BuildingMillwork;
import materia.cabinetry.ui.CabinetryCncExtension;
import materia.machine.stock.ui.StockSimulationKind;
import materia.machine.stock.ui.StockSimulationRenderContributor;

/**
 * A straight kitchen, as someone fitting it out meets it: the wall that carries the run of base cabinets, the panels of
 * one cabinet, a run that is too long for its wall, a shorter one moved along it and turned to the other side, and the
 * schedules. Every step is audited at both window sizes.
 *
 * The Cabinets tool places a run with a click on a wall. A run has no controls of its own: it is a section of its wall's
 * properties. Its cabinets have one standard size, so their number, place and side are all there is to edit.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
class BimCabinetryJourney {
  static inline final KITCHEN = "aec/cabinetry/examples/kitchen.hxon";
  static inline final PROPERTIES = "HXON properties";

  static inline final WALL = "Base cabinet host";
  static inline final RUN = "Kitchen base run";
  static inline final COUNT = "Count";
  static inline final ALONG = "Along (mm)";
  static inline final SIDE = "Side";
  /** How the scene names the panels of the run's cabinets; the cabinet's number and the panel follow. */
  static inline final PANELS = "hxon:a1:derived:c1/cabinet/";
  /** A cabinet's two sides, bottom, top, back and plinth rail. */
  static inline final PANELS_EACH = 6;
  static inline final LEFT_SIDE = "Left side";

  static inline final WALL_TOOL = "Click to draw walls";
  static inline final CABINETS_TOOL = "Click a standalone wall to place base cabinets";
  static inline final TOOL_COUNT = "Number of cabinets to place";
  static inline final TOOL_SIDE = "Side of the wall for cabinets";
  static inline final PREVIEW_CNC = "Preview & Verify 3D CNC";

  final bim:BimPlanDriver;

  function new(final suite:UsabilitySuite, final editor:UiDriver) {
    bim = BimPlanDriver(suite, editor);
  }

  public static function run(suite:UsabilitySuite):Void {
    final journey = BimCabinetryJourney(suite, BimPlanDriver.openExample(suite, KITCHEN));
    journey.lookAround();
    journey.inspectRun();
    journey.inspectPanel();
    journey.refuseLongRun();
    journey.shortenRun();
    journey.moveRun();
    journey.turnRun();
    journey.changeRunWithTool();
    journey.placeRunOnNewWall();
    journey.readSchedules();
    journey.previewMillworkCnc();
  }

  /** The kitchen opens on its plan, beside the model, the Hierarchy and the Inspector. */
  function lookAround():Void {
    suite.narrate("Open the kitchen example to view the cabinet run across the 2D plan, Hierarchy, and Inspector.");
    checkRun(4, 250, true, "as authored");
    _ = editor.requireRow(WALL);
    bim.eachSize("kitchen", at -> {
      UsabilitySuite.check(editor.visible(BimPlanDriver.PLAN, AccessibilityRole.Image), "the plan is in sight" + at);
      UsabilitySuite.check(editor.visible(PROPERTIES, AccessibilityRole.ScrollArea),
        "the properties are in sight" + at);
      suite.observe(editor.visible(UiDriver.MODEL_VIEW, AccessibilityRole.Image), "the 3D view is out of sight" + at);
      suite.observe(editor.row(WALL) != null, "the Hierarchy does not show the cabinets' wall" + at);
    });
  }

  /** The wall shows its run's properties, whether it is chosen in the Hierarchy or on the plan. */
  function inspectRun():Void {
    suite.narrate("Select the host wall in the Hierarchy to inspect its four-cabinet run properties.");
    editor.clickNode(editor.requireRow(WALL));
    bim.eachSize("wall from the Hierarchy", at -> checkRunShown("4", "250", "positive", at));

    suite.narrate("Click empty space to clear selection, then pick the wall directly on the floor plan.");
    bim.clickPlan(1000.0, 700.0);
    UsabilitySuite.check(editor.find(COUNT, AccessibilityRole.TextField) == null,
      "a click beside the wall lets go of it");
    bim.clickPlan(1000.0, 0.0);
    bim.eachSize("wall from the plan", at -> checkRunShown("4", "250", "positive", at));
  }

  /** The keyboard leads from the wall to a cabinet and its panels, and a panel shows the run it belongs to. */
  function inspectPanel():Void {
    suite.narrate("Expand the host wall in the Hierarchy with Right arrow to reveal all four cabinets.");
    editor.clickNode(editor.requireRow(WALL));
    editor.pressKey(UiKey.Right);
    for (number in 1...5) _ = editor.requireRow(cabinetRow(number));
    UsabilitySuite.check(editor.row(LEFT_SIDE) == null, "the wall lists its cabinets and not their panels");
    suite.stepAtEverySize("cabinets in the Hierarchy");

    suite.narrate("Expand the first cabinet to list each individual panel inside the Hierarchy.");
    editor.pressKey(UiKey.Right);
    editor.pressKey(UiKey.Right);
    _ = editor.requireRow(LEFT_SIDE);
    final sides = [for (label in editor.labels(AccessibilityRole.TreeItem)) if (label.startsWith(LEFT_SIDE)) label];
    UsabilitySuite.check(sides.length == 1, "one open cabinet lists its own panels alone, got " + sides.join(" | "));
    suite.stepAtEverySize("cabinet panels in the Hierarchy");

    suite.narrate("Select the left side panel to review its read-only blank count and run coordinates.");
    editor.pressKey(UiKey.Right);
    final selected = bim.building().currentScene().selectedId;
    UsabilitySuite.check(selected.startsWith(PANELS),
      'Right selects the first panel of the first cabinet, got "$selected"');
    bim.eachSize("cabinet panel", at -> {
      for (entry in [
        {label: "Panel", value: LEFT_SIDE},
        {label: "Cabinet", value: "1 of 4"},
        {label: "Identical blanks", value: "8 in this run"},
        {label: "Centre", value: "259, 330, 360 mm"}
      ]) {
        final field = editor.reveal(entry.label, AccessibilityRole.TextField);
        UsabilitySuite.check(!UiDriver.isEnabled(field), '"${entry.label}" is read-only' + at);
        UsabilitySuite.checkField(editor, entry.label, entry.value, at);
      }
      checkRunShown("4", "250", "positive", at);
    });
    editor.clickNode(editor.requireRow(WALL));
  }

  /** Five cabinets are longer than the wall. The Inspector says so, and the building stays as it was. */
  function refuseLongRun():Void {
    final before = bim.building().accepted;
    suite.narrate("Enter five cabinets in the Inspector to verify an oversized run is refused with a clear reason.");
    UsabilitySuite.commit(editor, COUNT, "5");
    final reason = bim.building().message;
    UsabilitySuite.check(reason.contains("does not fit its host wall"), 'the run is refused, got "$reason"');
    UsabilitySuite.check(reason.contains(RUN), 'the refusal names the run, got "$reason"');
    UsabilitySuite.check(bim.building().accepted == before, "a refused run changes nothing");
    checkRun(4, 250, true, "after the refusal");
    bim.eachSize("run longer than its wall",
      at -> UsabilitySuite.check(editor.visible(reason, AccessibilityRole.Text), "the reason can be read" + at));
  }

  function shortenRun():Void {
    final before = bim.building().accepted;
    suite.narrate("Shorten the cabinet count to three so the run has free space along the wall.");
    UsabilitySuite.commit(editor, COUNT, "3");
    bim.checkAccepted("three cabinets");
    checkRun(3, 250, true, "after the edit");
    bim.eachSize("three cabinets", at -> checkRunShown("3", "250", "positive", at));

    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(bim.building().accepted == before, "Undo brings back the building as it was");
      checkRun(4, 250, true, "after Undo");
      bim.eachSize("undone count", at -> checkRunShown("4", "250", "positive", at));
      editor.click("Redo", AccessibilityRole.Button);
      checkRun(3, 250, true, "after Redo");
      bim.eachSize("redone count", at -> checkRunShown("3", "250", "positive", at));
    });
  }

  /** The shorter run has room to move, up to the end of the wall. */
  function moveRun():Void {
    suite.narrate("Slide the shorter run to 800 millimeters along the wall so it sits flush with the end.");
    UsabilitySuite.commit(editor, ALONG, "800");
    bim.checkAccepted("a run that ends with the wall");
    checkRun(3, 800, true, "once moved");
    bim.eachSize("moved run", at -> checkRunShown("3", "800", "positive", at));
    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      checkRun(3, 250, true, "after undoing the move alone");
      editor.click("Redo", AccessibilityRole.Button);
      checkRun(3, 800, true, "after redoing the move");
    });
  }

  function turnRun():Void {
    suite.narrate("Switch Side to negative to flip the entire cabinet run to the opposite face of the wall.");
    UsabilitySuite.check(editor.find(SIDE, AccessibilityRole.ComboBox) != null, "a list offers the sides of a run");
    UsabilitySuite.choose(editor, SIDE, "negative");
    bim.checkAccepted("the other side of the wall");
    checkRun(3, 800, false, "once turned");
    bim.eachSize("turned run", at -> checkRunShown("3", "800", "negative", at));
    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      checkRun(3, 800, true, "after undoing the turn");
      checkRunShown("3", "800", "positive", " after undoing the turn");
    });
  }

  /**
   * The Cabinets tool on a wall that has a run changes that run, which then starts where the wall was clicked. One Undo
   * takes the whole change back.
   */
  function changeRunWithTool():Void {
    final before = bim.building().accepted;
    suite.narrate("Activate the Cabinets tool to adjust the existing run directly from the floor plan toolbar.");
    bim.chooseTool("Model", CABINETS_TOOL);
    bim.eachSize("cabinets tool", at -> {
      bim.checkReached(TOOL_COUNT, AccessibilityRole.TextField, at);
      UsabilitySuite.checkField(editor, TOOL_COUNT, "3", at);
      bim.checkReached(TOOL_SIDE, AccessibilityRole.ComboBox, at);
      bim.checkReached("Done", AccessibilityRole.Button, at);
    });

    suite.narrate("Request six cabinets on the wall to confirm the tool refuses counts that exceed available length.");
    editor.replaceText(TOOL_COUNT, "6");
    bim.clickPlan(1000.0, 0.0);
    final reason = bim.building().message;
    UsabilitySuite.check(reason == "This wall has room for 5 cabinets, not 6", 'too many are refused, got "$reason"');
    UsabilitySuite.check(bim.building().accepted == before, "refused cabinets change nothing");
    suite.stepAtEverySize("too many cabinets for the wall");

    suite.narrate("Change the tool to two cabinets on the negative side and click the wall to replace the run.");
    editor.replaceText(TOOL_COUNT, "2");
    bim.pick(TOOL_SIDE, "Negative side");
    bim.clickPlan(1000.0, 0.0);
    bim.checkAccepted("two cabinets on the other side");
    checkRun(2, 1000, false, "after a click with the tool");
    bim.eachSize("run changed with the tool", at -> checkRunShown("2", "1000", "negative", at));

    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(bim.building().accepted == before, "one Undo takes back the place, the number and the side");
      checkRun(3, 800, true, "after undoing the tool's change");
      editor.click("Redo", AccessibilityRole.Button);
      checkRun(2, 1000, false, "after redoing the tool's change");
      editor.click("Undo", AccessibilityRole.Button);
    });
    editor.click("Done", AccessibilityRole.Button);
    UsabilitySuite.check(bim.building().tool == "Select", "Done puts the tool away");
  }

  /** A new wall takes cabinets with one click, which selects it. Undo empties it again, and Redo refills it. */
  function placeRunOnNewWall():Void {
    final start = bim.building().accepted;
    final y = 1200.0;
    suite.narrate("Draw a second wall parallel to the first and populate it with three cabinets on the positive side.");
    bim.chooseTool("Model", WALL_TOOL);
    bim.dragPlan(0.0, y, 3000.0, y);
    bim.checkAccepted("a second wall");
    final walls = bim.level().walls;
    UsabilitySuite.check(walls.length == 2, 'the drag draws one wall, got ${walls.length} walls');
    final bare = bim.building().accepted;
    final wall = walls[1].id;

    bim.chooseTool("Model", CABINETS_TOOL);
    editor.replaceText(TOOL_COUNT, "3");
    bim.pick(TOOL_SIDE, "Positive side");
    bim.clickPlan(1500.0, y);
    bim.checkAccepted("cabinets on the new wall");
    checkPlaced(wall, 3, "after the click");
    UsabilitySuite.check(bim.building().currentScene().selectedId == "hxon:" + wall, "the click selects the wall");
    bim.eachSize("run on a new wall", at -> {
      UsabilitySuite.checkField(editor, COUNT, "3", at);
      bim.checkReached(TOOL_COUNT, AccessibilityRole.TextField, at);
    });

    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(bim.building().accepted == bare, "Undo takes the cabinets off the wall");
      checkPlaced(wall, 0, "after Undo");
      suite.stepAtEverySize("undone cabinets");
      editor.click("Redo", AccessibilityRole.Button);
      checkPlaced(wall, 3, "after Redo");
      suite.stepAtEverySize("redone cabinets");

      // The schedules are read on the kitchen as it was.
      editor.click("Undo", AccessibilityRole.Button);
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(bim.building().accepted == start, "Undo leads back to the building with one wall");
    });
    bim.chooseTool("Model", "Select and edit elements");
    editor.clickNode(editor.requireRow(WALL));
  }

  /** The schedules open in place of the plan: the wall's material, and no rooms or doors, since there are none. */
  function readSchedules():Void {
    suite.narrate("Open schedules and quantities from the Views tab to inspect material quantities for the kitchen.");
    editor.click("Show Views tools", AccessibilityRole.Button);
    editor.click("Inspect schedules and quantities", AccessibilityRole.Button);
    UsabilitySuite.check(editor.shows("Material quantities"), "the quantities open on the building's materials");
    bim.eachSize("material quantities", at -> {
      for (list in ["Schedule", "storeys", "types", "assemblies", "materials"])
        bim.checkReached(list, AccessibilityRole.ComboBox, at);
      bim.checkReached("Back to plan", AccessibilityRole.Button, at);
    });

    for (schedule in [
      {
        option: "Custom rooms",
        empty: "No rooms in this building yet.",
        cue: "Check the rooms schedule to confirm it cleanly reports when no rooms exist."
      },
      {
        option: "Custom doors",
        empty: "No doors match this storey.",
        cue: "Check the doors schedule to confirm it reports no doors on this wall-only model."
      }
    ]) {
      suite.narrate(schedule.cue);
      UsabilitySuite.choose(editor, "Schedule", schedule.option);
      bim.eachSize(schedule.option, at -> bim.checkReached(schedule.empty, AccessibilityRole.Text, at));
    }
    suite.narrate("Return to the floor plan using the Back to plan button.");
    editor.clickNode(editor.reveal("Back to plan", AccessibilityRole.Button));
    UsabilitySuite.check(editor.visible(BimPlanDriver.PLAN, AccessibilityRole.Image),
      "the schedules lead back to the plan");
    suite.stepAtEverySize("back to the plan");
  }

  /**
   * The Cabinets schedule offers 3D CNC preview & verification right beside CSV export: clicking it creates and
   * selects a millwork stock simulation backed by a durable `"millwork://sheet/1"` source, exposes sheet switching in
   * the Inspector, and cleanly survives Undo and Redo at both window sizes.
   */
  function previewMillworkCnc():Void {
    suite.narrate("Open the Custom cabinets schedule to find the 3D CNC preview and verification button.");
    bim.showTools("Views");
    editor.click("Inspect schedules and quantities", AccessibilityRole.Button);
    UsabilitySuite.choose(editor, "Schedule", "Custom cabinets");
    bim.eachSize("cabinets schedule", at -> {
      bim.checkReached(PREVIEW_CNC, AccessibilityRole.Button, at);
      UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, PREVIEW_CNC),
        '"$PREVIEW_CNC" is enabled in Custom cabinets' + at);
    });

    final nesting = BuildingMillwork.analyze(bim.building().plan).nesting;
    final sheetCount = nesting == null ? 0 : nesting.sheets.length;
    UsabilitySuite.check(sheetCount >= 1, 'the kitchen produces at least 1 nested millwork sheet, got $sheetCount');

    suite.narrate("Launch Preview and Verify 3D CNC to inspect the nested millwork sheet stock simulation.");
    editor.clickNode(editor.reveal(PREVIEW_CNC, AccessibilityRole.Button));
    editor.waitFor("3D millwork CNC preview to finish", _ -> {
      while (suite.events.poll()) {}
      final selected = editor.app.scene.object(editor.app.scene.selectedId);
      return selected != null && selected.kind == StockSimulationKind.KIND;
    }, 60.0);

    final stockId = editor.app.scene.selectedId;
    final stock = editor.app.scene.object(stockId);
    UsabilitySuite.check(stock != null && stock.kind == StockSimulationKind.KIND,
      'clicking "$PREVIEW_CNC" selects a new stock simulation object, got "$stockId"');
    final source = stock == null ? null : StockSimulationKind.sourceOf(stock.extensions);
    UsabilitySuite.check(source == CabinetryCncExtension.sheetUri(1),
      'millwork stock preview uses durable sheet 1 URI, got "$source"');
    UsabilitySuite.check(stock != null && stock.width > 1.0 && stock.height > 0.5 && stock.depth > 0.005,
      'millwork stock preview has realistic sheet bounds, got '
      + (stock == null ? "null" : '${stock.width}x${stock.height}x${stock.depth}m'));
    final firstSession = StockSimulationRenderContributor.sessionFor(editor.app.scene, stockId);
    UsabilitySuite.check(firstSession.moveCount() > 0, "millwork stock simulation has CNC moves");

    bim.eachSize("millwork CNC stock preview", at -> {
      bim.checkReached(PREVIEW_CNC, AccessibilityRole.Button, at);
      UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, PREVIEW_CNC),
        '"$PREVIEW_CNC" re-enables once verification finishes' + at);
      bim.checkReached("Millwork sheet", AccessibilityRole.TextField, at);
      UsabilitySuite.checkField(editor, "Millwork sheet", "1", at);
      bim.checkReached("Moves cut", AccessibilityRole.TextField, at);
      bim.checkReached("Colour by", AccessibilityRole.ComboBox, at);
    });

    if (sheetCount >= 2) {
      suite.narrate("Switch the Millwork sheet field to sheet 2 to verify its nested CNC moves and bounds.");
      UsabilitySuite.commit(editor, "Millwork sheet", "2");
      final switched = editor.app.scene.object(stockId);
      final switchedSource = switched == null ? null : StockSimulationKind.sourceOf(switched.extensions);
      UsabilitySuite.check(switchedSource == CabinetryCncExtension.sheetUri(2),
        'switching Millwork sheet to 2 updates source URI, got "$switchedSource"');
      UsabilitySuite.check(switched != null && switched.width > 1.0,
        "sheet 2 keeps realistic millwork sheet bounds");
      bim.eachSize("millwork CNC sheet 2", at -> {
        bim.checkReached("Millwork sheet", AccessibilityRole.TextField, at);
        UsabilitySuite.checkField(editor, "Millwork sheet", "2", at);
        bim.checkReached("Moves cut", AccessibilityRole.TextField, at);
      });
    }

    suite.qaCheck(() -> {
      if (sheetCount >= 2) {
        // Undo sheet switch back to sheet 1 before testing Undo/Redo of the simulation object itself.
        editor.click("Undo", AccessibilityRole.Button);
        final backToOne = editor.app.scene.object(stockId);
        final backSource = backToOne == null ? null : StockSimulationKind.sourceOf(backToOne.extensions);
        UsabilitySuite.check(backSource == CabinetryCncExtension.sheetUri(1),
          'Undo restores sheet 1 before removing preview, got "$backSource"');
      }

      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(editor.app.scene.object(stockId) == null,
        "Undo removes the millwork stock simulation object");
      suite.stepAtEverySize("undone millwork CNC preview");

      editor.click("Redo", AccessibilityRole.Button);
      final redone = editor.app.scene.object(stockId);
      UsabilitySuite.check(redone != null && redone.kind == StockSimulationKind.KIND,
        "Redo restores the millwork stock simulation object");
      final redoneSource = redone == null ? null : StockSimulationKind.sourceOf(redone.extensions);
      UsabilitySuite.check(redoneSource == CabinetryCncExtension.sheetUri(1),
        'Redo preserves durable sheet 1 URI, got "$redoneSource"');
      UsabilitySuite.check(redone != null && redone.width > 1.0,
        "Redo preserves realistic millwork sheet bounds");
      final rebuilt = StockSimulationRenderContributor.sessionFor(editor.app.scene, stockId);
      UsabilitySuite.check(rebuilt.moveCount() > 0 && rebuilt.width > 1.0,
        'Redo rebuilds the durable millwork session cleanly (${rebuilt.moveCount()} moves, ${rebuilt.width}m wide)');
      bim.eachSize("redone millwork CNC preview", at -> {
        bim.checkReached("Millwork sheet", AccessibilityRole.TextField, at);
        bim.checkReached("Moves cut", AccessibilityRole.TextField, at);
      });
    });
  }

  // Helpers

  /** How the Hierarchy shows the group of a cabinet's panels: its number in the run, and how many there are. */
  static function cabinetRow(number:Int):String return 'Cabinet $number ($PANELS_EACH)';

  /** The Inspector has the run under its own heading, with these values, all open to edits. */
  function checkRunShown(count:String, along:String, side:String, at:String):Void {
    bim.checkReached(RUN, AccessibilityRole.Button, at);
    for (entry in [{label: ALONG, value: along}, {label: COUNT, value: count}]) {
      final field = editor.reveal(entry.label, AccessibilityRole.TextField);
      UsabilitySuite.check(UiDriver.isEnabled(field), '"${entry.label}" can be edited' + at);
      UsabilitySuite.checkField(editor, entry.label, entry.value, at);
    }
    final shown = bim.choice(SIDE);
    UsabilitySuite.check(shown == side, 'the run is on the $side side' + at + ', got "$shown"');
  }

  /** The building has the run, and the model a full set of panels for each of its cabinets. */
  function checkRun(count:Int, along:Int, positive:Bool, when:String):Void {
    final run = cabinetRun();
    UsabilitySuite.check(run.count == count && run.along == along && run.positiveSide == positive,
      'the run has $count cabinets from $along mm $when, got ${run.count} from ${run.along} mm');
    final panels =
      [for (item in bim.building().currentScene().sceneItems()) if (item.id.startsWith(PANELS)) item.id].length;
    UsabilitySuite.check(panels == count * PANELS_EACH, 'the model shows $count cabinets $when, got $panels panels');
  }

  /** The wall `id` has a run of `count` cabinets, or none, and the model a full set of panels for each. */
  function checkPlaced(id:String, count:Int, when:String):Void {
    final wall = bim.level().walls.find(w -> w.id == id);
    final found = wall?.cabinetRun?.count ?? 0;
    UsabilitySuite.check(found == count, 'the wall has $count cabinets $when, got $found');
    final start = 'hxon:$id:derived:';
    final panels = [for (item in bim.building().currentScene().sceneItems())
      if (item.id.startsWith(start) && item.id.contains("/cabinet/")) item.id].length;
    UsabilitySuite.check(panels == count * PANELS_EACH, 'the model shows $count cabinets $when, got $panels panels');
  }

  function cabinetRun():CabinetRun {
    for (level in bim.building().plan.levels) {
      for (wall in level.walls) {
        final run = wall.cabinetRun;
        if (run != null) return run;
      }
    }
    throw "The kitchen has no cabinets";
  }
}
