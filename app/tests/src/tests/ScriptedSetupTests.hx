package tests;

import app.Present;
import app.core.testing.UiQuery;
import haxeon.ui.ResolvedLayoutItem;
import materia.machine.sim.ui.SensorConfiguration;

import app.EditorApp;
import app.persistence.SceneCodec;
import app.project.ProjectDocumentSession;
import app.project.ScriptedScenes;
import app.project.ScriptedScenes.ScriptMaterialization;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.robot.behavior.HoldJointBehavior;
import materia.robot.behavior.WorldBehaviorRunner;
import materia.robot.model.Sensor;
import materia.robot.recording.McapRecordingReader;
import materia.robot.recording.McapRobotRecording;
import materia.robot.recording.ReplayRobot;
import materia.robot.world.RobotWorld;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.ScriptOverrides;
import materia.machine.sim.ui.ScriptOwnership;
import materia.machine.sim.ui.ScriptedSetup;
import materia.machine.sim.ui.SetupScript;
import materia.machine.sim.ui.SetupScriptRegistry;
import materia.machine.sim.ui.TwoRobotSetupScript;

private class FailingReloadScript implements SetupScript {
  public function new() {}
  public function reference():String return TwoRobotSetupScript.REFERENCE;
  public function version():Int return 2;
  public function evaluate(output:ScriptedSetup):Void throw "deliberate setup failure";
}

class ScriptedSetupTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  public static function main():Int {
    try {
      run();
      println("Scripted setup tests passed");
      return 0;
    } catch (error:Exception) {
      println("Scripted setup tests failed: " + '$error');
      return 1;
    }
  }

  static function sensorsOf(built:ScriptMaterialization):SensorConfiguration
    return Present.of(built.sensors as? SensorConfiguration);

  public static function run():Void {
    final session = ProjectDocumentSession();
    final setup = session.openScript(TwoRobotSetupScript.REFERENCE);
    check(sensorsOf(setup).configuredRobotIds().length == 2, "script creates two stable robots");
    final lidar:Sensor = Present.of(sensorsOf(setup).selected());
    check(lidar != null && lidar.frame != null && lidar.frame.link.id == "arm",
      "script attaches LiDAR to its articulated link");
    final ownership:ScriptOwnership = Present.of(session.scriptOwnership as? ScriptOwnership);
    check(ownership != null && ownership.document == session.document
      && setup.scene.document == session.document && setup.sensors.document == session.document,
      "script overrides, scene and sensors share the project history instance");
    check(ownership != null && ownership.sensorRateOrigin(sensorsOf(setup).robotId, lidar.id) == "script",
      "inspector reports the script value origin");
    ownership.setOverridesEnabled(true);
    ownership.setSensorRate(sensorsOf(setup).robotId, lidar.id, 33.0);
    check(session.document.undo(), "project undo reaches the script sensor override");
    final undoneOverride = session.refreshScriptOverrides();
    final restoredSensor:Sensor = Present.of(sensorsOf(undoneOverride).selected());
    check(restoredSensor != null && restoredSensor.updateRate != 33.0,
      "undo rematerializes the script baseline without its last override");
    check(session.document.redo(), "project redo restores the script sensor override");
    var overridden = session.refreshScriptOverrides();
    var overriddenLidar:Sensor = Present.of(sensorsOf(overridden).selected());
    check(overriddenLidar.updateRate == 33.0 && ownership.sensorRateOrigin(sensorsOf(overridden).robotId,
      overriddenLidar.id) == "override",
      "stable-ID sensor rate override materializes independently of script data");
    final sensorTarget = sensorsOf(overridden).robotId + "/" + overriddenLidar.id;
    ownership.setOverride(sensorTarget, "noiseStddev", "number", 0.125);
    ownership.setOverride(sensorTarget, "rayCount", "integer", 17);
    ownership.setOverride(sensorTarget, "maxRange", "number", 8.5);
    ownership.setOverride(sensorTarget, "startAngleRadians", "number", -1.2);
    ownership.setOverride(sensorTarget, "fieldOfViewRadians", "number", 2.4);
    ownership.setOverride(sensorTarget, "mount.position", "vector", [0.6, 0.1, 0.2]);
    ownership.setOverride(sensorTarget, "mount.rotation", "vector", [0.0, 0.0, 0.0, 1.0]);
    ownership.setOverride("materia/robot", "position", "vector", [-2.0, 0.5, 0.0]);
    ownership.setOverride("moving-obstacle", "dimensions", "vector", [1.0, 1.5, 2.0]);
    ownership.setOverride("moving-obstacle", "collisionEnabled", "boolean", false);
    ownership.setOverride(ScriptOverrides.SIMULATION_TARGET, "timestep", "number", 0.02);
    ownership.setOverride(ScriptOverrides.SIMULATION_TARGET, "backend", "integer", ApplicationSimulation.DETERMINISTIC);
    final retainedScene = session.scene;
    final retainedGeneration = session.generation;
    overridden = session.refreshScriptOverrides();
    check(session.scene == retainedScene && session.generation == retainedGeneration,
      "script override refresh retains the scene and editor generation");
    overriddenLidar = Present.of(sensorsOf(overridden).selected());
    final obstacle = overridden.scene.records()[0];
    final overriddenFrame:materia.robot.model.Frame = Present.of(overriddenLidar.frame);
    check(overriddenLidar.noiseStddev == 0.125
      && overriddenLidar.rayCount == 17 && overriddenLidar.maxRange == 8.5 && overriddenLidar.startAngleRadians == -1.2
      && overriddenLidar.fieldOfViewRadians == 2.4 && overriddenFrame != null && overriddenFrame.position[0] == 0.6,
      "typed sensor and mount overrides materialize");
    check(sensorsOf(overridden).robotPosition("materia/robot")[0] == -2.0, "stable robot pose override materializes");
    check(obstacle.width == 1.0 && obstacle.height == 1.5 && !obstacle.collisionEnabled,
      "typed environment overrides materialize");
    check(overridden.backend == ApplicationSimulation.DETERMINISTIC && overridden.timestep == 0.02,
      "typed simulation overrides materialize");
    check(ownership.origin(sensorTarget,
      "noiseStddev") == "override" && ownership.origin(sensorTarget, "noiseSeed") == "script",
      "origin is reported per property");

    if (!std.fs.Files.metadata("build").isOk()) std.fs.Files.createDirectory("build").unwrap();
    final directory = "build/scripted-setup-" + std.random.Random.fromEntropy().int(100000000);
    std.fs.Files.createDirectory(directory).unwrap();
    final path = directory + "/scene.materia";
    session.save(path);
    final encoded = std.json.Json.parse(std.fs.Files.readText(path).unwrap()).unwrap().asObject();
    check(std.crypto.Sha256.digest(std.bytes.Bytes.ofString("abc")).toHex()
      == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
      "script content hash matches SHA-256 known vector");
    check(materia.project.CanonicalJson.digest({b: 1, a: 2})
      == materia.project.CanonicalJson.digest({a: 2, b: 1, extra: null}),
      "script content identity uses CanonicalJson (ignores key order and null fields)");
    final identity = encoded?.object("script");
    final configSha = identity?.string("configurationSha256");
    check(identity != null && identity.string("packageId") == "materia.examples"
      && identity.string("sourceSha256") == SetupScriptRegistry.TWO_ROBOT_SOURCE_SHA256
      && configSha == ownership.configurationSha256 && configSha != null && configSha.trim().codePointCount() == 64,
      "script documents persist package, source, and configuration identities");
    final encodedObjects = encoded?.array("objects");
    final encodedSensors = encoded?.field("sensors");
    check(encodedObjects != null && encodedObjects.length == 0
      && (encodedSensors == null || encodedSensors.match(std.json.JsonValue.Null)),
      "script document saves a reference and overrides without an editable configuration copy");
    final reopened = ProjectDocumentSession();
    reopened.open(path);
    final reopenedLidar:Sensor = Present.of(SensorConfiguration.of(reopened).selected());
    check(reopened.scriptOwnership != null && reopenedLidar.updateRate == 33.0
      && reopenedLidar.noiseStddev == 0.125 && reopened.scene.records()[0].width == 1.0,
      "typed script overrides survive reopen");
    check(reopenedLidar.frame != null
      && reopenedLidar.frame.link.id == "arm" && reopenedLidar.frame.position[0] == 0.6 && reopenedLidar.rayCount == 17,
      "scripted sensor identity, link mount, and ray count survive reopen");
    final incompatible = std.json.Json.parse(std.fs.Files.readText(path).unwrap()).unwrap().asObject();
    final incompatScript = incompatible?.object("script");
    if (incompatible == null || incompatScript == null) throw "expected saved script document";
    final scriptFields = [for (f in incompatScript) if (f.name != "configurationSha256") f];
    scriptFields.push(std.json.JsonField("configurationSha256",
      std.json.JsonValue.Text("0000000000000000000000000000000000000000000000000000000000000000")));
    final rootFields = [for (f in incompatible)
      f.name == "script" ? std.json.JsonField("script",
      std.json.JsonValue.Object(std.json.JsonObject.of(scriptFields))) : f];
    final incompatiblePath = directory + "/incompatible.materia";
    std.fs.Files.writeText(incompatiblePath,
      std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of(rootFields)))).unwrap();
    reopened.open(incompatiblePath);
    final mismatchLidar:Sensor = Present.of(SensorConfiguration.of(reopened).selected());
    final reopenedOwnership = reopened.scriptOwnership;
    check(reopenedOwnership != null
      && (reopenedOwnership as? ScriptOwnership)?.identityMismatch != null && mismatchLidar.updateRate == 33.0,
      "script identity mismatch stays open with a diagnostic and valid overrides");

    final legacy = '{"format":"materia.scene","version":2,"objects":[],"sensors":null,"script":{'
      + '"reference":"${TwoRobotSetupScript.REFERENCE}","version":1,"overridesEnabled":true,'
      + '"overrides":[{"targetId":"$sensorTarget","property":"updateRate","value":44.0}]}}';
    final migrated:materia.project.scene.ScriptOwnershipRecord = Present.of(SceneCodec.decodeScript(legacy));
    check(migrated.overrideVersion == ScriptOverrides.VERSION && migrated.overrides[0].kind == "number",
      "legacy numeric overrides migrate to the versioned typed contract");

    final stale = ScriptOwnership(TwoRobotSetupScript.REFERENCE,
      {
        reference: TwoRobotSetupScript.REFERENCE,
        version: 1,
        overrideVersion: ScriptOverrides.VERSION,
        overridesEnabled: true,
        overrides: [{
          targetId: "materia/robot/deleted-sensor",
          property: "updateRate",
          kind: "number",
          encodedValue: "7"
        }]
      });
    final staleSetup = ScriptedScenes.materialize(stale);
    check(stale.diagnostics.length == 1 && stale.diagnostics[0].contains("deleted-sensor"),
      "deleted stable IDs are reported without applying an override elsewhere");
    check(stale.removeStaleOverrides() && stale.staleOverrides.length == 0,
      "stale overrides can be explicitly removed with undo history");
    staleSetup.scene.dispose();
    staleSetup.sensors.dispose();
    stale.dispose();

    final world = RobotWorld();
    final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    ownership.revertTarget(ScriptOverrides.SIMULATION_TARGET);
    session.refreshScriptOverrides();
    simulation.setBackend(ownership.backend());
    simulation.setTimestep(ownership.timestep());
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene),
      "script configuration rebuilds headlessly");
    check(simulation.backend == ApplicationSimulation.MUJOCO && simulation.timestep == 0.01,
      "headless instantiation reproduces the script simulation settings");
    final recordingPath = directory + "/scripted.mcap";
    final writer = McapRobotRecording(recordingPath, 1024 * 1024, false);
    for (_ in 0...9) simulation.step();
    final observed = simulation.snapshot();
    for (robotId in ["materia/robot", "materia/robot-b"]) {
      final robot = observed.robot(robotId);
      check(robot != null && Present.of(world.robot(robotId)).streams().latestFrames().length == 3,
        "scripted robots publish all configured sensors");
      if (robot != null) {
        writer.recordSnapshot(robot);
        for (frame in Present.of(world.robot(robotId)).streams().latestFrames()) writer.recordSensor(robotId, frame);
      }
    }
    writer.close();
    final loaded = McapRecordingReader.load(recordingPath);
    for (robotId in ["materia/robot", "materia/robot-b"]) {
      final original = observed.robot(robotId);
      final replay = ReplayRobot(robotId, loaded);
      check(original != null && replay.snapshot().id == robotId, "MCAP replay selects the scripted robot by stable ID");
      if (original != null) {
        final expected = Present.of(world.robot(robotId)).streams().latestFrames();
        final actual = replay.streams().latestFrames();
        check(actual.length == expected.length, "MCAP replay preserves the scripted sensor count");
        for (index in 0...expected.length) {
          check(actual[index].sensorId == expected[index].sensorId
            && actual[index].linkId == expected[index].linkId
            && actual[index].mountPosition.get(0) == expected[index].mountPosition.get(0)
            && std.Int64.compare(actual[index].sequence,
            expected[index].sequence) == 0 && std.Int64.compare(actual[index].sourceTimestampNs,
            expected[index].sourceTimestampNs) == 0 && actual[index].values.length == expected[index].values.length,
            "MCAP replay preserves sensor IDs, owning links, mounts, and measurements");
        }
        for (index in 0...expected.length) {
          for (sample in 0...expected[index].values.length) {
            check(actual[index].values.get(sample) == expected[index].values.get(sample),
              "MCAP replay preserves each scripted sensor measurement");
          }
        }
      }
      final liveAdapter = world.robot(robotId);
      check(liveAdapter != null && WorldBehaviorRunner(HoldJointBehavior(0, 0.25)).update(liveAdapter) == 1,
        "scripted behavior produces a command from live simulation observations");
      check(WorldBehaviorRunner(HoldJointBehavior(0,
        0.25)).update(replay) == 1 && replay.generatedCommands.commands.length == 1 && loaded.commands.length == 0,
        "the same behavior consumes replay observations without altering historical commands");
      replay.close();
    }
    final keepRecording = std.process.Environment.variable("MATERIA_KEEP_SCRIPT_MCAP") == "1";
    if (keepRecording) {
      println("Materia scripted MCAP fixture: " + recordingPath);
    }
    else {
      std.fs.Files.delete(recordingPath).unwrap();
      final recordingStatusPath = recordingPath + ".incomplete.status";
      if (std.fs.Files.metadata(recordingStatusPath).isOk()) std.fs.Files.delete(recordingStatusPath).unwrap();
    }
    simulation.start();
    final generation = session.generation;
    SetupScriptRegistry.register(TwoRobotSetupScript.REFERENCE,
      () -> FailingReloadScript(),
      SetupScriptRegistry.identity(TwoRobotSetupScript.REFERENCE));
    var failed = false;
    try session.reloadScript() catch (_:Exception) failed = true;
    check(failed && session.generation == generation && simulation.isRunning(),
      "failed reload preserves both published configuration and running simulation");
    SetupScriptRegistry.register(TwoRobotSetupScript.REFERENCE,
      () -> TwoRobotSetupScript(),
      SetupScriptRegistry.identity(TwoRobotSetupScript.REFERENCE));

    simulation.dispose();
    world.close();
    reopened.dispose();
    session.dispose();
    inspectorInteraction(directory);
    if (!keepRecording && std.process.Environment.variable("MATERIA_KEEP_INSPECTOR_WORKSPACE") != "1") {
      if (std.fs.Files.removeTree(std.fs.Path.of(directory)) is Err(error)) {
        throw 'Could not remove $directory: $error';
      }
    }
  }

  static function inspectorInteraction(directory:String):Void {
    final workspacePath = directory + "/workspace.json";
    final fontPath = TestPaths.font();
    check(std.fs.Files.metadata(fontPath).isOk(), "scripted inspector test font is available");
    final fonts = FontCollection.create();
    fonts.add(fontPath);
    final editor = EditorApp(fonts, workspacePath, null, {setupScript: TwoRobotSetupScript.REFERENCE});
    editor.workspace.activate("sensors");
    final frame = LayoutFrame(1320.0, 900.0);
    final root = editor.submit(frame);
    final sensorPanel:RenderNode = Present.of(sensorPane(root));
    check(sensorPanel != null && sensorPanel.resolved != null, "Sensors pane is laid out");
    final sensorBounds:ResolvedLayoutItem = Present.of(sensorPanel.resolved);
    final sensorRight = sensorBounds.x + sensorBounds.width;
    check(checkTextFieldsFit(root, sensorRight, frame.width) >= 3,
      "scripted scene property fields are present and fit the inspector");
    for (key in [
      "Reload script",
      "Enable overrides",
      "Revert simulation",
      "Remove stale",
      "Sensors: Undo",
      "Sensors: Redo",
      "Apply",
      "Run",
      "Sensors: Pause",
      "Sensors: Reset",
      "Sensors: Stop"
    ]) {
      final button = sensorAction(root, key);
      final placed = button?.resolved;
      check(placed != null && placed.x >= 0 && placed.x + placed.width <= sensorRight + 0.01,
        "scripted inspector actions fit the default Sensors pane: " + key);
    }
    click(editor, frame, "Enable overrides");
    final ownership:ScriptOwnership = Present.of(editor.session.scriptOwnership as? ScriptOwnership);
    check(ownership.overridesEnabled, "inspector enables stable-ID overrides");
    click(editor, frame, "Rate +1 Hz");
    final selected:Sensor = Present.of(SensorConfiguration.of(editor.session).selected());
    check(selected.updateRate == 21.0 && ownership.sensorRateOrigin("materia/robot", selected.id) == "override",
      "inspector changes one scripted sensor rate");
    click(editor, frame, "Apply");
    // Apply prepares on a worker; pump frames until the UI installs its completed candidate.
    final deadline = std.time.Clock.unixTime() + 30;
    while (editor.openingProject() && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      editor.submit(frame);
      std.time.Clock.sleep(0.001);
    }
    check(!editor.openingProject() && ApplicationSimulation.of(editor).isActive()
      && ApplicationSimulation.of(editor).simulatedRobotIds().length == 2,
      "inspector applies both scripted robots to the shared simulation: "
      + ApplicationSimulation.of(editor).error);
    click(editor, frame, "Run");
    check(ApplicationSimulation.of(editor).isRunning(), "inspector starts the scripted simulation");
    click(editor, frame, "Sensors: Pause");
    check(ApplicationSimulation.of(editor).isActive()
      && !ApplicationSimulation.of(editor).isRunning(),
      "inspector pause preserves the current simulation");
    click(editor, frame, "Sensors: Reset");
    check(ApplicationSimulation.of(editor).isActive()
      && !ApplicationSimulation.of(editor).isRunning(),
      "inspector reset restores the simulation without returning to design mode");
    editor.dispose();
    fonts.dispose();
    if (std.process.Environment.variable("MATERIA_KEEP_INSPECTOR_WORKSPACE")
      == "1") {
      println("Materia scripted inspector workspace: " + std.fs.Files.canonical(workspacePath).unwrap().toString());
    }
    else if (std.fs.Files.metadata(workspacePath).isOk()) std.fs.Files.delete(workspacePath).unwrap();
  }

  static function click(editor:EditorApp, frame:LayoutFrame, key:String):Void {
    var button:RenderNode = Present.of(sensorAction(editor.submit(frame), key));
    check(button != null && button.resolved != null, "inspector action exists: " + key);
    var bounds = Present.of(button.resolved).clippedViewportBounds();
    for (_ in 0...8) {
      if (bounds.width > 0 && bounds.height > 0) break;
      final location:ResolvedLayoutItem = Present.of(button.resolved);
      // Scroll over the button's own pane: starting the simulation moves the Sensors panel to another dock.
      editor.ui.scroll(location.x + location.width / 2.0, 500.0, 0.0, location.y >= frame.height ? 250.0 : -250.0);
      button = Present.of(sensorAction(editor.submit(frame), key));
      bounds = Present.of(button.resolved).clippedViewportBounds();
    }
    check(bounds.width > 0 && bounds.height > 0, "inspector action is visible: " + key);
    final x = bounds.x + bounds.width / 2;
    final y = bounds.y + bounds.height / 2;
    editor.ui.pointerDown(x, y, 0);
    editor.ui.pointerUp(x, y, 0);
    editor.submit(frame);
  }

  /** The Sensors pane: the scroll area its SENSORS heading is shown in. */
  static function sensorPane(root:RenderNode):Null<RenderNode> {
    final heading = UiQuery.find(root, "SENSORS", AccessibilityRole.Text);
    return heading == null ? null : UiQuery.ancestor(heading, AccessibilityRole.ScrollArea);
  }

  /**
   * The Sensors pane's button with the accessible name `label`. The actions the toolbar has too are named after the
   * pane, such as "Sensors: Undo".
   */
  static function sensorAction(root:RenderNode, label:String):Null<RenderNode> {
    final pane = sensorPane(root);
    return pane == null ? null : UiQuery.find(pane, label, AccessibilityRole.Button);
  }

  static function checkTextFieldsFit(node:RenderNode, sensorRight:Float, viewportWidth:Float):Int {
    final bounds = node.resolved;
    var count = 0;
    if (node.styleType == "text-field" && bounds != null && bounds.visible && bounds.width > 0) {
      final paneRight = bounds.x < sensorRight ? sensorRight : viewportWidth;
      check(bounds.x >= 0.0 && bounds.x + bounds.width <= paneRight + 0.01,
        "scripted inspector field fits its pane: " + UiQuery.describe(node));
      count++;
    }
    for (child in node.children) count += checkTextFieldsFit(child, sensorRight, viewportWidth);
    return count;
  }
}
