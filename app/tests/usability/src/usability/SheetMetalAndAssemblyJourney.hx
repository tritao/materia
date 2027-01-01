package usability;

import app.viewport.EditorPerspectiveViewport;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.tooling.ToolingBlock;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.project.SceneArtifact;
import materia.project.presentation.Presentations;

/**
 * A folded sheet-metal part from its sketch to its flat pattern, and an assembly from its views to its service
 * procedure. The forms of a wall's layers and of a stock sheet follow, which are filled in from the keyboard. Every step
 * is audited in a desktop window and in two narrow ones, and the main ones again in the dark theme.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
@:access(app.viewport.EditorPerspectiveViewport)
class SheetMetalAndAssemblyJourney {
  /** The first size is the one each step leaves the window at. */
  static final WINDOWS = [[1600.0, 1000.0], [1024.0, 720.0], [900.0, 720.0]];
  static inline final GRADE = "Sheet grade";
  static inline final THICKNESS = "Thickness (mm)";
  static inline final K_FACTOR = "ANSI K factor override (blank uses sheet grade)";
  static inline final LENGTH = "Flange straight length (mm)";
  static inline final ANGLE = "Signed bend angle (deg)";
  static inline final RADIUS = "Inner radius (mm)";
  static inline final FLAT = "Flat pattern";
  static inline final CREATE_BASE = "Create sheet base";
  static inline final CREATE_FLANGE = "Create edge flange";
  static inline final PROCEDURE = "Cover service";

  function new(final suite:UsabilitySuite, final editor:UiDriver) {}

  public static function run(suite:UsabilitySuite):Void {
    foldSheet(suite);
    suite.closeEditor();
    presentAssembly(suite);
    suite.closeEditor();
    layerWall(suite);
    suite.closeEditor();
    measureStock(suite);
  }

  static function foldSheet(suite:UsabilitySuite):Void {
    final journey = SheetMetalAndAssemblyJourney(suite,
      suite.launch(UiHostContext.detached(suite.fonts, suite.events)));
    journey.startProfile();
    journey.createBase();
    journey.createFlange();
    journey.lookAtFlatPattern();
    journey.undoFlange();
    journey.lookInTheDark("sheet metal");
  }

  static function presentAssembly(suite:UsabilitySuite):Void {
    final journey = openAssembly(suite);
    journey.moveJoint();
    journey.explode();
    journey.followProcedure();
    journey.lookInTheDark("assembly");
  }

  static function layerWall(suite:UsabilitySuite):Void {
    final journey = SheetMetalAndAssemblyJourney(suite,
      BimPlanDriver.openExample(suite, UsabilitySuite.BUILDING));
    journey.editWallLayers();
    journey.lookInTheDark("wall layers");
  }

  static function measureStock(suite:UsabilitySuite):Void {
    final journey = openAssembly(suite, true);
    journey.registerSheet();
    journey.lookInTheDark("cutting plan");
  }

  // Sheet metal

  function startProfile():Void {
    suite.narrate("Create a CAD part, sketch a closed rectangle, and apply it to open the sheet metal form.");
    UsabilitySuite.addEmptyCadPart(editor);
    press("Create sketch");
    editor.click("Inspector", AccessibilityRole.Tab);
    press("Add rectangle");
    press("Apply sketch");
    audit("sheet form");
  }

  /** The form refuses a sheet without a grade, and says so; one with a grade needs no K factor. */
  function createBase():Void {
    suite.narrate("Try creating a sheet base without a material grade to confirm the inline validation error.");
    press(CREATE_BASE);
    check(editor.shows("Could not create sheet base: Choose a material identity"),
      "a sheet without a grade says what is missing");
    check(UsabilitySuite.comboValue(editor, GRADE) == "Choose a sheet grade",
      "the list does not show a grade nobody chose");
    audit("sheet refused");

    suite.narrate("Choose Mild steel sheet at 3 millimeters thickness so its default K factor applies automatically.");
    UsabilitySuite.choose(editor, GRADE, "Mild steel sheet");
    editor.replaceText(THICKNESS, "3");
    check(editor.fieldValue(K_FACTOR) == "", "the grade brings its own K factor");
    press(CREATE_BASE);
    check(!editor.shows("Could not create sheet base"), "the refusal is gone once the sheet is made");
    checkBends(0, "a flat sheet");
    checkExports("the sheet base");
    audit("sheet base");
  }

  /** The flange is bent from a side of the sheet, picked in the 3D view. */
  function createFlange():Void {
    suite.narrate("Reset the camera and pick a vertical side face of the sheet to bend an edge flange from.");
    check(editor.find(CREATE_FLANGE, AccessibilityRole.Button) == null, "a flange waits for a side to bend it from");
    clickSheetSide();
    final picked = [for (label in editor.labels(AccessibilityRole.Text)) if (label.startsWith("Selected ")) label];
    check(editor.shows("Selected face "), "the Inspector names the picked side, got " + picked.join(" | "));
    audit("sheet side picked");

    suite.narrate("Enter a non-numeric flange length to verify the form refuses invalid input clearly.");
    editor.replaceText(LENGTH, "forty");
    press(CREATE_FLANGE);
    check(editor.shows("Flange length requires a finite number"), "a length that is no number is refused by name");
    checkBends(0, "a refused flange");
    audit("flange refused");

    suite.narrate("Now set a 25 millimeter, 90 degree flange with a 3 millimeter inner radius and create it.");
    editor.replaceText(LENGTH, "25");
    editor.replaceText(ANGLE, "90");
    editor.replaceText(RADIUS, "3");
    press(CREATE_FLANGE);
    checkBends(1, "the flange");
    check(!editor.shows("Could not create sheet flange"), "the refusal is gone once the flange is made");
    checkExports("the flange");
    audit("flange");
  }

  /** The flat pattern replaces the folded part and takes no flange, and the same box folds it again. */
  function lookAtFlatPattern():Void {
    suite.narrate("Toggle Flat pattern to unfold the part into its fabrication layout with bends listed.");
    press(FLAT, AccessibilityRole.Checkbox);
    check(editor.isOn(FLAT, AccessibilityRole.Checkbox), "the part is shown flat");
    checkBends(1, "the flat pattern");
    checkExports("the flat pattern");
    check(editor.find(CREATE_FLANGE, AccessibilityRole.Button) == null, "a flat pattern takes no flange");
    audit("flat pattern");
    press(FLAT, AccessibilityRole.Checkbox);
    check(!editor.isOn(FLAT, AccessibilityRole.Checkbox), "the part is folded again");
    checkBends(1, "the folded part");
  }

  function undoFlange():Void {
    final flanged = sheetSteps();
    suite.narrate("Undo removes the edge flange cleanly while keeping the base sheet intact.");
    editor.click("Undo", AccessibilityRole.Button);
    check(sheetSteps() == flanged - 1, "one Undo takes the flange back");
    checkBends(0, "the part without its flange");
    audit("flange undone");
    suite.narrate("Redo bends the edge flange back into place with the full bend count restored.");
    editor.click("Redo", AccessibilityRole.Button);
    check(sheetSteps() == flanged, "Redo bends it again");
    checkBends(1, "the part with its flange again");
    audit("flange redone");
  }

  /** The features in use that the Hierarchy lists under the part; it keeps one that was undone as inactive. */
  function sheetSteps():Int return [for (row in editor.hierarchyRows())
    if (row.startsWith("Feature ") && !row.contains("Inactive")) row].length;

  function checkBends(expected:Int, at:String):Void {
    final bends = [for (label in editor.labels(AccessibilityRole.Text)) for (line in label.split("\n"))
      if ((line.startsWith("B") && (line.splitOnce(" · up · ")?.before ?? "") != "")
      || (line.splitOnce(" · down · ")?.before ?? "") != "") line];
    check(bends.length == expected, '$at lists $expected bends, got ${bends.length}: ' + bends.join(" | "));
  }

  /** The exports are offered for a sheet. Without a window there is no file dialog, which keeps them off. */
  function checkExports(at:String):Void {
    final chooser = editor.app.files != null;
    for (name in ["Export flat DXF", "Export flat SVG"])
      check(UsabilitySuite.isEnabledAfterReveal(editor, name) == chooser, '"$name" follows the file dialog for $at');
  }

  /** Clicks the middle of the sheet's side that most faces the camera. */
  function clickSheetSide():Void {
    final view:EditorPerspectiveViewport = editor.app.perspectiveViewport ?? throw "The editor has no 3D view";
    // The sketch turned the view to look straight down, which shows no side. A reset before it has turned is lost.
    editor.settleCamera();
    editor.click("Reset perspective view", AccessibilityRole.Button);
    editor.click("Frame", AccessibilityRole.Button);
    editor.settleCamera();
    final feature =
      materia.cad.ui.CadFeatureEditing.selectedSheetFeature(materia.cad.ui.SceneCadAdapter.of(editor.app.scene))
      ?? throw "No sheet is selected";
    final graph = feature.sheet();
    final box = graph.evaluate(graph.folded()).bounds();
    final shown = editor.require(UiDriver.MODEL_VIEW, AccessibilityRole.Image).viewportBounds();
    final ray = view.camera.screenRay(shown.width / 2, shown.height / 2, shown.width, shown.height);
    final acrossX = Math.abs(ray.directionX) > Math.abs(ray.directionY);
    final x = if (acrossX)(if (ray.directionX < 0) box.maxX else box.minX) else (box.minX + box.maxX) / 2;
    final y = if (acrossX)(box.minY + box.maxY) / 2 else if (ray.directionY < 0) box.maxY else box.minY;
    // The scene is in metres.
    final at = view.camera.project(x / 1000, y / 1000, (box.minZ + box.maxZ) / 2000, shown.width, shown.height)
      ?? throw "The sheet is behind the view";
    editor.clock += UiDriver.CLICK_SPACING;
    editor.press({x: shown.x + at.x, y: shown.y + at.y}, 0, 0.0);
    editor.settle();
  }

  // Assembly

  /**
   * Opens a base with a cover on a slide, which has two views, an explode offset and a service procedure. With `stock`
   * a cutting plan is beside it.
   */
  static function openAssembly(suite:UsabilitySuite, stock:Bool = false):SheetMetalAndAssemblyJourney {
    final folder = suite.newFolder();
    final path = folder + "/guarded-base.mtrg";
    writeAssembly(path);
    if (stock) {
      std.fs.Files.writeText(path + ".sheet.json",
        UsabilitySuite.readRepository(UsabilitySuite.CUTTING_PLAN)).unwrap();
    }
    final editor = suite.launchDocument(folder, path);
    editor.waitFor("the assembly to open", _ -> editor.visible("Assembly view", AccessibilityRole.ComboBox));
    return SheetMetalAndAssemblyJourney(suite, editor);
  }

  static function writeAssembly(path:String):Void {
    final machine = MachineAssembly();
    machine.addComponent("base", ToolingBlock.fromBox({x: 0, y: 0, z: 0, width: 80, depth: 60, height: 20}, "steel"));
    machine.addComponent("cover", ToolingBlock.fromBox({x: 0, y: 0, z: 0, width: 40, depth: 60, height: 10}, "steel"));
    machine.addMemberConnector("base", "guide", AssemblyFrames.translation(0, 0, 20));
    machine.addMateOnAxis("slide", "prismatic", "base", "guide", "cover", "mount", {
      axis: AssemblyVector(1, 0, 0),
      value: 0,
      limits: {lower: 0, upper: 40, velocity: 100, effort: 500, acceleration: 1000}
    });
    final scene = AssemblyPreview.scene(machine, "guarded-base");
    final definition = scene.assemblyDefinition ?? throw "The scene has no assembly";
    final assembled = Presentations.assembled(definition);
    final cover:PartSelector = {occurrence: "cover", subtree: false};
    final inside = PresentationView("inside", "See inside", assembled.views[0].camera,
      [{select: cover, mode: Transparent}], [], 0, Generated("usability"));
    final presentation:AssemblyPresentation = {
      schemaVersion: assembled.schemaVersion,
      definition: assembled.definition,
      defaultView: assembled.defaultView,
      views: assembled.views.concat([inside]),
      explode: [{select: cover, direction: AssemblyVector(0, 0, 1), distance: 50, stage: 1}],
      procedures: [coverService(cover)]
    };
    std.fs.Files.write(path, SceneArtifact.encode({
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: definition,
      assemblyState: scene.assemblyState,
      machineMotion: scene.machineMotion,
      project: scene.project,
      presentation: presentation
    })).unwrap();
  }

  /** The cover slides open on its joint, and then lifts off. */
  static function coverService(cover:PartSelector):Procedure return {
    id: "service",
    label: PROCEDURE,
    kind: Service,
    start: Assembled,
    source: Generated("usability"),
    steps: [
      {
        id: "open",
        title: "Open the cover",
        instruction: "Slide the cover along its guide until it stops.",
        highlight: [cover],
        action: SetJoints([{joint: "slide", value: 40}])
      },
      {
        id: "remove",
        title: "Remove the cover",
        instruction: "Lift the cover straight up, clear of the guide.",
        view: "inside",
        highlight: [cover],
        action: Remove(cover, {
          path: [AssemblyVector(0, 0, 0), AssemblyVector(0, 0, 50)],
          evidence: Illustrative
        })
      }
    ]
  };

  /** The joint moves from the Machine panel and Undo returns it, and the Inspector of its part names it. */
  function moveJoint():Void {
    suite.narrate("Open a guarded base assembly with a sliding cover, saved views, and a service procedure.");
    audit("assembly");
    suite.narrate("Type 15 millimeters for the slide joint and apply it to move the cover along its guide.");
    final position = "slide position (mm)";
    editor.replaceText("Slide target (mm)", "15");
    press("Apply Slide");
    check(editor.fieldValue("Slide target (mm)") == "15", "the typed position is kept");
    check(editor.visible("Slide · 15 mm", AccessibilityRole.Text), "the panel shows the joint's position");
    check(editor.find(position, AccessibilityRole.Slider) != null, "the joint has a slider of its own");
    audit("joint moved");
    editor.click("Undo", AccessibilityRole.Button);
    check(!editor.shows(" · 15 mm"), "Undo takes the joint back");
  }

  /** The views, the explode slider and Reset each show at once what they did. */
  function explode():Void {
    suite.narrate("Switch to the See inside view to make the cover transparent and inspect the mount.");
    UsabilitySuite.choose(editor, "Assembly view", "See inside");
    check(UsabilitySuite.comboValue(editor, "Assembly view") == "See inside", "the chosen view is named");
    audit("inside view");
    suite.narrate("Open Explode and procedures, then drag the explode slider all the way to 100 percent.");
    press("Explode & procedures");
    check(editor.visible("Explode · 0%", AccessibilityRole.Text), "the assembly starts together");
    editor.clickNode(editor.reveal("Explode", AccessibilityRole.Slider));
    check(editor.visible("Explode · 50%", AccessibilityRole.Text), "a click in the middle explodes it half way");
    editor.pressKey(UiKey.End);
    check(editor.visible("Explode · 100%", AccessibilityRole.Text), "End explodes it fully");
    audit("exploded");
    suite.narrate("Fold the controls away and confirm the header still reports that the assembly is exploded.");
    press("Hide controls");
    check(editor.visible("Exploded 100%", AccessibilityRole.Text), "folded controls say that it is still exploded");
    audit("exploded, controls folded");
    press("Reset view");
    check(!editor.shows("Exploded") && UsabilitySuite.comboValue(editor, "Assembly view") == "Assembled",
      "Reset puts it together in its first view");
  }

  /** The procedure is followed to its end and started again, and each step says what to do. */
  function followProcedure():Void {
    suite.narrate("Select the Cover service procedure to step through opening the cover from step one.");
    press("Explode & procedures");
    UsabilitySuite.choose(editor, "Procedure", PROCEDURE);
    editor.reveal("1 / 2 · Open the cover", AccessibilityRole.Text);
    check(!UsabilitySuite.isEnabledAfterReveal(editor, "Previous"), "nothing comes before the first step");
    audit("first step");
    suite.narrate("Advance to step two to see the cover lift path and its illustrative evidence badge.");
    press("Next");
    editor.waitFor("the second step", _ -> editor.find("2 / 2 · Remove the cover", AccessibilityRole.Text) != null);
    check(editor.find("Illustrative", AccessibilityRole.Text) != null,
      "the step says how far its movement was checked");
    audit("second step");
    suite.narrate("Finish the procedure to mark it complete, then rewind back to the first step.");
    press("Next");
    editor.waitFor("the end", _ -> editor.find("Procedure complete", AccessibilityRole.Text) != null);
    check(!UsabilitySuite.isEnabledAfterReveal(editor, "Next"), "nothing comes after the last step");
    audit("procedure complete");
    press("Previous");
    editor.waitFor("the step before", _ -> editor.find("2 / 2 · Remove the cover", AccessibilityRole.Text) != null);
    press("Restart");
    editor.reveal("1 / 2 · Open the cover", AccessibilityRole.Text);
  }

  // Forms

  /** A wall assembly is made and changed from the keyboard, and a refused thickness says which ones are taken. */
  function editWallLayers():Void {
    suite.narrate("Open a building model, add a wall assembly, and test a fractional thickness to see it rejected.");
    editor.click("Assemblies", AccessibilityRole.Button);
    press("New assembly");
    editor.replaceText("Assembly name", "Garden wall");
    editor.replaceText("Layer name", "Brick");
    editor.replaceText("Thickness in millimetres", "102.5");
    editor.pressKey(UiKey.Enter);
    check(editor.shows("Enter the thickness in whole millimetres, above 0."), "a part of a millimetre is refused");
    audit("wall layer refused");
    suite.narrate("Enter 100 whole millimeters and press Enter to save the brick Garden wall layer.");
    editor.replaceText("Thickness in millimetres", "100");
    editor.pressKey(UiKey.Enter);
    check(editor.visible("1. Brick · 100 mm", AccessibilityRole.Text), "Enter creates the assembly");
    audit("wall assembly");

    press("Edit Brick");
    editor.replaceText("Layer name", "Stone");
    editor.pressKey(UiKey.Escape);
    check(editor.visible("1. Brick · 100 mm", AccessibilityRole.Text), "Escape leaves the layer as it was");
    editor.click("Undo", AccessibilityRole.Button);
    check(!editor.shows("Brick"), "one Undo takes the assembly back");
  }

  /** The plan's own history is told from the document's, and Escape leaves its form without a sheet. */
  function registerSheet():Void {
    suite.narrate("Open the assembly with an attached cutting plan to inspect its dedicated operation history.");
    editor.click("Inspector", AccessibilityRole.Tab);
    editor.reveal("Undo in the cutting plan", AccessibilityRole.Button);
    audit("cutting plan");
    suite.narrate("Expand cutting operations, open Register sheet, and enter a measured 2438 millimeter width.");
    press("Show operations");
    press("Register sheet…");
    editor.replaceText("Measured width (mm)", "2438");
    audit("sheet measured");
    suite.narrate("Cancel once with Escape, then reopen and press Enter to register the sheet and undo it.");
    editor.pressKey(UiKey.Escape);
    check(editor.find("Measured width (mm)", AccessibilityRole.TextField) == null, "Escape closes the form");
    check(editor.find("Undo in the cutting plan", AccessibilityRole.Button) != null, "Escape registers nothing");
    press("Register sheet…");
    editor.replaceText("Measured width (mm)", "2438");
    editor.pressKey(UiKey.Enter);
    check(editor.shows("Registered sheet-"), "Enter registers the measured sheet");
    editor.pressKey(UiKey.Z, UiModifier.Control);
    audit("sheet registered");
  }

  // Shared

  function press(name:String, role:AccessibilityRole = AccessibilityRole.Button):Void
    _ = editor.clickNode(editor.reveal(name, role));

  /** The same screen in the opposite theme, and back in the starting one. */
  function lookInTheDark(name:String):Void {
    final initial = editor.app.appearance.dark;
    final flip = () -> {
      UsabilitySuite.runFromPalette(editor, "editor.toggle-dark-theme");
      check(editor.app.appearance.dark != initial, "the command toggles the theme");
      audit(name + (initial ? ", light" : ", dark"));
      UsabilitySuite.runFromPalette(editor, "editor.toggle-dark-theme");
      check(editor.app.appearance.dark == initial, "the command restores the theme");
    };
    if (suite.isRecordingVideo()) suite.withVideoPaused(flip) else flip();
  }

  function audit(name:String):Void {
    for (i in 0...WINDOWS.length) {
      final size = WINDOWS[i];
      if (i == 0) suite.step(name + UsabilitySuite.resizePart(editor, size))
      else suite.withVideoPaused(() -> suite.step(name + UsabilitySuite.resizePart(editor, size)));
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, WINDOWS[0]));
  }

  static function check(value:Bool, message:String):Void UsabilitySuite.check(value, message);
}
