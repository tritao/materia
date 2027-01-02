package usability;

import haxeon.ui.Color;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.machine.ui.CncJobCapability;
import materia.project.CabinetKind;
import materia.project.SceneArtifact;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;

/**
 * A robot cell as its operator meets it. The two-robot example's sensors are looked through, changed and read while it
 * runs. Then a cobot starts a mission: its steps are inspected, it is paused, followed and stopped, and the inspection
 * camera watches, docked and as picture in picture. `runMission` goes on through the steps: they finish, one fails on a
 * part that never comes, and the step is retried and the mission restarted. Every step is audited at each window size, and the panels' text is measured against its background in
 * both themes.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.project.ProjectDocumentSession)
class RoboticsTendingVisionJourney {
  static final WINDOWS = [[1600.0, 1000.0], [1024.0, 768.0], [900.0, 720.0]];
  static inline final SENSOR_EXAMPLE = "Open Two robots with sensors";
  /** WCAG AA for text of the panels' size. */
  static inline final LEAST_CONTRAST = 4.5;
  static inline final CLOSE_CAMERA = "Close inspection camera";
  static inline final CAMERA_VIEW = "Inspection camera view";
  static inline final RESET_CAMERA = "Reset of inspection camera";
  static inline final CAMERA_PICTURE = "Inspection camera GPU view";
  static inline final FOLLOW = "Follow current step";

  function new(final suite:UsabilitySuite, final editor:UiDriver) {}

  public static function run(suite:UsabilitySuite):Void {
    final sensors = RoboticsTendingVisionJourney(suite,
      suite.launch(UiHostContext.detached(suite.fonts, suite.events)));
    sensors.openSensorExample();
    sensors.changeSensorRate();
    sensors.readSensors();
    suite.closeEditor();

    final cell = RoboticsTendingVisionJourney(suite, openCell(suite, true));
    cell.readTendedMachine();
    cell.readMission();
    cell.followWaitingMission();
    cell.lookThroughCamera();
    cell.stopMission();
  }

  /** The mission's steps finish one after another, the last one fails, and both ways on are taken. */
  public static function runMission(suite:UsabilitySuite):Void {
    final cell = RoboticsTendingVisionJourney(suite, openCell(suite, false));
    cell.editor.click("Show steps", AccessibilityRole.Button);
    cell.followMission();
    cell.recoverMission();
    cell.stopMission();
  }

  // Sensors

  function openSensorExample():Void {
    suite.narrate("Open the two-robot sensors example and inspect the Sensors tab for both robots.");
    UsabilitySuite.fromMore(editor, "Show Start page");
    editor.clickNode(editor.reveal(SENSOR_EXAMPLE, AccessibilityRole.Button));
    editor.click("Sensors", AccessibilityRole.Tab);
    check(editor.shows("materia.examples.two-robot"), "the panel names the script the sensors come from");
    for (robot in ["materia/robot", "materia/robot-b"]) _ = editor.reveal(robot, AccessibilityRole.Button);
    for (kind in ["LiDAR", "IMU", "Camera mount"])
      check(!UsabilitySuite.isEnabledAfterReveal(editor, kind), '"$kind" cannot be added to a scripted scene');
    audit("scripted sensors");
    UsabilitySuite.press(editor, "materia/robot-b");
    check(editor.isOn("materia/robot-b", AccessibilityRole.Button), "the other robot's sensors are shown");
    UsabilitySuite.press(editor, "materia/robot");
  }

  /** The rate is changed over the script's and given back to it. */
  function changeSensorRate():Void {
    suite.narrate("Select the LiDAR to see its script-locked 20 hertz rate and the hint to unlock overrides.");
    UsabilitySuite.press(editor, "lidar 1 · lidar");
    checkRate("20", "the script's rate is shown");
    check(!UsabilitySuite.isEnabledAfterReveal(editor, "Rate +1 Hz")
      && has("Enable overrides above to change the script's values."), "a locked rate says how to unlock it");
    audit("locked sensor rate");
    suite.narrate("Enable overrides and bump the LiDAR rate to 21 hertz over the script default.");
    UsabilitySuite.press(editor, "Enable overrides");
    UsabilitySuite.press(editor, "Rate +1 Hz");
    checkRate("21", "the rate goes up over the script's");
    audit("changed sensor rate");
    UsabilitySuite.press(editor, "Revert rate");
    checkRate("20", "Revert rate gives the script's rate back");
  }

  /** The panel runs the simulation, and each sensor says what it last read. */
  function readSensors():Void {
    suite.narrate("Run the simulation until LiDAR and IMU report live readings, then pause to inspect them.");
    UsabilitySuite.press(editor, "Run");
    editor.waitFor("the LiDAR to read", _ -> editor.find("No reading yet", AccessibilityRole.Text) == null
      && has(" rays"));
    editor.waitFor("the IMU to read", _ -> has("acceleration"));
    UsabilitySuite.press(editor, "Sensors: Pause");
    editor.waitFor("the simulation to pause", _ -> has("Mode: Paused"));
    audit("sensor readings");
    checkThemes("sensor readings");
    suite.narrate("Stop the simulation to return the two-robot sensor scene back to Design mode.");
    UsabilitySuite.press(editor, "Sensors: Stop");
    editor.waitFor("the simulation to stop", _ -> has("Mode: Design"));
    audit("sensors after stop");
  }

  function checkRate(expected:String, message:String):Void {
    final shown = editor.fieldValue("Update rate (Hz)");
    check(shown == expected, '$message: expected $expected, got $shown');
  }

  // Mission

  static function openCell(suite:UsabilitySuite, waitsFirst:Bool):UiDriver {
    final folder = suite.newFolder();
    final path = folder + "/cell.mtrg";
    CobotCellFixture.write(path, waitsFirst);
    final editor = suite.launchDocument(folder, path);
    editor.waitFor("the cell to open", _ -> editor.visible("Show steps", AccessibilityRole.Button));
    return editor;
  }

  /** With a machining job beside the robot's mission, the scene card says once that both are ready. */
  function readTendedMachine():Void {
    final session = editor.app.session;
    final ready = "Ready · Play to start";
    _ = SessionContributors(session).attachCapability(CncJobCapability.KIND, CncJobCapability({
      mission: {id: "block", label: "Machine block"},
      source: "",
      axes: [],
      spindle: "",
      channelScope: "",
      workOffset: [],
      tools: [],
      loop: false,
      stocks: [],
      stockSources: []
    }));
    editor.app.invalidateView();
    _ = editor.settle();
    final said = editor.labels(AccessibilityRole.Text).filter(text -> text.contains(ready));
    check(said.length == 1 && said[0] == "Machine block · " + ready,
      "the card says once that the cell is ready, not: " + said.join(" | "));
    _ = SessionContributors(session).detachCapabilitiesOfKind(CncJobCapability.KIND);
    editor.app.invalidateView();
    _ = editor.settle();
  }

  /** The scene card leads to the steps, and a picked step says where it goes. */
  function readMission():Void {
    suite.narrate("Open the cobot cell mission panel to inspect every step before starting.");
    editor.click("Show steps", AccessibilityRole.Button);
    check(editor.visible("MISSION", AccessibilityRole.Text), "the scene card leads to the mission");
    check(editor.shows("Ready · Play to start"), "the mission is ready to start");
    for (index in 0...CobotCellFixture.STEPS) _ = stepRow(index);
    audit("mission steps");
    suite.narrate("Select step two to review its move-joints type, target frame, and joint angles.");
    pickStep(1);
    check(has("Selected step 2 · Move joints · arm/toolFlange"), "the picked step is described");
    check(has("arm/j1: "), "its joint targets are given");
    audit("selected mission step");
    editor.click("Clear selection", AccessibilityRole.Button);
    check(!has("Selected step"), "the picked step is let go of");
  }

  /** The cell stands at its first step, waiting for a part, while another step is looked at. */
  function followWaitingMission():Void {
    suite.narrate("Start the mission, pause on the waiting step, and peek ahead at step two.");
    play();
    pause();
    check(currentStep() == 0, "the running step is marked as current");
    pickStep(1);
    check(has("Selected step 2"), "a coming step can be looked at");
    audit("coming step selected");
    suite.narrate("Click Follow current step to snap the mission inspector back to the active waiting step.");
    editor.click(FOLLOW, AccessibilityRole.Button);
    check(has("Current step 1") && !editor.visible(FOLLOW), "following shows the running step again");
    audit("waiting mission");
    checkThemes("waiting mission");
    play();
  }

  /** The list marks the running step; a picked step stays described until the current one is followed again. */
  function followMission():Void {
    suite.narrate("Start the cobot mission, pause after step one finishes, and inspect the completed step.");
    play();
    editor.waitFor("the first step to finish", _ -> stepLabel(0).endsWith("Done"), 60.0);
    pause();
    check(currentStep() > 0, "the running step is marked as current");
    pickStep(0);
    check(has("Selected step 1"), "a finished step can be looked at");
    audit("finished step selected");
    suite.narrate("Click Follow current step to jump back to the active step while the mission stays paused.");
    editor.click(FOLLOW, AccessibilityRole.Button);
    check(has("Current step ") && !editor.visible(FOLLOW), "following shows the running step again");
    audit("paused mission");
    checkThemes("paused mission");
  }

  /** The cell waits for a part that nobody brings, says so, and is run again from the step and from the start. */
  function recoverMission():Void {
    suite.narrate("Resume playback until the final step times out waiting for a missing part and fails.");
    play();
    awaitFailure();
    check(stepLabel(CobotCellFixture.STEPS - 1).endsWith("Failed"), "the list marks the step that failed");
    check(editor.visible("Retry step", AccessibilityRole.Button)
      && editor.visible("Restart mission", AccessibilityRole.Button), "the panel offers both ways on");
    audit("failed mission");
    checkThemes("failed mission");
    suite.narrate("Retry the failed step to keep completed work, then restart the full mission from step one.");
    editor.click("Retry step", AccessibilityRole.Button);
    editor.waitFor("the step to run again", _ -> !has("Mission failed"));
    check(stepLabel(0).endsWith("Done"), "a retry keeps the finished steps");
    awaitFailure();
    editor.click("Restart mission", AccessibilityRole.Button);
    editor.waitFor("the mission to start over", _ -> !has("Mission failed") && !stepLabel(0).endsWith("Done"));
    audit("restarted mission");
  }

  function stopMission():Void {
    suite.narrate("Stop the mission to clear the current step indicator and return to ready state.");
    editor.click(UsabilitySuite.named(editor, ["Stop", "Simulation: Stop and return to Design"], ""),
      AccessibilityRole.Button);
    editor.waitFor("the simulation to stop", _ -> has("Ready · Play to start"));
    showMission();
    check(currentStep() < 0, "a stopped mission has no current step");
    audit("stopped mission");
  }

  function awaitFailure():Void
    _ = editor.waitFor("the missing part to stop the mission", _ -> has("Mission failed"), 90.0);

  function play():Void {
    editor.click(UsabilitySuite.named(editor, ["Play", "Simulation: Play"], ""), AccessibilityRole.Button);
    editor.waitFor("the mission to run", _ -> editor.shows("Running ·"), 60.0);
    showMission();
  }

  /** Simulating has a layout of its own, in which another tab can be in front of the mission. */
  function showMission():Void {
    if (editor.visible("MISSION", AccessibilityRole.Text)) return;
    if (editor.visible("Mission", AccessibilityRole.Tab)) editor.click("Mission", AccessibilityRole.Tab);
    else UsabilitySuite.press(editor, "Show steps");
    check(editor.visible("MISSION", AccessibilityRole.Text), "the mission can be shown while it runs");
  }

  function pause():Void {
    editor.click(UsabilitySuite.named(editor, ["Pause", "Simulation: Pause"], ""), AccessibilityRole.Button);
    editor.waitFor("the mission to pause", _ -> has("Paused · Step "));
  }

  // Inspection camera

  /** The camera docks, zooms and resets, moves over the 3D view, and closes by its button and by Escape. */
  function lookThroughCamera():Void {
    suite.narrate("Open the docked inspection camera panel beside the live 3D cell viewport.");
    editor.click("Open inspection camera", AccessibilityRole.Button);
    check(editor.visible("Inspection camera", AccessibilityRole.Tab), "Camera opens its panel");
    audit("docked camera");
    zoomAndReset("Reset view of inspection camera");
    suite.narrate("Detach the camera into a floating picture-in-picture overlay over the 3D view.");
    UsabilitySuite.press(editor, "Picture in picture");
    check(!editor.visible("Inspection camera", AccessibilityRole.Tab)
      && editor.visible(CLOSE_CAMERA, AccessibilityRole.Button), "the camera moves over the 3D view");
    check(editor.visible(CAMERA_VIEW, AccessibilityRole.ComboBox), "the picture keeps its own choice of view");
    audit("picture in picture");
    zoomAndReset(RESET_CAMERA);
    editor.scroll(CAMERA_PICTURE, -200.0, AccessibilityRole.Image);
    check(!editor.visible("100%", AccessibilityRole.Text), "the wheel zooms the picture");
    editor.click(RESET_CAMERA, AccessibilityRole.Button);
    check(editor.visible("100%", AccessibilityRole.Text), "Reset takes a wheel zoom back");
    checkThemes("picture in picture");

    suite.narrate("Verify zoom and press Escape to close the floating overlay and return to Mission.");
    editor.click("Zoom +", AccessibilityRole.Button);
    editor.pressKey(UiKey.Escape);
    checkCameraClosed("Escape");
    suite.qaCheck(() -> {
      editor.click("Open inspection camera", AccessibilityRole.Button);
      UsabilitySuite.press(editor, "Picture in picture");
      editor.click(CLOSE_CAMERA, AccessibilityRole.Button);
      checkCameraClosed("Close");
    });
    showMission();
    audit("camera closed");
  }

  /** The buttons change the percentage beside them, and `reset` brings it back. */
  function zoomAndReset(reset:String):Void {
    editor.clickNode(editor.reveal("Zoom +", AccessibilityRole.Button));
    check(editor.visible("140%", AccessibilityRole.Text), "zooming in shows how far");
    resetCamera(reset);
    editor.clickNode(editor.reveal("Zoom -", AccessibilityRole.Button));
    check(editor.visible("71%", AccessibilityRole.Text), "zooming out shows how far");
    resetCamera(reset);
  }

  /** A short dock scrolls to Reset. The wheel turns over the buttons, as over the picture it zooms. */
  function resetCamera(reset:String):Void {
    if (!editor.visible(reset, AccessibilityRole.Button)) {
      editor.scroll("Picture in picture", 2000.0,
        AccessibilityRole.Button);
    }
    editor.click(reset, AccessibilityRole.Button);
    if (!editor.visible("Zoom +", AccessibilityRole.Button)) editor.scroll(reset, -2000.0, AccessibilityRole.Button);
    check(editor.visible("100%", AccessibilityRole.Text), "Reset brings the zoom back");
  }

  function checkCameraClosed(action:String):Void
    check(editor.find(CLOSE_CAMERA) == null && editor.find("Inspection camera", AccessibilityRole.Tab) == null,
      action + " closes the camera without docking it");

  // Reading the panels

  /** Audits the frame at every window size, pausing video for secondary sizes, and leaves the window at the first. */
  function audit(name:String):Void {
    for (i in 0...WINDOWS.length) {
      final size = WINDOWS[i];
      if (i == 0) suite.step(name + UsabilitySuite.resizePart(editor, size))
      else suite.withVideoPaused(() -> suite.step(name + UsabilitySuite.resizePart(editor, size)));
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, WINDOWS[0]));
  }

  /** Whether some text or name in the window contains `fragment`, scrolled out of sight or not. */
  function has(fragment:String):Bool {
    var found = false;
    editor.tree().walk(node -> {
      final semantics = node.semantics;
      final label = semantics?.label;
      if (label != null && label.contains(fragment)) found = true;
    });
    return found;
  }

  function stepRow(index:Int):RenderNode {
    var found:Null<RenderNode> = null;
    final start = 'Step ${index + 1}: ';
    editor.tree().walk(node -> {
      final semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.CollectionItem) return;
      final label = semantics.label;
      if (label != null && label.startsWith(start)) found = node;
    });
    if (found == null) throw 'The mission lists no step ${index + 1}';
    return found;
  }

  /** What the row of step `index` says, which ends in how far the step got. */
  function stepLabel(index:Int):String {
    final row = stepRow(index);
    var said = "";
    row.walk(node -> {
      final label = node.semantics?.label;
      if (node != row && label != null) said += label;
    });
    return said;
  }

  function pickStep(index:Int):Void _ = editor.clickNode(stepRow(index));

  /** The step the list marks as current, or -1. */
  function currentStep():Int {
    for (index in 0...CobotCellFixture.STEPS) {
      if (stepLabel(index).endsWith("Current")) return index;
    }
    return -1;
  }

  /** Measures the text on screen in the light and the dark theme, and leaves the theme as it was. */
  function checkThemes(at:String):Void {
    checkContrast(at + ", light");
    suite.qaCheck(() -> {
      UsabilitySuite.fromMore(editor, "Toggle dark theme");
      checkContrast(at + ", dark");
      audit(at + ", dark");
      UsabilitySuite.fromMore(editor, "Toggle dark theme");
    });
  }

  /** Plain text on a filled background is readable: a disabled control's may be fainter. */
  function checkContrast(at:String):Void {
    var measured = 0;
    editor.tree().walk(node -> {
      if (node.visualKind != LayoutVisualKind.Text || node.text == "" || !editor.onScreen(node)
        || !UiDriver.isEnabled(node) || UiDriver.insideButton(node)) {
        return;
      }
      final behind = backgroundOf(node);
      if (behind == null) return;
      measured++;
      final contrast = contrastOf(node.textColor, behind);
      suite.observe(contrast >= LEAST_CONTRAST,
        '"${node.text}" has a contrast of ${contrast.roundTo(1)} in $at');
    });
    check(measured > 0, "some text is measured in " + at);
  }

  /** The nearest opaque fill behind `node`; null when there is none, as over the 3D picture. */
  static function backgroundOf(node:RenderNode):Null<Color> {
    var current:Null<RenderNode> = node;
    while (current != null) {
      final fill = current.style.background;
      if (fill.alpha >= 1.0) return fill;
      if (fill.alpha > 0.0) return null;
      current = current.parent;
    }
    return null;
  }

  static function contrastOf(text:Color, behind:Color):Float {
    final a = luminance(text);
    final b = luminance(behind);
    return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
  }

  static function luminance(color:Color):Float {
    function linear(value:Float):Float return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
    return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue);
  }

  static function check(value:Bool, message:String):Void UsabilitySuite.check(value, message);
}

/**
 * MachineKit's 500 mm cobot with a mission of three moves and a wait for a part that never comes, which either holds
 * the mission at its first step or soon fails its last one, written as the
 * prebuilt artifact a project's generator would leave, so that opening it needs no compile.
 */
private class CobotCellFixture {
  public static inline final STEPS = 4;
  /** Longer than the journey runs. */
  static inline final LONG_WAIT_SECONDS = 3600.0;
  static inline final SHORT_WAIT_SECONDS = 0.5;
  static inline final ROBOT = "robotController";
  /** What the feeder never tells the robot. */
  static inline final PART_PRESENT = "partPresent";

  public static function write(path:String, waitsFirst:Bool):Void {
    final arm = CobotArm(CobotClass.Reach500);
    final ready = arm.ready();
    final machine = MachineAssembly();
    machine.group("Robot");
    machine.include("arm", arm);
    final scene = AssemblyPreview.scene(machine, "usability-cobot-cell");
    final steps:Array<SceneArtifactMissionStep> = [for (offset in [0.3, -0.3, 0.0]) {
      kind: "moveJoints",
      at: {occurrence: "arm/toolFlange", connector: "face"},
      joints: [for (index in 0...6) {joint: 'arm/j${index + 1}', position: ready[index] + offset}]
    }];
    final wait:SceneArtifactMissionStep = {
      kind: "waitFor",
      waitFor: {name: PART_PRESENT, value: true, timeout: waitsFirst ? LONG_WAIT_SECONDS : SHORT_WAIT_SECONDS}
    };
    if (waitsFirst) steps.unshift(wait);
    else steps.push(wait);
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "The cobot cell has no assembly";
    final controllers:Array<SceneArtifactCellController> = [
      {
        id: ROBOT,
        kind: CabinetKind.Robot,
        joints: [for (joint in definition.joints) if (joint.type != AssemblyJointType.Fixed) joint.id],
        sensors: [],
        channels: [PART_PRESENT],
        analogChannels: []
      },
      {id: "feeder", kind: CabinetKind.Robot, joints: [], sensors: [], channels: [PART_PRESENT], analogChannels: []}
    ];
    final signals:Array<SceneArtifactCellSignal> = [{
      name: PART_PRESENT,
      from: {controller: "feeder", port: PART_PRESENT},
      to: {controller: ROBOT, port: PART_PRESENT},
      analog: false
    }];
    final cell:SceneArtifactData = {
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: definition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      missions: [{controllerId: ROBOT, steps: steps, loop: false}],
      controllers: controllers,
      signals: signals
    };
    std.fs.Files.write(path, SceneArtifact.encode(cell)).unwrap();
  }
}
