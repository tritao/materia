package usability;

import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.machine.sim.ui.SensorConfiguration;

/**
 * Telemetry, CNC machine control, sensors/inspection camera, HXON code/materials, and extrusion/cutting-plan journeys.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver)
class MachineAndWorkbenchJourneys {

  function new(final suite:UsabilitySuite) {}

  public static function previewAvailabilityAndTelemetry(suite:UsabilitySuite):Void MachineAndWorkbenchJourneys(suite)
    .previewAvailabilityAndTelemetryImpl();
  public static function machineControlAndCnc(suite:UsabilitySuite):Void MachineAndWorkbenchJourneys(suite)
    .machineControlAndCncImpl();
  public static function sensorsAndInspectionCamera(suite:UsabilitySuite):Void MachineAndWorkbenchJourneys(suite)
    .sensorsAndInspectionCameraImpl();
  public static function codeTabsAndMaterials(suite:UsabilitySuite):Void MachineAndWorkbenchJourneys(suite)
    .codeTabsAndMaterialsImpl();
  public static function extrusionsAndCuttingPlan(suite:UsabilitySuite):Void MachineAndWorkbenchJourneys(suite)
    .extrusionsAndCuttingPlanImpl();

  /**
   * In an empty scene, which has no print job to replay, Preview never offers a level that would be refused, and
   * Telemetry says how to get data instead of showing an empty plot.
   */
  function previewAvailabilityAndTelemetryImpl():Void {
    final editor = suite.launch();
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      checkIdleTelemetry(editor, at);
      editor.click(UsabilitySuite.named(editor, ["Simulate", "Simulate mode"], at), AccessibilityRole.Button);
      editor.click("Sensors", AccessibilityRole.Tab);
      checkPreviewLevels(editor, at);
      editor.click(UsabilitySuite.named(editor, ["Design", "Design mode"], at), AccessibilityRole.Button);
    }
  }

  /** Before Play, Telemetry has no plot, neither an empty one nor the demo's, and says what fills it. */
  function checkIdleTelemetry(editor:UiDriver, at:String):Void {
    if (!editor.visible("Telemetry", AccessibilityRole.Tab)) UsabilitySuite.fromMore(editor, "Telemetry");
    else editor.click("Telemetry", AccessibilityRole.Tab);
    UsabilitySuite.check(editor.find("Frame telemetry") == null, "idle Telemetry shows no plot" + at);
    UsabilitySuite.check(!editor.shows("Demo frame time"), "Telemetry outside the demo shows no demo data" + at);
    UsabilitySuite.check(editor.visible("Press Play to record live frame times.", AccessibilityRole.Text),
      "idle Telemetry says how to get data" + at);
    suite.step("idle telemetry" + at);
    if (!editor.visible("Console", AccessibilityRole.Tab)) UsabilitySuite.fromMore(editor, "Console");
    else editor.click("Console", AccessibilityRole.Tab);
  }

  /**
   * Kinematic is disabled with its reason. MuJoCo can still preview the scene at Ideal, so Preview falls back to that;
   * the Test backend supports no level, so both Preview buttons are disabled until MuJoCo is chosen again.
   */
  function checkPreviewLevels(editor:UiDriver, at:String):Void {
    final preview = UsabilitySuite.named(editor, ["Preview", "Simulation: Preview selected fidelity"], at);
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Kinematic"),
      "Kinematic cannot be chosen without a print job" + at);
    editor.reveal("Kinematic is unavailable: it needs a project with a generated print job", AccessibilityRole.Text);
    UsabilitySuite.check(editor.isOn("Ideal", AccessibilityRole.Button)
      && UsabilitySuite.isEnabledAfterReveal(editor, "Preview Ideal")
      && editor.enabled(preview, AccessibilityRole.Button), "Preview falls back to Ideal" + at);
    suite.step("preview at ideal" + at);

    editor.clickNode(editor.reveal("Test backend", AccessibilityRole.Button));
    for (level in ["Kinematic", "Ideal", "Physical"]) {
      UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, level),
        '"$level" cannot be chosen on the Test backend' + at);
    }
    editor.reveal("Ideal is unavailable: it needs the MuJoCo backend; the Test backend is only diagnostic",
      AccessibilityRole.Text);
    UsabilitySuite.check(!editor.enabled(preview, AccessibilityRole.Button), "the toolbar's Preview is disabled" + at);
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Preview Kinematic"),
      "the Sensors panel's Preview is disabled" + at);
    suite.step("preview unavailable" + at);

    editor.clickNode(editor.reveal("MuJoCo", AccessibilityRole.Button));
    UsabilitySuite.check(editor.enabled(preview, AccessibilityRole.Button),
      "choosing MuJoCo makes Preview available again" + at);
  }

  /**
   * Moves the axes of a machine by slider, keys, typing and buttons, then runs its CNC job and holds, slows, restarts,
   * pauses and stops it.
   */
  function machineControlAndCncImpl():Void {
    for (i in 0...UsabilitySuite.MACHINE_WINDOWS.length) {
      final size = UsabilitySuite.MACHINE_WINDOWS[i];
      final runSweep = () -> {
        suite.closeEditor();
        final editor = suite.launchMachine();
        editor.click("Collapse Usability mill", AccessibilityRole.Button);
        UsabilitySuite.check(editor.visible("Expand Usability mill", AccessibilityRole.Button),
          "the machine's branch folds");
        final at = UsabilitySuite.resizePart(editor, size);
        jogAxis(editor, at);
        typeAxisPosition(editor, at);
        changeInitialPose(editor, at);
        runMachiningJob(editor, at);
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
  }

  /** The slider follows the pointer and the keys, stops at its limits, and one Undo takes a click along it back. */
  function jogAxis(editor:UiDriver, at:String):Void {
    suite.narrate("Open the Machine tab to inspect the mill axes in their saved initial pose.");
    editor.click("Machine", AccessibilityRole.Tab);
    UsabilitySuite.checkAxis(editor, "X", MachineFixture.START, "the machine opens in its initial pose" + at);
    suite.step("machine controls" + at);
    suite.narrate("Jog the X axis with the slider and keyboard steps up to its upper travel limit.");
    final slider = "x position (mm)";
    editor.clickNode(editor.reveal(slider, AccessibilityRole.Slider));
    UsabilitySuite.check(editor.find("X · 50 mm", AccessibilityRole.Text) == null,
      "clicking along the slider moves X" + at);
    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.checkAxis(editor, "X", MachineFixture.START, "one Undo takes the slider's move back" + at);
    });

    editor.clickNode(editor.reveal(slider, AccessibilityRole.Slider));
    editor.pressKey(UiKey.Home);
    UsabilitySuite.checkAxis(editor, "X", 0.0, "Home goes to the lower limit" + at);
    editor.pressKey(UiKey.Right);
    UsabilitySuite.checkAxis(editor, "X", 0.1, "an arrow steps the axis" + at);
    editor.pressKey(UiKey.Right, UiModifier.Shift);
    UsabilitySuite.checkAxis(editor, "X", 0.11, "Shift+arrow steps it finely" + at);
    editor.pressKey(UiKey.PageUp);
    UsabilitySuite.checkAxis(editor, "X", 10.11, "Page Up steps it far" + at);
    editor.pressKey(UiKey.End);
    editor.pressKey(UiKey.Right);
    UsabilitySuite.checkAxis(editor, "X", MachineFixture.TRAVEL, "the axis stops at its upper limit" + at);
    UsabilitySuite.checkAxis(editor, "Y", MachineFixture.START, "moving X leaves Y alone" + at);
    suite.step("jogged axis" + at);
    UsabilitySuite.press(editor, "Reset X");
    UsabilitySuite.checkAxis(editor, "X", MachineFixture.START, "Reset returns the axis to its initial position" + at);
  }

  /** A typed position is applied by Apply or Enter; one outside the travel is refused with its reason in sight. */
  function typeAxisPosition(editor:UiDriver, at:String):Void {
    suite.narrate("Apply a valid 120.5 millimeter position, then enter 250 to confirm out-of-range moves are refused.");
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Apply X"),
      "there is nothing to apply before typing" + at);
    typeAxis(editor, "X", "120.5");
    UsabilitySuite.checkAxis(editor, "X", MachineFixture.START, "typing alone moves nothing" + at);
    UsabilitySuite.press(editor, "Apply X");
    UsabilitySuite.checkAxis(editor, "X", 120.5, "Apply moves the axis to what was typed" + at);
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Apply X"),
      "an applied position leaves nothing to apply" + at);

    typeAxis(editor, "X", "250");
    editor.pressKey(UiKey.Enter);
    UsabilitySuite.checkAxis(editor, "X", 120.5, "a position beyond the travel is refused" + at);
    UsabilitySuite.check(editor.shows("Position is outside the travel limits for x"), "the refusal says why" + at);
    suite.step("refused position" + at);
    typeAxis(editor, "X", "80");
    editor.pressKey(UiKey.Enter);
    UsabilitySuite.checkAxis(editor, "X", 80.0, "Enter applies a good position" + at);
    UsabilitySuite.check(!editor.shows("Position is outside"), "a good position clears the refusal" + at);
  }

  /** Reset goes where the saved initial pose says, and Undo brings the earlier initial pose back. */
  function changeInitialPose(editor:UiDriver, at:String):Void {
    suite.narrate("Move X to Max, save it as the new initial pose, and test Reset after moving to Min.");
    UsabilitySuite.press(editor, "Max X");
    UsabilitySuite.checkAxis(editor, "X", MachineFixture.TRAVEL, "Max goes to the upper limit" + at);
    UsabilitySuite.press(editor, "Save current pose as initial");
    UsabilitySuite.press(editor, "Min X");
    UsabilitySuite.checkAxis(editor, "X", 0.0, "Min goes to the lower limit" + at);
    UsabilitySuite.press(editor, "Reset X");
    UsabilitySuite.checkAxis(editor, "X", MachineFixture.TRAVEL, "Reset returns to the saved pose" + at);
    suite.step("saved initial pose" + at);
    suite.qaCheck(() -> {
      for (_ in 0...3) editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.press(editor, "Reset X");
      UsabilitySuite.checkAxis(editor, "X", MachineFixture.START,
        "undoing the save restores the first initial pose" + at);
    });
  }

  /** The job is found from the scene card, which opens and folds on a click, and run from the CNC panel. */
  function runMachiningJob(editor:UiDriver, at:String):Void {
    suite.narrate("Open the Mission panel from the scene card to review the ready machining job.");
    editor.clickNode(editor.reveal("Show mission", AccessibilityRole.Button));
    UsabilitySuite.check(editor.visible("MISSION", AccessibilityRole.Text)
      && editor.visible(MachineFixture.JOB, AccessibilityRole.Text)
      && editor.visible("Ready · Play to start", AccessibilityRole.Text), "Mission names the job and is ready" + at);
    suite.step("mission" + at);

    suite.narrate("Press Play to start the CNC job and unfold the scene card to check live status.");
    editor.click(UsabilitySuite.named(editor, ["Play", "Simulation: Play"], at), AccessibilityRole.Button);
    editor.waitFor("the job to run", _ -> editor.shows(MachineFixture.JOB + " · Running"));
    UsabilitySuite.check(editor.visible("Expand scene controls", AccessibilityRole.Button),
      "the scene card folds up and still says how the job goes" + at);
    toggleSceneCard(editor, "Expand scene controls", "Collapse scene controls", at);
    suite.step("scene card opened while running" + at);
    suite.narrate("Collapse the scene card and return to Machine to confirm design axes are locked while running.");
    toggleSceneCard(editor, "Collapse scene controls", "Expand scene controls", at);
    editor.click("Machine", AccessibilityRole.Tab);
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Max X"),
      "the axes are locked while the job runs" + at);
    editor.reveal("These are the design positions. The simulated machine in the viewport moves on its own.",
      AccessibilityRole.Text);
    suite.step("running job" + at);

    suite.narrate("Pause the simulation, single-step once, and jump back to the paused Mission panel.");
    editor.click(UsabilitySuite.named(editor, ["Pause", "Simulation: Pause"], at), AccessibilityRole.Button);
    editor.waitFor("the card to unfold", _ -> editor.shows(MachineFixture.JOB + " · Paused")
      && editor.visible("Collapse scene controls", AccessibilityRole.Button));
    toggleSceneCard(editor, "Collapse scene controls", "Expand scene controls", at);
    toggleSceneCard(editor, "Expand scene controls", "Collapse scene controls", at);
    editor.click(UsabilitySuite.named(editor, ["Step", "Simulation: Step"], at), AccessibilityRole.Button);
    UsabilitySuite.check(editor.shows(MachineFixture.JOB + " · Paused"), "Step leaves the job paused" + at);
    editor.clickNode(editor.reveal("Show mission", AccessibilityRole.Button));
    UsabilitySuite.check(editor.visible("MISSION", AccessibilityRole.Text),
      "the card leads to Mission while simulating" + at);
    suite.step("paused mission" + at);

    suite.narrate("Open the CNC program listing to inspect the exact line where execution paused.");
    editor.clickNode(editor.reveal("Open CNC program", AccessibilityRole.Button));
    UsabilitySuite.check(editor.visible("CNC PROGRAM", AccessibilityRole.Text), "Mission leads to the program" + at);
    suite.step("program paused" + at);
    suite.narrate("Resume playback until line 5 so Hold and line-restart controls become active.");
    editor.click(UsabilitySuite.named(editor, ["Play", "Simulation: Play"], at), AccessibilityRole.Button);
    editor.waitFor("the first pass", _ -> editor.shows("Running · line 5"));
    holdAndRestart(editor, at);

    suite.narrate("Stop the simulation to return to Design mode with the original machine pose unchanged.");
    editor.click(UsabilitySuite.named(editor, ["Stop", "Simulation: Stop and return to Design"], at),
      AccessibilityRole.Button);
    editor.waitFor("the simulation to stop", _ -> {
      final button = editor.find("Max X", AccessibilityRole.Button);
      editor.shows("Design ·") && button != null && UiDriver.isEnabled(button);
    });
    UsabilitySuite.checkAxis(editor, "X", MachineFixture.START, "running the job leaves the design pose alone" + at);
    suite.step("stopped job" + at);
  }

  /** A click on the scene card's arrow shows in the next frames, without waiting for the simulation to redraw it. */
  static function toggleSceneCard(editor:UiDriver, press:String, becomes:String, at:String):Void {
    editor.click(press, AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible(becomes, AccessibilityRole.Button)
      && !editor.visible(press, AccessibilityRole.Button),
      '"$press" takes effect at once' + at);
  }

  /**
   * Feed hold, the speed override and restarts at a picked line, while running and while paused, each with the state it
   * leaves on screen.
   */
  function holdAndRestart(editor:UiDriver, at:String):Void {
    suite.checkUsable(editor, ["Hold"], at);
    UsabilitySuite.check(!editor.enabled("Resume", AccessibilityRole.Button) && !editor.enabled("Restart at line",
      AccessibilityRole.Button), "a running program has nothing to resume, and no line is picked" + at);
    suite.step("program running" + at);
    suite.narrate("Trigger Feed Hold to pause axis motion mid-pass and expose the Resume button.");
    editor.click("Hold", AccessibilityRole.Button);
    editor.waitFor("the feed to hold", _ -> editor.shows("Held · line"));
    suite.checkUsable(editor, ["Resume"], at);
    suite.step("feed held" + at);
    suite.narrate("Resume, sweep the speed override to 5 percent, reset it, and pick non-moving line 13.");
    UsabilitySuite.check(!editor.enabled("Hold", AccessibilityRole.Button), "a held feed cannot be held again" + at);
    editor.click("Resume", AccessibilityRole.Button);
    editor.waitFor("the feed to resume", _ -> editor.shows("Running · line"));

    editor.click("Speed override", AccessibilityRole.Slider);
    editor.pressKey(UiKey.Home);
    editor.waitFor("the slowest feed", _ -> editor.shows("Speed override · 5%"));
    suite.checkUsable(editor, ["Reset speed override to 100%"], at);
    editor.click("Reset speed override to 100%", AccessibilityRole.Button);
    editor.waitFor("the programmed feed", _ -> editor.shows("Speed override · 100%"));

    pickLine(editor, 13);
    UsabilitySuite.check(editor.shows("Nothing moves from line 13 on.") && !editor.enabled("Restart at line 13",
      AccessibilityRole.Button), "a restart that would do nothing says so" + at);
    suite.step("line that cannot restart" + at);
    suite.narrate("Select cutting line 9 to enable restarting the running program from that exact block.");
    pickLine(editor, 9);
    suite.checkUsable(editor, ["Restart at line 9", "Follow current line"], at);
    suite.step("line picked" + at);

    suite.narrate("Restart at line 9 while running so the program jumps immediately without pressing Play.");
    editor.click("Restart at line 9", AccessibilityRole.Button);
    editor.waitFor("the running program to restart at line 9", _ -> editor.shows("Restarted at line 9."));
    UsabilitySuite.check(!editor.shows("Press Play to run it."), "a restart while running needs no Play" + at);
    editor.waitFor("the running program to reach line 9", _ -> editor.shows("Running · line 9"));
    UsabilitySuite.check(!editor.visible("Follow current line"), "a restart follows the program again" + at);
    suite.step("restarted while running" + at);

    suite.narrate("Pause and restart at line 7, then press Play to confirm paused restarts wait for Play.");
    pickLine(editor, 7);
    editor.click(UsabilitySuite.named(editor, ["Pause", "Simulation: Pause"], at), AccessibilityRole.Button);
    editor.waitFor("the program to pause", _ -> editor.shows("Paused · line"));
    editor.click("Restart at line 7", AccessibilityRole.Button);
    UsabilitySuite.check(editor.shows("Restarted at line 7. Press Play to run it."),
      "the restart says what to do next" + at);
    editor.click(UsabilitySuite.named(editor, ["Play", "Simulation: Play"], at), AccessibilityRole.Button);
    editor.waitFor("the program to run from line 7", _ -> editor.shows("Running · line 7"));
    UsabilitySuite.check(!editor.visible("Follow current line"), "a restart follows the program again" + at);
    suite.step("restarted while paused" + at);
  }

  /** Clicks line `number` of the program listing. */
  static function pickLine(editor:UiDriver, number:Int):Void {
    final text = MachineFixture.program().split("\n")[number - 1];
    editor.clickNode(editor.reveal('Line $number: $text', AccessibilityRole.CollectionItem));
  }

  /** Types over the position field of `axis`. */
  static function typeAxis(editor:UiDriver, axis:String, text:String):Void
    editor.replaceText(axis + " target (mm)", text);

  /** Sets up sensors, is refused a duplicate name, moves a mount and undoes it, and looks through the inspection camera. */
  function sensorsAndInspectionCameraImpl():Void {
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        suite.closeEditor();
        final editor = suite.launch(UiHostContext.detached(suite.fonts, suite.events));
        final at = UsabilitySuite.resizePart(editor, size);
        editor.click("Sensors", AccessibilityRole.Tab);
        editLidar(editor, at);
        refuseDuplicateName(editor, at);
        changeMountOwnership(editor, at);
        addCameraMount(editor, at);
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
    repairDuplicateNames();
    suite.closeEditor();
    final editor = suite.launchMachine();
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      if (i == 0) checkMachineSensors(editor, UsabilitySuite.resizePart(editor, size))
      else suite.withVideoPaused(() -> checkMachineSensors(editor, UsabilitySuite.resizePart(editor, size)));
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));
    lookThroughInspectionCamera(editor);
  }

  /** The scan and mount angles are typed in degrees, and Undo takes one back. */
  function editLidar(editor:UiDriver, at:String):Void {
    suite.narrate("Add a second LiDAR sensor and configure its scan start angle and field of view in degrees.");
    UsabilitySuite.press(editor, "LiDAR");
    UsabilitySuite.check(editor.fieldValue("Name") == "lidar 2", "the new LiDAR is the one selected" + at);
    for (field in ["Update rate (Hz)", "Noise σ (m)", "Noise seed"])
      UsabilitySuite.check(editor.find(field, AccessibilityRole.TextField) != null, 'a LiDAR has "$field"' + at);
    UsabilitySuite.commit(editor, "Start angle (°)", "-90");
    UsabilitySuite.commit(editor, "Field of view (°)", "180");
    UsabilitySuite.check(editor.fieldValue("Start angle (°)") == "-90"
      && editor.fieldValue("Field of view (°)") == "180",
      "the scan angles are kept in degrees" + at);
    suite.step("scan angles" + at);
    suite.narrate("Enter roll, pitch, and yaw mount angles to orient the LiDAR relative to its frame.");
    final angles = [["Roll (°)", "10"], ["Pitch (°)", "20"], ["Yaw (°)", "30"]];
    for (angle in angles) UsabilitySuite.commit(editor, angle[0], angle[1]);
    for (angle in angles)
      UsabilitySuite.check(editor.fieldValue(angle[0]) == angle[1], '"${angle[0]}" keeps what was typed' + at);
    suite.step("mount angles" + at);
    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(editor.fieldValue("Yaw (°)") == "0" && editor.fieldValue("Pitch (°)") == "20",
        "Undo takes back one angle only" + at);
    });
  }

  /** A name another sensor has is refused beside the field, and the sensor keeps its own. */
  function refuseDuplicateName(editor:UiDriver, at:String):Void {
    suite.narrate("Try renaming the sensor to lidar 1 to confirm duplicate names are refused beside the field.");
    final refusal = 'Another sensor is already named "lidar 1"';
    UsabilitySuite.commit(editor, "Name", "lidar 1");
    editor.reveal(refusal, AccessibilityRole.Text);
    UsabilitySuite.check(editor.find("lidar 2 · lidar", AccessibilityRole.Button) != null,
      "a refused name changes nothing" + at);
    suite.step("duplicate name refused" + at);
    UsabilitySuite.commit(editor, "Name", "rear");
    UsabilitySuite.check(editor.find(refusal) == null && editor.find("rear · lidar", AccessibilityRole.Button) != null,
      "a good name is taken and clears the refusal" + at);
  }

  /** An independent mount moves alone. Undo gives back the shared one, with what else it moves. */
  function changeMountOwnership(editor:UiDriver, at:String):Void {
    suite.narrate("Rename it to rear, then switch mount ownership to Independent frame so it moves alone.");
    UsabilitySuite.check(editor.fieldValue("Moves with") == "lidar 1", "a shared mount names what moves with it" + at);
    UsabilitySuite.choose(editor, "Mount ownership", "Independent frame");
    UsabilitySuite.check(editor.fieldValue("Moves with") == "No other sensor", "an independent mount moves alone" + at);
    suite.step("independent mount" + at);
    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(editor.fieldValue("Moves with") == "lidar 1", "Undo restores the shared mount" + at);
      editor.click("Redo", AccessibilityRole.Button);
      UsabilitySuite.check(editor.fieldValue("Moves with") == "No other sensor", "Redo separates it again" + at);
    });
  }

  /** A camera added here gives no image, so it says "mount only" and offers neither rate nor noise. */
  function addCameraMount(editor:UiDriver, at:String):Void {
    suite.narrate("Add a Camera mount to verify mount-only cameras omit rate and noise fields.");
    UsabilitySuite.press(editor, "Camera mount");
    editor.reveal("camera 3 · camera (mount only)", AccessibilityRole.Button);
    UsabilitySuite.check(editor.fieldValue("Output") == "None (mount only)", "the camera's output is none" + at);
    for (field in ["Update rate (Hz)", "Noise σ", "Noise σ (m)", "Noise seed"])
      UsabilitySuite.check(editor.find(field) == null, 'a camera mount has no "$field"' + at);
    suite.step("camera mount" + at);
  }

  /** Two sensors saved under one name are reported at the top of the panel, above everything, until one is renamed. */
  function repairDuplicateNames():Void {
    suite.closeEditor();
    final folder = suite.newFolder();
    final path = folder + "/sensors.materia";
    final session = app.project.ProjectDocumentSession(false);
    _ = SensorConfiguration.of(session).add("lidar");
    session.save(path);
    session.dispose();
    final saved = std.fs.Files.readText(path).unwrap();
    UsabilitySuite.check(saved.contains("lidar 2"), "the scene is saved with two LiDARs");
    std.fs.Files.writeText(path, saved.replace("lidar 2", "lidar 1")).unwrap();

    final editor = suite.launch(UiHostContext.detached(suite.fonts, suite.events));
    editor.openFile(path);
    editor.click("Sensors", AccessibilityRole.Tab);
    final problem = 'lidar 1: duplicate sensor name "lidar 1"';
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        if (i == 0)
          suite.narrate("Open a file with conflicting sensor names to see the diagnostic banner above settings.");
        UsabilitySuite.check(editor.visible(problem, AccessibilityRole.Text), "the duplicate name is reported" + at);
        UsabilitySuite.check(editor.require(problem).viewportBounds().y < editor.require("ROBOTS").viewportBounds().y,
          "the report is above the settings" + at);
        // The two sensors of one name are what this screen reports.
        suite.step("duplicate name reported" + at, ['button "lidar 1 · lidar"']);
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));
    UsabilitySuite.commit(editor, "Name", "front");
    UsabilitySuite.check(editor.find(problem) == null, "renaming one of them clears the report");
  }

  /** A generated machine's sensors come from its project, so none can be added here, and the panel says why. */
  function checkMachineSensors(editor:UiDriver, at:String):Void {
    suite.narrate("Open the mill project to verify sensors defined by a machine project stay read-only.");
    editor.click("Sensors", AccessibilityRole.Tab);
    editor.reveal("Sensors of this machine are defined in its project", AccessibilityRole.Text);
    for (kind in ["LiDAR", "IMU", "Camera mount"]) {
      UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, kind),
        '"$kind" cannot be added to a generated machine' + at);
    }
    UsabilitySuite.check(editor.find("Add robot configuration") == null,
      "no robot can be added to a generated machine" + at);
    suite.step("machine sensors" + at);
  }

  /** The camera docks, moves over the 3D view, and closes by its button and by Escape, at wide and narrow sizes. */
  function lookThroughInspectionCamera(editor:UiDriver):Void {
    UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]);
    editor.click("Simulate", AccessibilityRole.Button);
    // The scene card has a view picker of its own, named like the camera's.
    editor.click("Collapse scene controls", AccessibilityRole.Button);
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        for (escape in [false, true]) {
          final at = UsabilitySuite.resizePart(editor, size);
          if (i == 0) suite.narrate(escape
            ? "Reopen the docked inspection camera to verify closing with the Escape key."
            : "Switch to Simulate mode and open the inspection camera docked beside the viewport.");
          editor.click("Open inspection camera", AccessibilityRole.Button);
          UsabilitySuite.check(editor.visible("Inspection camera", AccessibilityRole.Tab),
            "Camera opens its panel" + at);
          suite.step("inspection camera docked" + at);
          if (i == 0) suite.narrate(escape
            ? "Float the camera again and zoom to its upper limit before pressing Escape."
            : "Move the inspection camera into floating picture-in-picture mode over the 3D scene.");
          UsabilitySuite.press(editor, "Picture in picture");
          UsabilitySuite.check(!editor.visible("Inspection camera", AccessibilityRole.Tab)
            && editor.visible("Close inspection camera", AccessibilityRole.Button),
            "the camera moves from its panel to the 3D view" + at);
          suite.step("picture in picture" + at);
          if (i == 0) suite.narrate(escape
            ? "Press Escape while zoomed in to dismiss the floating camera overlay cleanly."
            : "Click the Close inspection camera button to dismiss the floating camera overlay.");
          if (escape) {
            zoomToLimit(editor, size == UsabilitySuite.PART_WINDOWS[0], at);
            // Escape is the camera's while the focus is inside it, also when the button that had it is now disabled.
            editor.pressKey(UiKey.Escape);
          } else {
            editor.click("Close inspection camera", AccessibilityRole.Button);
          }
          UsabilitySuite.check(editor.find("Close inspection camera") == null
            && editor.find("Inspection camera", AccessibilityRole.Tab) == null,
            (escape ? "Escape" : "Close") + " closes the camera without docking it" + at);
          suite.step("inspection camera closed" + at);
        }
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));
  }

  /** Zooms in with the button, or out with the button and then the wheel, until that button is disabled. */
  static function zoomToLimit(editor:UiDriver, closer:Bool, at:String):Void {
    final button = closer ? "Zoom +" : "Zoom -";
    editor.click(button, AccessibilityRole.Button);
    if (closer) {
      for (_ in 0...20) {
        if (editor.enabled(button, AccessibilityRole.Button)) {
          editor.click(button,
            AccessibilityRole.Button);
        }
      }
    } else {
      editor.scroll("Inspection camera GPU view", 4000.0, AccessibilityRole.Image);
    }
    UsabilitySuite.check(!editor.enabled(button, AccessibilityRole.Button), '"$button" stops at its limit' + at);
  }

  /**
   * Breaks and repairs a building's Code, edits a material, and tells tabs apart and closes them all.
   *
   * The demo's building is a BIM model, which has no Code or materials, so this opens a project of two HXON buildings.
   */
  function codeTabsAndMaterialsImpl():Void {
    final folder = suite.newFolder();
    final project = folder + "/homes.project.hxon";
    final source = UsabilitySuite.readRepository(UsabilitySuite.BUILDING);
    for (name in ["north", "south"]) {
      std.fs.Files.createDirectory(folder + "/" + name).unwrap();
      std.fs.Files.writeText(folder + "/" + name + "/home.hxon", source).unwrap();
    }
    std.fs.Files.writeText(project, [
      'project "Homes" {',
      '  version = 1',
      '  root = "a1"',
      '  document "North" #a1 { kind = "building" source = "north/home.hxon" }',
      '  document "South" #b1 { kind = "building" source = "south/home.hxon" }',
      '}'
    ].join("\n")).unwrap();
    final editor = suite.launchDocument(folder, project);
    editor.click("Code", AccessibilityRole.Tab);
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        repairCode(editor, at);
        editMaterial(editor, at);
        lookThroughDrawings(editor, at);
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));
    closeEveryTab(editor, folder);
  }

  /** An error is shown and leads to its line; Undo removes it, and valid text brought back waits without an error. */
  function repairCode(editor:UiDriver, at:String):Void {
    suite.narrate("Open the Code tab for the building project to inspect synced HXON source text.");
    final code = "HXON source";
    final accepted = editor.fieldValue(code);
    UsabilitySuite.check(editor.visible("In sync", AccessibilityRole.Text)
      && !editor.enabled("Apply", AccessibilityRole.Button),
      "unchanged Code has nothing to apply" + at);
    suite.step("code" + at);

    suite.narrate("Rename the building and apply the valid change with Control Enter.");
    final renamed = accepted.replace("Apartment", "Studio");
    editor.replaceText(code, renamed);
    editor.pressKey(UiKey.Enter, UiModifier.Control);
    UsabilitySuite.check(editor.visible("In sync", AccessibilityRole.Text) && editor.fieldValue(code) == renamed,
      "Ctrl+Enter applies the text and adds no line" + at);

    suite.narrate("Introduce a syntax error to trigger the error banner, then jump directly to the failing line.");
    editor.replaceText(code, renamed + "\nlevel {");
    editor.pressKey(UiKey.Enter, UiModifier.Control);
    UsabilitySuite.check(editor.visible("Draft has errors", AccessibilityRole.Text), "a broken text says so" + at);
    suite.step("code error" + at);
    suite.narrate("Click the error banner to jump directly to the failing line while preserving your draft.");
    final error = UsabilitySuite.startingWith(editor, "Not applied: Line ");
    editor.click(error, AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible(error, AccessibilityRole.Button)
      && editor.fieldValue(code) == renamed + "\nlevel {",
      "going to the error's line keeps the message and the text" + at);
    suite.step("line of the error" + at);
    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(!editor.visible("Draft has errors") && editor.fieldValue(code) == renamed,
        "Undo brings the last good text back without an error" + at);

      restoreDraft(editor, renamed + "\n// checked", at);
      editor.click("Revert", AccessibilityRole.Button);
      UsabilitySuite.check(editor.visible("In sync", AccessibilityRole.Text) && editor.fieldValue(code) == renamed,
        "Revert drops the text that was brought back" + at);
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(editor.fieldValue(code) == accepted, "another Undo takes the applied edit back" + at);
    });
  }

  /** Valid text that Redo brings back is "Restored, not applied", which is no error. */
  function restoreDraft(editor:UiDriver, text:String, at:String):Void {
    // Code applies valid text by itself 0.4 s after the last key. On a machine so busy that this comes before the
    // Undo, there is no unapplied text to bring back, so it is typed again. Skip synthetic video pacing holds around
    // the type/Undo beat so frame encoding does not consume the 0.4 s debounce window.
    final attempt = () -> {
      for (_ in 0...5) {
        editor.replaceText("HXON source", text);
        editor.click("Undo", AccessibilityRole.Button);
        editor.click("Redo", AccessibilityRole.Button);
        if (!editor.visible("In sync", AccessibilityRole.Text)) break;
        editor.click("Undo", AccessibilityRole.Button);
      }
    };
    final recorder = editor.recorder;
    if (recorder != null) recorder.withoutPacing(attempt) else attempt();
    UsabilitySuite.check(editor.visible("Restored, not applied", AccessibilityRole.Text)
      && !editor.visible("Draft has errors"),
      "text that Redo brings back waits without an error" + at);
    UsabilitySuite.check(editor.fieldValue("HXON source") == text && editor.enabled("Apply", AccessibilityRole.Button),
      "the text is back and can be applied" + at);
    suite.step("restored text" + at);
  }

  /** Escape closes an unchanged form, asks before it loses a changed one, and a second Escape keeps that. */
  function editMaterial(editor:UiDriver, at:String):Void {
    suite.narrate("Open the material library to create a new material and verify unsaved change prompts.");
    final name = "Material name";
    final question = "Discard the unsaved changes to Test brick?";
    editor.click("Assemblies", AccessibilityRole.Button);
    UsabilitySuite.press(editor, "Material library");
    suite.step("material library" + at);
    UsabilitySuite.press(editor, "New material");
    editor.clickNode(editor.reveal(name, AccessibilityRole.TextField));
    editor.pressKey(UiKey.Escape);
    UsabilitySuite.check(editor.find(name, AccessibilityRole.TextField) == null,
      "Escape closes an unchanged form" + at);

    suite.narrate("Type a material name, press Escape to trigger the discard prompt, and press Escape to stay.");
    UsabilitySuite.press(editor, "New material");
    editor.replaceText(name, "Test brick");
    suite.step("material form" + at);
    suite.narrate("Press Escape on the modified form to verify the editor prompts before discarding changes.");
    editor.pressKey(UiKey.Escape);
    UsabilitySuite.check(editor.visible(question, AccessibilityRole.Text),
      "Escape asks before losing a changed form" + at);
    suite.step("unsaved material" + at);
    editor.pressKey(UiKey.Escape);
    UsabilitySuite.check(!editor.visible(question) && editor.fieldValue(name) == "Test brick",
      "a second Escape keeps the form" + at);
    suite.narrate("Leave the library, confirm discarding the draft material, and return to Properties.");
    UsabilitySuite.press(editor, "Assemblies");
    UsabilitySuite.check(editor.visible(question, AccessibilityRole.Text), "leaving the library asks too" + at);
    editor.click("Discard changes", AccessibilityRole.Button);
    UsabilitySuite.check(editor.find(name, AccessibilityRole.TextField) == null, "Discard ends the form" + at);
    UsabilitySuite.press(editor, "Properties");
    suite.step("back to properties" + at);
  }

  /** Every plan ribbon tab, the Inspector of a picked element, and each drawing view fit the window. */
  function lookThroughDrawings(editor:UiDriver, at:String):Void {
    suite.narrate("Switch to the 2D Plan tab and step through each drawing ribbon category in sequence.");
    editor.click("2D Plan", AccessibilityRole.Tab);
    // The ribbon opens on Model, and clicking the tab in front would collapse it.
    for (tab in ["Structure", "Modify", "Views", "LGS", "Model"]) {
      suite.narrate('Open the $tab ribbon tab to inspect its drafting tools and toolbar layout.');
      editor.click('Show $tab tools', AccessibilityRole.Button);
      suite.step("plan ribbon " + tab + at);
    }
    suite.narrate("Click a room directly on the plan to select it and inspect its element controls.");
    editor.click("2D floor plan", AccessibilityRole.Image);
    UsabilitySuite.check(editor.visible("Delete selected element", AccessibilityRole.Button),
      "a click on the plan picks a room" + at);
    suite.step("picked on the plan" + at);

    suite.narrate("Switch to Elevation view to confirm it clearly identifies the displayed facade.");
    UsabilitySuite.choose(editor, "Document view", "Elevation");
    UsabilitySuite.check(editor.visible("South elevation", AccessibilityRole.Image),
      "the elevation says which side it shows" + at);
    suite.step("elevation" + at);
    suite.narrate("Switch to Section view and apply an offset to inspect the labeled section cut.");
    UsabilitySuite.choose(editor, "Document view", "Section");
    editor.click("Apply section offset", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible("Section view", AccessibilityRole.Image), "the section has a name" + at);
    suite.step("section" + at);
    suite.narrate("Switch to Sheet view and create a new drawing sheet to verify sheet layout controls.");
    UsabilitySuite.choose(editor, "Document view", "Sheet");
    editor.click("New drawing sheet", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible("Drawing sheet view", AccessibilityRole.Image), "the sheet has a name" + at);
    suite.step("sheet" + at);
    suite.qaCheck(() -> editor.click("Undo", AccessibilityRole.Button));
    UsabilitySuite.choose(editor, "Document view", "Plan");
    editor.click("Code", AccessibilityRole.Tab);
  }

  /** Two files of one name show their folders, and closing the last tab leads to the Start page. */
  function closeEveryTab(editor:UiDriver, folder:String):Void {
    final alone = "Close home.hxon (Ctrl+W)";
    final north = "Close north/home.hxon (Ctrl+W)";
    final south = "Close south/home.hxon (Ctrl+W)";
    UsabilitySuite.check(editor.visible(alone, AccessibilityRole.Button), "one tab goes by its file name");
    suite.narrate("Open the second building with the same filename so both tabs display their parent folders.");
    editor.click("Documents", AccessibilityRole.Tab);
    suite.step("documents");
    suite.narrate("Open South from Documents so both identically named tabs display their parent folder paths.");
    editor.click("South", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible(north, AccessibilityRole.Button)
      && editor.visible(south, AccessibilityRole.Button),
      "two files of one name show their folders");
    editor.click("Code", AccessibilityRole.Tab);
    suite.step("second building");
    suite.narrate("Switch back to the first building tab to confirm both documents remain open.");
    editor.click(app.chrome.DocumentTabBar.compactPath(folder + "/north/home.hxon"), AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn("Code", AccessibilityRole.Tab) && editor.visible(north, AccessibilityRole.Button),
      "the first building is still open");
    suite.step("two tabs");
    suite.narrate("Close the second building tab so the remaining tab simplifies back to its filename.");
    editor.click(south, AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible(alone, AccessibilityRole.Button) && !editor.visible(south),
      "the tab that is left needs no folder");
    suite.step("one tab left");
    suite.narrate("Close the final document tab to return cleanly to the Start page.");
    editor.click(alone, AccessibilityRole.Button);
    UsabilitySuite.check(!editor.visible(alone) && editor.visible("EXAMPLES", AccessibilityRole.Text),
      "closing the last tab shows the Start page");
    suite.step("start page after the last tab");
  }

  /** Inserts extrusions, meets the locks of a part and a building, and takes a sheet through its cutting plan. */
  function extrusionsAndCuttingPlanImpl():Void {
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        suite.closeEditor();
        final editor = suite.launch(UiHostContext.detached(suite.fonts, suite.events));
        insertExtrusions(editor, UsabilitySuite.resizePart(editor, size));
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }

    suite.closeEditor();
    final part = suite.launch(UiHostContext.detached(suite.fonts, suite.events));
    UsabilitySuite.runFromPalette(part, "New part");
    checkExtrusionLock(part, "This document is a single part. Extrusions can be added to scene documents.",
      UsabilitySuite.SKETCH_PANEL_REPEATS);
    suite.closeEditor();
    final building = suite.launchPart(UsabilitySuite.BUILDING);
    building.click("Code", AccessibilityRole.Tab);
    checkExtrusionLock(building, "This document is a building. Extrusions can be added to scene documents.");

    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        suite.closeEditor();
        // The panel reads the plan beside the project, so the shipped one is never written to.
        final folder = suite.newFolder();
        final path = folder + "/mill.mtrg";
        MachineFixture.write(path);
        std.fs.Files.writeText(path + ".sheet.json",
          UsabilitySuite.readRepository(UsabilitySuite.CUTTING_PLAN)).unwrap();
        final editor = suite.launchDocument(folder, path);
        editor.waitFor("the project to open", _ -> editor.visible("Usability mill", AccessibilityRole.TreeItem));
        cutSheet(editor, UsabilitySuite.resizePart(editor, size));
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
  }

  /** A length waits for Enter or Update preview, and a part that cannot be built keeps saying so. */
  function insertExtrusions(editor:UiDriver, at:String):Void {
    suite.narrate("Open the Extrusion library from the command palette to insert structural profiles into a scene.");
    // The Inspector of an inserted part has a "Cut length (mm)" too; Machine in front leaves the library's alone.
    editor.click("Machine", AccessibilityRole.Tab);
    UsabilitySuite.runFromPalette(editor, "Extrusion library");
    UsabilitySuite.check(editor.enabled("Insert part", AccessibilityRole.Button), "a scene takes extrusions" + at);
    UsabilitySuite.check(!editor.enabled("Repeat last", AccessibilityRole.Button),
      "there is nothing to repeat yet" + at);
    suite.step("extrusion library" + at);
    final length = "Cut length (mm)";
    final update = "Update preview (Enter)";
    final failure = "Could not preview part: ";
    suite.narrate("Enter a zero length to verify invalid dimensions are refused before insertion.");
    editor.replaceText(length, "0");
    UsabilitySuite.check(editor.visible("Enter a positive cut length in mm.", AccessibilityRole.Text)
      && !editor.enabled("Insert part", AccessibilityRole.Button), "a length of zero is refused" + at);
    suite.step("refused length" + at);

    // Shorter than the modelling kernel's tolerance, so there is no solid to show.
    suite.narrate("Test a length below kernel tolerance to see the preview failure, then fix it with 250 mm.");
    editor.replaceText(length, "0.00000001");
    editor.click(update, AccessibilityRole.Button);
    UsabilitySuite.check(editor.shows(failure) && !editor.enabled("Insert part", AccessibilityRole.Button),
      "a part that cannot be built says so" + at);
    suite.step("preview failed" + at);
    suite.narrate("Enter a valid 250 millimeter length so the pending preview prompt appears until Enter is pressed.");
    editor.replaceText(length, "250");
    UsabilitySuite.check(editor.shows(failure) && editor.visible(update, AccessibilityRole.Button),
      "the failure stays until the new length is previewed" + at);
    suite.step("preview pending" + at);
    editor.pressKey(UiKey.Enter);
    UsabilitySuite.check(!editor.visible(update) && !editor.shows(failure), "Enter updates the preview" + at);

    suite.narrate("Insert the profile, repeat the exact same extrusion, and check both appear in the Hierarchy.");
    editor.click("Insert part", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible("Repeat last inserts: 20 × 20 · I5 · 250 mm", AccessibilityRole.Text),
      "after an insertion, the library says what Repeat last adds" + at);
    editor.click("Repeat last", AccessibilityRole.Button);
    suite.step("part repeated" + at);
    editor.click("Hierarchy", AccessibilityRole.Tab);
    UsabilitySuite.check(insertedExtrusions(editor) == 2, "both parts are in the scene" + at);
    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(insertedExtrusions(editor) == 1, "one Undo takes the repeated part back" + at);
    });
  }

  static function insertedExtrusions(editor:UiDriver):Int
    return [for (row in editor.hierarchyRows()) if (row == "I5-1x1-L250" || row.startsWith("I5-1x1-L250 ")) row].length;

  /** A document that takes no extrusion says which kind it is, and offers a new scene instead. */
  function checkExtrusionLock(editor:UiDriver, reason:String, ?repeats:Array<String>):Void {
    suite.narrate("Verify that single parts and buildings explain why extrusions are locked to scene documents.");
    UsabilitySuite.runFromPalette(editor, "Extrusion library");
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        UsabilitySuite.check(editor.visible(reason, AccessibilityRole.Text), 'the library says "$reason"' + at);
        UsabilitySuite.check(!editor.enabled("Insert part", AccessibilityRole.Button)
          && !editor.enabled("Repeat last", AccessibilityRole.Button) && editor.enabled("New scene",
          AccessibilityRole.Button), "only a new scene is offered" + at);
        suite.step("extrusions locked" + at, repeats);
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
  }

  /** Allocate, Release and the inline confirmation each show at once, and Undo and Redo follow. */
  function cutSheet(editor:UiDriver, at:String):Void {
    suite.narrate("Open a project with a cutting plan to review sheet allocation and completion controls.");
    final confirm = "Confirm completed cutting…";
    editor.click("Inspector", AccessibilityRole.Tab);
    editor.reveal("Cut planning", AccessibilityRole.Text);
    // The plan has a history of its own, and until its first edit its buttons are named like the toolbar's.
    suite.step("cutting plan" + at, ['button "Undo"', 'button "Redo"']);
    suite.narrate("Choose a measured stock sheet, allocate it, and release it to update available actions.");
    UsabilitySuite.press(editor, "Show operations");
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Allocate")
      && !UsabilitySuite.isEnabledAfterReveal(editor, "Release"),
      "no sheet is chosen yet" + at);
    UsabilitySuite.choose(editor, "Stock sheet", "sheet-001 · available · measured 2440 × 1220 mm");

    UsabilitySuite.press(editor, "Allocate");
    UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, "Release")
      && UsabilitySuite.isEnabledAfterReveal(editor, confirm),
      "allocating offers Release and the cut at once" + at);
    suite.step("sheet allocated" + at);
    UsabilitySuite.press(editor, "Release");
    UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Release")
      && !UsabilitySuite.isEnabledAfterReveal(editor, confirm),
      "releasing takes them away at once" + at);
    suite.qaCheck(() -> {
      UsabilitySuite.press(editor, UsabilitySuite.startingWith(editor, "Undo: "));
      UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, "Release"),
        "Undo allocates the sheet again" + at);
      UsabilitySuite.press(editor, UsabilitySuite.startingWith(editor, "Redo: "));
      UsabilitySuite.check(!UsabilitySuite.isEnabledAfterReveal(editor, "Release"),
        "Redo releases it again" + at);
    });

    suite.narrate("Allocate the sheet again, preview the cut confirmation prompt, and cancel safely.");
    UsabilitySuite.press(editor, "Allocate");
    UsabilitySuite.press(editor, confirm);
    editor.reveal("Record this cut as finished?", AccessibilityRole.Text);
    suite.step("cut confirmation" + at);
    UsabilitySuite.press(editor, "Cancel");
    UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, confirm)
      && !UsabilitySuite.isEnabledAfterReveal(editor, "Revert last cut"),
      "Cancel records nothing" + at);
    suite.narrate("Confirm and record the finished cut so it switches to offering Revert last cut.");
    UsabilitySuite.press(editor, confirm);
    UsabilitySuite.press(editor, "Record cut");
    UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, "Revert last cut")
      && !UsabilitySuite.isEnabledAfterReveal(editor, confirm),
      "a recorded cut can be reverted, and not recorded again" + at);
    suite.step("cut recorded" + at, ['button "Redo"']);
  }
}
