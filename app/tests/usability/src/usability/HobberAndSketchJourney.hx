package usability;

import app.viewport.EditorPerspectiveViewport;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.tooling.ToolingBlock;
import materia.project.SceneArtifact;

/**
 * The scenarios of a gear hobber, the constraints of a sketch, the repair of a part's lost references, and the view of
 * a new sheet turning to show the sides a flange starts from. Every screen is audited in a desktop window and in two
 * narrow ones, and the main ones again in the dark theme.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
@:access(app.viewport.EditorPerspectiveViewport)
class HobberAndSketchJourney {
  /** The first size is the one each step leaves the window at. */
  static final WINDOWS = [[1600.0, 1000.0], [1024.0, 720.0], [900.0, 720.0]];
  /** Here the 3D view has no room for the scenarios side by side. */
  static final NARROWEST = [700.0, 720.0];
  static final SCENARIOS = ["Idle / doors", "Cutting", "Load / cut / unload"];
  static inline final LOCKED = "Locked until the open dialog or file operation finishes";
  static inline final REACH = "distance Reach";
  static inline final CREATE_FLANGE = "Create edge flange";

  function new(final suite:UsabilitySuite, final editor:UiDriver) {}

  public static function run(suite:UsabilitySuite):Void {
    chooseScenario(suite);
    suite.closeEditor();
    constrainSketch(suite);
    suite.closeEditor();
    repairReference(suite);
    suite.closeEditor();
    turnToSheet(suite);
  }

  static function chooseScenario(suite:UsabilitySuite):Void {
    final folder = suite.newFolder();
    final path = folder + "/hobber.mtrg";
    writeHobber(path);
    final editor = suite.launchDocument(folder, path);
    editor.waitFor("the hobber to open", _ -> editor.find("Scenario", AccessibilityRole.Text) != null);
    final journey = HobberAndSketchJourney(suite, editor);
    journey.chooseByPointer();
    journey.chooseFromList();
    journey.lockScenario();
  }

  static function constrainSketch(suite:UsabilitySuite):Void {
    final journey = HobberAndSketchJourney(suite, suite.launchPart(UsabilitySuite.PARTS + "lug.part.hxon"));
    journey.editor.openSketch();
    journey.refuseConstraints();
    journey.editDimension();
    journey.leaveSketch();
  }

  static function repairReference(suite:UsabilitySuite):Void {
    final journey = HobberAndSketchJourney(suite, suite.launchPart(UsabilitySuite.PARTS + "tube-elbow.part.hxon",
      source -> source.replace("hxon-b1:side", "hxon-dead:side")));
    journey.startRepair();
  }

  static function turnToSheet(suite:UsabilitySuite):Void {
    final journey = HobberAndSketchJourney(suite,
      suite.launch(UiHostContext.detached(suite.fonts, suite.events)));
    journey.createSheet();
    journey.bendVisibleSide();
    journey.keepChosenView();
  }

  // Hobber

  /** In a wide view the scenarios are buttons side by side, and the one in use is marked. */
  function chooseByPointer():Void {
    suite.narrate("Open the gear hobber assembly and review the scenario switcher in wide desktop layout.");
    checkScenario("Cutting", "the hobber opens with its authored scenario");
    everywhere("hobber");
    suite.narrate("Switch between Load, cut, unload and Idle with doors to verify the active scenario button.");
    editor.click("Scenario: Load / cut / unload", AccessibilityRole.Button);
    checkScenario("Load / cut / unload", "a click chooses the scenario");
    editor.click("Scenario: Idle / doors", AccessibilityRole.Button);
    checkScenario("Idle / doors", "another click chooses another");
  }

  /** In a narrow view they are a list, which Escape closes without a choice and Enter chooses from. */
  function chooseFromList():Void {
    suite.qaCheck(() -> {
      _ = UsabilitySuite.resizePart(editor, NARROWEST);
      check(UsabilitySuite.comboValue(editor, "Scenario") == "Idle / doors", "the list shows the scenario in use");
      editor.click("Scenario", AccessibilityRole.ComboBox);
      suite.step("scenario list");
      editor.pressKey(UiKey.Escape);
      check(!editor.visible("Load / cut / unload"), "Escape closes the list");
      check(UsabilitySuite.comboValue(editor, "Scenario") == "Idle / doors", "Escape keeps the scenario");
      editor.click("Scenario", AccessibilityRole.ComboBox);
      editor.pressKey(UiKey.Down);
      editor.pressKey(UiKey.Enter);
      check(UsabilitySuite.comboValue(editor, "Scenario") == "Cutting", "Down and Enter choose the next scenario");
      _ = UsabilitySuite.resizePart(editor, WINDOWS[0]);
      checkScenario("Cutting", "a wider view shows the same choice");
    });
  }

  /** While a dialog holds the document the scenario is locked, and the bar says why at any width. */
  function lockScenario():Void {
    suite.narrate("Move the X axis, save the pose, and open another file to trigger the unsaved changes dialog.");
    editor.replaceText("X target (mm)", "15");
    press("Apply X");
    press("Save current pose as initial");
    editor.openFile(suite.newFolder() + "/other.mtrg");
    check(editor.visible("Discard", AccessibilityRole.Button), "opening a file over a changed machine asks first, got "
      + editor.labels(AccessibilityRole.Button).join(" | "));
    for (name in SCENARIOS)
      check(!editor.enabled("Scenario: " + name, AccessibilityRole.Button), '"$name" waits for the answer');
    suite.qaCheck(() -> {
      for (size in WINDOWS) {
        final at = UsabilitySuite.resizePart(editor, size);
        check(editor.shows(LOCKED), "a locked scenario says why in sight" + at);
      }
      _ = UsabilitySuite.resizePart(editor, WINDOWS[0]);
    });
    suite.narrate("While the dialog is open, scenarios stay locked; dismiss it to choose Idle again.");
    editor.pressKey(UiKey.Escape);
    check(!editor.shows(LOCKED), "Escape closes the dialog and frees the scenario");
    editor.click("Scenario: Idle / doors", AccessibilityRole.Button);
    checkScenario("Idle / doors", "the scenario can be chosen again");
    everywhere("hobber idle");
  }

  function checkScenario(chosen:String, message:String):Void {
    for (name in SCENARIOS) {
      check(editor.isOn("Scenario: " + name, AccessibilityRole.Button) == (name == chosen),
        '$message: "$name" is ' + (name == chosen ? "marked" : "not marked"));
    }
  }

  /** Six cutting axes and a door of plain blocks, with what the scenarios need: a guard, a blank and its handling. */
  static function writeHobber(path:String):Void {
    final machine = MachineAssembly();
    function block(id:String, width:Float, depth:Float, height:Float):Void
      machine.addComponent(id, ToolingBlock.fromBox({x: 0, y: 0, z: 0, width: width, depth: depth, height: height},
        "steel"));
    block("base", 300, 300, 20);
    final axes = ["x", "y", "z", "a", "b", "c"];
    final parents = ["base", "x-part", "y-part", "z-part", "a-part", "base"];
    machine.addMemberConnector("base", "column", AssemblyFrames.translation(150, 0, 20));
    machine.addMemberConnector("base", "table", AssemblyFrames.translation(40, 150, 20));
    machine.addMemberConnector("base", "door", AssemblyFrames.translation(0, 280, 20));
    for (index => id in axes) {
      final part = id + "-part";
      final parent = parents[index];
      final turns = index >= 3;
      block(part, 30, 30, 20);
      if (index < 4) machine.addMemberConnector(part, "next", AssemblyFrames.translation(0, 0, 20));
      if (index == 4 || index == 3) machine.addMemberConnector(part, "spin", AssemblyFrames.translation(0, 0, 20));
      final from = if (index == 0) "column" else if (index == 5) "table" else "next";
      final limits:AssemblyJointLimits = turns ? {
        lower: -1e6,
        upper: 1e6,
        velocity: 100,
        effort: 500,
        acceleration: 1000
      }
        : {lower: -100, upper: 100, velocity: 100, effort: 500, acceleration: 1000};
      machine.addMateOnAxis(id, turns ? "revolute" : "prismatic", parent, from, part, "mount", {
        axis: AssemblyVector(index == 0 ? 1 : 0, index == 1 || index == 4 ? 1 : 0,
          index == 2 || index == 3 || index == 5 ? 1 : 0),
        value: 0,
        limits: limits
      });
      machine.setJointJerkLimit(id, 20000, "test fixture");
    }
    for (id in ["blank", "sleeve"]) {
      block(id, 30, 30, 20);
      machine.addMemberConnector("c-part", id, AssemblyFrames.translation(0, 0, id == "blank" ? 20 : 40));
      machine.addMate(id + "-seat", "fixed", "c-part", id, id, "mount");
    }
    block("door", 100, 5, 100);
    machine.addMateOnAxis("door-slide", "prismatic", "base", "door", "door", "mount", {
      axis: AssemblyVector(1, 0, 0),
      value: 0,
      limits: {lower: 0, upper: 100, velocity: 100, effort: 500, acceleration: 1000}
    });
    machine.setJointJerkLimit("door-slide", 20000, "test fixture");
    machine.addSwitch("door-closed", "door-slide", {lower: 0, upper: 1, velocity: null, effort: null});
    machine.addSwitch("door-open", "door-slide", {lower: 99, upper: 100, velocity: null, effort: null});
    final scene = AssemblyPreview.scene(machine, "usability-hobber");
    scene.machineMotion = {
      belts: [],
      hobbing: {
        module: 1,
        teeth: 40,
        width: 4,
        pressureAngle: 20 * Math.PI / 180,
        starts: 1,
        gashes: 10,
        outside: 32,
        length: 40,
        wall: 0.6,
        radialStep: 0.5,
        axialStep: 1,
        tolerance: 0.001,
        feed: 5,
        cuttingSpeed: 300,
        axes: axes,
        stock: "blank",
        controllerHz: 1000,
        cupLength: 40,
        cupEndThickness: 2,
        handling: {sleeve: "sleeve", outside: 30, wall: 1, length: 20, radialTravel: 0.1, retractX: 50},
        scenario: "cutting"
      },
      enclosureGuard: {
        doorJoint: "door-slide",
        closedSensor: "door-closed",
        openSensor: "door-open",
        spindleJoints: ["b", "c"],
        axisJoints: ["x", "y", "z", "a"],
        stroke: 0.1,
        setupSpeedLimit: 0.025,
        timeoutSeconds: 10,
        lockTravelSeconds: 0.05,
        linearStandstillTolerance: 1e-5,
        rotaryStandstillTolerance: 1e-4,
        standstillConfirmationSeconds: 0.25
      }
    };
    std.fs.Files.write(path, SceneArtifact.encode(scene)).unwrap();
  }

  // Sketch

  /** A refused constraint says why beside the drawing, whether or not the Sketch panel is in front. */
  function refuseConstraints():Void {
    suite.narrate("Open a part sketch to verify how constraint errors are explained right beside the canvas.");
    everywhere("sketch", UsabilitySuite.SKETCH_PANEL_REPEATS);
    suite.narrate("Try Parallel with nothing selected and with one line to see the guided error hints.");
    press("Parallel");
    check(hints().contains("Select something to constrain"),
      "the drawing says that nothing is selected, got " + hints().join(" | "));
    editor.clickSketch(-28.0, -20.0);
    press("Parallel");
    check(hints().contains("Select two or more lines to make parallel"),
      "the drawing says what Parallel needs, got " + hints().join(" | "));
    everywhere("constraint refused", UsabilitySuite.SKETCH_PANEL_REPEATS);

    suite.narrate("Apply a conflicting Vertical constraint to confirm the editor names the conflict and refuses it.");
    final constraints = editor.sketchConstraints();
    press("Vertical");
    check([for (hint in hints()) if (hint.startsWith("That conflicts with ")) hint].length == 1,
      "a constraint against another names it, got " + hints().join(" | "));
    check(editor.sketchConstraints().join("|") == constraints.join("|"), "a refused constraint is not added");
    everywhere("constraint conflict", UsabilitySuite.SKETCH_PANEL_REPEATS);
  }

  /** A driving dimension is typed over in the list. A refused value changes nothing, and Enter takes a good one. */
  function editDimension():Void {
    suite.narrate("Select the Reach driving dimension and enter a negative value to verify it is refused.");
    final row = "Reach · distance = 60";
    editor.clickNode(editor.reveal(row, AccessibilityRole.Button));
    editor.replaceText(REACH, "-3");
    editor.pressKey(UiKey.Enter);
    check(hints().length > 0 && editor.sketchConstraints().contains(row),
      "a length below nothing is refused and changes nothing");
    everywhere("dimension refused", UsabilitySuite.SKETCH_PANEL_REPEATS);

    suite.narrate("Cancel an edit with Escape first, then enter seventy-five millimeters and confirm with Enter.");
    editor.replaceText(REACH, "75");
    editor.pressKey(UiKey.Escape);
    check(editor.sketching() && editor.sketchConstraints().contains(row),
      "Escape leaves the length as it was, and keeps the sketch");
    if (editor.find(REACH, AccessibilityRole.TextField) == null)
      editor.clickNode(editor.reveal(row, AccessibilityRole.Button));
    editor.replaceText(REACH, "75");
    editor.pressKey(UiKey.Enter);
    check(editor.sketchConstraints().contains("Reach · distance = 75"),
      "Enter takes the length, got " + editor.sketchConstraints().join(" | "));
    everywhere("dimension edited", UsabilitySuite.SKETCH_PANEL_REPEATS);
  }

  function leaveSketch():Void {
    suite.narrate("Switch to the Inspector tab while sketching, then cancel to discard the draft cleanly.");
    editor.click("Inspector", AccessibilityRole.Tab);
    everywhere("sketch beside the Inspector");
    editor.click("Cancel", AccessibilityRole.Button);
    check(!editor.sketching() && !editor.showsUnsaved(), "Cancel drops the draft and leaves the part as it was");
  }

  /** What the drawing says beside Apply and Cancel. */
  function hints():Array<String> return editor.sketchHints();

  // Recovery

  /** A lost reference is repaired by picking another edge; Cancel goes back to the list of what is lost. */
  function startRepair():Void {
    suite.narrate("Open a part with a broken edge reference to review the unresolved reference recovery workflow.");
    everywhere("recovery");
    suite.narrate("Select the missing outer bend edge to enter repair mode, then cancel back to the list.");
    press("Outer bend • path edge");
    check(editor.shows("Pick an edge for Outer bend"), "the repair says what to pick");
    check(!UsabilitySuite.isEnabledAfterReveal(editor, "Preview replacement"), "nothing is previewed before a pick");
    everywhere("reference repair");
    press("Cancel");
    check(editor.visible("Unresolved picks • 2") && editor.find("Preview replacement") == null,
      "Cancel goes back to what is lost");
  }

  // Sheet

  /** Drawing the outline looks straight down at it; the new sheet is seen from an angle. */
  function createSheet():Void {
    suite.narrate("Add an empty CAD part and start a sketch; the camera moves directly overhead for drawing.");
    UsabilitySuite.addEmptyCadPart(editor);
    press("Create sketch");
    editor.click("Inspector", AccessibilityRole.Tab);
    press("Add rectangle");
    waitForCamera();
    check(height() > 0.99, "the sketch is looked at from straight above");
    suite.narrate("Apply the rectangle profile, pick mild steel sheet stock, and create the folded sheet base.");
    press("Apply sketch");
    UsabilitySuite.choose(editor, "Sheet grade", "Mild steel sheet");
    editor.replaceText("Thickness (mm)", "3");
    check(height() > 0.99, "leaving the sketch does not turn the view");
    press("Create sheet base");
    waitForCamera();
    check(height() > 0.3 && height() < 0.8, "the new sheet is seen from an angle, got " + height());
    everywhere("new sheet");
  }

  /** A side of the sheet can be clicked at once, without turning the view first. */
  function bendVisibleSide():Void {
    suite.narrate("Click the visible side face of the new sheet directly to bend an edge flange.");
    clickSheetSide();
    check(editor.shows("Selected face "), "a side of the new sheet is in sight and can be picked");
    press(CREATE_FLANGE);
    check([for (label in editor.labels(AccessibilityRole.Text))
      if ((label.splitOnce(" · up · ")?.before ?? "") != ""
      || (label.splitOnce(" · down · ")?.before ?? "") != "") label].length > 0, "the flange is bent from it");
    everywhere("flange");
  }

  /** The view turns for a new sheet only: undoing and redoing it keeps the view the user has chosen since. */
  function keepChosenView():Void {
    suite.narrate("Switch back to Top view to verify subsequent Undo and Redo actions respect your camera angle.");
    editor.click("Choose perspective view angle", AccessibilityRole.Button);
    editor.click("Top view");
    waitForCamera();
    final chosen = height();
    check(chosen > 0.94, "Top looks down again");
    suite.qaCheck(() -> {
      for (_ in 0...2) editor.click("Undo", AccessibilityRole.Button);
      for (_ in 0...2) editor.click("Redo", AccessibilityRole.Button);
      waitForCamera();
      check(Math.abs(height() - chosen) < 1e-9, "Undo and Redo leave the view alone");
    });
  }

  /** How far above the horizon the 3D view looks from: 1 is straight above. */
  function height():Float return view().camera.viewDirection()[2];

  function view():EditorPerspectiveViewport return editor.app.perspectiveViewport ?? throw "The editor has no 3D view";

  function waitForCamera():Void {
    editor.settle();
    editor.settleCamera();
  }

  /** Clicks the middle of the sheet's side that most faces the camera, from wherever the view is. */
  function clickSheetSide():Void {
    final camera = view().camera;
    final feature =
      materia.cad.ui.CadFeatureEditing.selectedSheetFeature(materia.cad.ui.SceneCadAdapter.of(editor.app.scene))
      ?? throw "No sheet is selected";
    final graph = feature.sheet();
    final box = graph.evaluate(graph.folded()).bounds();
    final shown = editor.require(UiDriver.MODEL_VIEW, AccessibilityRole.Image).viewportBounds();
    final towards = camera.viewDirection();
    final acrossX = Math.abs(towards[0]) > Math.abs(towards[1]);
    final x = if (acrossX)(if (towards[0] > 0) box.maxX else box.minX) else (box.minX + box.maxX) / 2;
    final y = if (acrossX)(box.minY + box.maxY) / 2 else if (towards[1] > 0) box.maxY else box.minY;
    // The scene is in metres.
    final at = camera.project(x / 1000, y / 1000, (box.minZ + box.maxZ) / 2000, shown.width, shown.height)
      ?? throw "The sheet is behind the view";
    editor.clock += UiDriver.CLICK_SPACING;
    editor.press({x: shown.x + at.x, y: shown.y + at.y}, 0, 0.0);
    editor.settle();
  }

  // Shared

  function press(name:String):Void _ = editor.clickNode(editor.reveal(name, AccessibilityRole.Button));

  /** Audits the screen at every window size in the starting theme and the opposite one, and leaves it as it was. */
  function everywhere(name:String, ?repeats:Array<String>):Void {
    final initial = editor.app.appearance.dark;
    final recording = suite.isRecordingVideo();
    for (switched in [false, true]) {
      final runTheme = () -> {
        if (switched) toggleDark(!initial);
        final label = if (!switched) {
          "";
        } else if (initial) {
          ", light";
        } else {
          ", dark";
        };
        for (i in 0...WINDOWS.length) {
          final size = WINDOWS[i];
          if (!switched && i == 0) {
            suite.step(name + label + UsabilitySuite.resizePart(editor, size), repeats);
          } else {
            suite.withVideoPaused(() -> suite.step(name + label + UsabilitySuite.resizePart(editor, size), repeats));
          }
        }
        suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, WINDOWS[0]));
      };
      if (switched && recording) suite.withVideoPaused(runTheme) else runTheme();
    }
    if (recording) suite.withVideoPaused(() -> toggleDark(initial)) else toggleDark(initial);
  }

  function toggleDark(dark:Bool):Void {
    UsabilitySuite.runFromPalette(editor, "editor.toggle-dark-theme");
    check(editor.app.appearance.dark == dark, "the command switches the theme");
  }

  static function check(value:Bool, message:String):Void UsabilitySuite.check(value, message);
}
