package tests;

import app.EditorApp;
import app.Present;
import app.chrome.ExampleCatalog;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.sim.ui.SensorConfiguration;
import materia.project.CanonicalJson;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.text.StringBuilder;

/** Optional prepared-asset integration check, using the actual project loader and simulator. */
class ReferenceArmsApplicationTests {
  static function digest(path:String):String {
    final hash = std.crypto.Sha256.digest(std.fs.Files.read(path).unwrap());
    final out = StringBuilder();
    for (i in 0...hash.length) out.append(std.text.Format.hex(hash.get(i), 2));
    return out.toString();
  }
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw message;
  }
  static function checkBrakedReference():Void {
    final root = materia.project.scene.RepositoryFiles.resolve("manufacturing/machine/examples/reference-arms");
    final path = root + "/build/arm-design/zeroerr-braked.mtrg";
    final loaded = MachineArtifacts.sourceLoader().load(path, SkipExtensions);
    check(loaded.robotMotions == null || loaded.robotMotions.length == 0, "Inspection must have no motion program");
    final editor = EditorApp(null, root + "/build/braked-test-workspace.json", null, {demo: true});
    try {
      editor.session.openGeneratedProject(loaded, path);
      check(materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
        editor.scene,
        Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT))),
        "Brake-held rebuild: " + materia.machine.sim.ui.ApplicationSimulation.of(editor).error);
      final ids = materia.machine.sim.ui.ApplicationSimulation.of(editor).snapshot().robotIds();
      check(ids.length == 1, "Inspection needs one robot");
      final initial = materia.machine.sim.ui.ApplicationSimulation.of(editor).snapshot().robot(ids[0]);
      if (initial == null) throw "Missing inspection robot";
      final before = initial.positions.toArray();
      var maximumDrift = 0.0;
      for (_ in 0...6000) {
        materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
        final observed = materia.machine.sim.ui.ApplicationSimulation.of(editor).snapshot().robot(ids[0]);
        if (observed == null) throw "Missing inspection observation";
        check(observed.faultCode == 0, "Brake-held simulation must remain fault-free");
        final q = observed.positions.toArray();
        for (i in 0...q.length) maximumDrift = Math.max(maximumDrift, Math.abs(q[i] - before[i]));
      }
      check(maximumDrift < 0.005, "Applied brakes must hold pose for 60 seconds: " + maximumDrift);
      editor.dispose();
      println("Brake-held application scene: 60 seconds; maximum joint drift=" + maximumDrift + " rad");
    } catch (error:Exception) {
      editor.dispose();
      throw error;
    }
  }

  static function checkSlowReference():Void {
    final root = materia.project.scene.RepositoryFiles.resolve("manufacturing/machine/examples/reference-arms");
    final path = root + "/build/arm-design/zeroerr-slow.mtrg";
    final loaded = MachineArtifacts.sourceLoader().load(path, SkipExtensions);
    final editor = EditorApp(null, root + "/build/slow-test-workspace.json", null, {demo: true});
    defer editor.dispose();
    editor.session.openGeneratedProject(loaded, path);
    check(materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
      editor.scene,
      Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT))),
      "Slow preview rebuild: " + materia.machine.sim.ui.ApplicationSimulation.of(editor).error);
    final ids = materia.machine.sim.ui.ApplicationSimulation.of(editor).snapshot().robotIds();
    check(ids.length == 1, "Expected one reference arm");
    final robot = materia.machine.sim.ui.ApplicationSimulation.of(editor).world.robot(ids[0]);
    if (robot == null) throw "Missing reference robot";
    final program = materia.machine.process.program.MachineProgramSessionProvider
      .player(materia.machine.sim.ui.ApplicationSimulation.of(editor));
    if (program == null) throw "Missing single-pass program";
    var maximumMotion = 0.0;
    var maximumSpeed = 0.0;
    var maximumEffort = 0.0;
    var released = false;
    var finishedAt = -1;
    final initial = robot.snapshot().positions.toArray();
    final samples:Array<{
      t:Float,
      q:Array<Float>,
      velocity:Array<Float>,
      effort:Array<Float>,
      brakeReleased:Array<Float>
    }> = [];
    for (i in 0...2000) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      final state = robot.snapshot();
      final q = state.positions.toArray();
      final v = state.velocities.toArray();
      final effort = state.efforts.toArray();
      check(state.faultCode == 0, "Slow move fault " + state.faultCode);
      check(program.failure == null, "Slow program: " + program.failure);
      maximumMotion = Math.max(maximumMotion, q[1] - initial[1]);
      for (x in v) maximumSpeed = Math.max(maximumSpeed, Math.abs(x));
      for (x in effort) maximumEffort = Math.max(maximumEffort, Math.abs(x));
      final contacts = [for (sensor in state.sensors.toArray()) if (sensor.kind
        == "brake_released") sensor.values.toArray()[0]];
      if (contacts.length == 6 && [for (x in contacts) if (x == 1) x].length == 6) released = true;
      if (i % 10 == 0) samples.push({t: (i + 1) * 0.01, q: q, velocity: v, effort: effort, brakeReleased: contacts});
      if (program.passes == 1 && finishedAt < 0) finishedAt = i;
      if (finishedAt >= 0 && i - finishedAt >= 100) break;
    }
    check(released, "All six release contacts must acknowledge");
    check(program.passes == 1, "One out-and-back pass must complete");
    check(maximumMotion > 4 * Math.PI / 180 && maximumMotion < 6 * Math.PI / 180,
      "J2 must execute the 5 degree excursion");
    check(maximumSpeed < 2.5 * Math.PI / 180, "Measured speed must remain slow: " + maximumSpeed);
    final returned = robot.snapshot().positions.toArray();
    for (j in 0...returned.length) {
      check(Math.abs(returned[j] - initial[j]) < 0.005,
        "Must return to inspection pose");
    }
    // Exercise the existing latched power-off handoff only after the move has stopped.
    robot.stop(materia.robot.core.StopMode.Normal);
    for (_ in 0...100) materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
    robot.stop(materia.robot.core.StopMode.Emergency);
    for (_ in 0...100) materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
    final parked = robot.snapshot();
    final parkedQ = parked.positions.toArray();
    final contacts = [for (sensor in parked.sensors.toArray()) if (sensor.kind
      == "brake_released") sensor.values.toArray()[0]];
    check(contacts.length == 6 && [for (x in contacts) if (x == 0) x].length == 6,
      "Power-off must confirm all brakes applied");
    var drift = 0.0;
    for (_ in 0...1000) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      final state = robot.snapshot();
      final q = state.positions.toArray();
      check(state.faultCode == 0, "Parked arm must remain fault-free");
      for (j in 0...q.length) drift = Math.max(drift, Math.abs(q[j] - parkedQ[j]));
      for (x in state.efforts.toArray()) check(Math.abs(x) < 1e-6, "Motor effort must be off after brake handoff");
    }
    check(drift < 1e-5, "Brakes must retain parked pose");
    std.fs.Files.writeText(root + "/build/arm-design/zeroerr-slow-review.json",
      std.json.Json.print(CanonicalJson.toJsonValue({
        scope: "Simulation only, 1 kg comparison tool, nominal-100 ratings and simulator servo defaults; no hardware qualification",
        passes: program.passes,
        maxMotionRad: maximumMotion,
        maxSpeedRadS: maximumSpeed,
        maxEffortNm: maximumEffort,
        parked10SecondDriftRad: drift,
        brakesApplied: contacts,
        samples: samples
      }),
      "  ")).unwrap();
    println("One slow J2 out-and-back passed; max speed="
      + maximumSpeed + " rad/s; parked drift=" + drift + " rad");
  }

  public static function main():Void {
    if (std.process.Environment.arguments().contains("--slow-reference")) {
      checkSlowReference();
      return;
    }
    if (std.process.Environment.arguments().contains("--braked-reference")) {
      checkBrakedReference();
      return;
    }
    final root = materia.project.scene.RepositoryFiles.resolve("manufacturing/machine/examples/reference-arms");
    final entry = ExampleCatalog.find("reference-arms");
    check(entry != null, "Reference library must appear in the application catalogue");
    check(ExampleCatalog.find("arm-comparison") != null, "Comparison must appear in the application catalogue");
    final reports:Array<{model:String, parts:Int, jointMotion:Float, maxTrackingError:Float}> = [];
    for (id in ["ur5e", "fairino5_v6"]) {
      final generated = MachineArtifacts.sourceLoader().load(root + "/materia.project.hxon", SkipExtensions, null, null,
        id);
      final manifest = CanonicalJson.parseJsonObject(std.fs.Files
        .readText(root + "/build/" + id + "/manifest.json").unwrap());
      final links = manifest.array("links") ?? throw 'Manifest of $id has no links';
      var expectedVisuals = 0;
      var expectedMass = 0.0;
      for (listed in links) {
        final link = listed.asObject() ?? throw 'Manifest of $id has a link that is not an object';
        final visuals = link.array("visuals") ?? throw 'Manifest of $id has a link without visuals';
        expectedVisuals += visuals.length;
        if (visuals.length > 0) {
          expectedMass += link.number("massKg")
            ?? throw 'Manifest of $id has a link without a mass';
        }
      }
      check(generated.objects.length == expectedVisuals && generated.projectVariant == id,
        "Source job must retain every visual material region");
      var mass = 0.0;
      for (object in generated.objects) mass += object.mass;
      check(Math.abs(mass - expectedMass) < 1e-8, "Visual regions must not duplicate link mass");
      for (object in generated.objects) {
        if (object.mass == 0) {
          check(!object.collisionEnabled,
            "Visual-only material regions must not appear as editor collisions");
        }
      }
      if (id == "ur5e") {
        check([for (o in generated.objects) if (o.blue > 0.7 && o.red < 0.55 && o.green > 0.6) o].length > 0,
          "UR blue must survive the app loader");
        check([for (o in generated.objects) if (o.red < 0.05 && o.green < 0.05 && o.blue < 0.05) o].length > 0,
          "UR black must survive the app loader");
      }
      final path = root + "/build/" + id + "/" + id + "-cartesian.mtrg";
      final moving = MachineArtifacts.sourceLoader().load(path, SkipExtensions);
      final robotMotions = moving.robotMotions;
      check(robotMotions != null && robotMotions.length == 6,
        "Cartesian artifact must retain six tracks");
      if (robotMotions != null) {
        for (track in robotMotions) {
          check(Math.abs(track.keys[0].position) < 1e-12,
            "Playback coordinates must start at the saved pose without a jump");
        }
      }
      final editor = EditorApp(null, root + "/build/test-workspace.json", null, {demo: true});
      defer editor.dispose();
      editor.session.openGeneratedProject(moving, path);
      check(materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
        editor.scene,
        Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT))),
        "Reference simulation must rebuild: " + materia.machine.sim.ui.ApplicationSimulation.of(editor).error);
      final robotId = "assembly:" + id;
      final initial = materia.machine.sim.ui.ApplicationSimulation.of(editor).snapshot().robot(robotId);
      if (initial == null) throw "Imported assembly must be a simulated robot";
      final before = initial.positions.toArray();
      for (_ in 0...200) materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      final observed = materia.machine.sim.ui.ApplicationSimulation.of(editor).snapshot().robot(robotId);
      if (observed == null) throw "Missing simulated reference robot";
      check(observed.faultCode == 0, "Reference playback must remain fault-free");
      var motion = 0.0;
      var error = 0.0;
      final positions = observed.positions.toArray();
      final setpoints = observed.setpointPositions.toArray();
      for (j in 0...before.length) {
        motion = Math.max(motion, Math.abs(positions[j] - before[j]));
        error = Math.max(error, Math.abs(positions[j] - setpoints[j]));
      }
      check(motion > 1e-4, "Checked Cartesian keys must produce observed joint motion");
      reports.push({model: id, parts: moving.objects.length, jointMotion: motion, maxTrackingError: error});
    }
    if (std.process.Environment.arguments().contains("--commercial-only")) {
      println(std.json.Json.print(CanonicalJson.toJsonValue(reports)));
      return;
    }
    final comparisonMountings:Array<String> = [];
    for (mounting in ["floor", "wall", "ceiling"]) {
      final generated = MachineArtifacts.sourceLoader().load(root + "/comparison.project.hxon", SkipExtensions, null,
        null,
        mounting);
      check(generated.objects.length == 137 && generated.projectVariant == mounting,
        "Comparison source job must load every occurrence");
      final saved = MachineArtifacts.sourceLoader().load(root + "/build/comparison/" + mounting + ".mtrg",
        SkipExtensions);
      check(saved.objects.length == 137, "Combined saved artifact must load every occurrence");
      final definition = generated.assemblyDefinition;
      if (definition == null) throw "Comparison scene is missing its assembly definition";
      final moving = [for (joint in definition.joints) if (joint.type != "fixed") joint];
      check(moving.length == 18, "Combined scene must retain eighteen moving joints");
      final ours = [for (joint in moving) if (joint.id.startsWith("zeroerr/")) joint];
      check(ours.length == 6, "Combined scene must retain our six joints");
      for (joint in ours) check(joint.passive == true, "Comparison must preserve passive prototype joints");
      final planning = std.json.Json.parse(std.fs.Files
        .readText(root + "/../zeroerr-arm/straight-planning-window.json").unwrap()).unwrap().asObject();
      final limitsDeg = planning?.object("limitsDeg");
      for (id in ["j3", "j4"]) {
        final restricted = [for (joint in ours) if (joint.id.endsWith("/" + id)) joint];
        final rawRange = limitsDeg?.array(id);
        final range:Array<Float> = rawRange == null ? [] : [for (v in rawRange) v.asNumber() ?? 0.0];
        check(restricted.length == 1, "Comparison needs the restricted joint");
        final lower:Float = Present.of(restricted[0].limits.lower);
        final upper:Float = Present.of(restricted[0].limits.upper);
        check(Math.abs(lower - range[0] * Math.PI / 180) < 1e-12 && Math.abs(upper - range[1] * Math.PI / 180) < 1e-12,
          "Comparison must preserve reviewed planning window");
        final state = materia.cad.modeling.AssemblyState(definition);
        var rejected = false;
        try state.setJoint(restricted[0].id, upper + 1e-4) catch (_:Exception) rejected = true;
        check(rejected, "Imported prototype must reject coordinates beyond the planning window");
      }
      comparisonMountings.push(mounting);
    }
    final registeredModels:Array<String> = [];
    for (id in ["zeroerr", "ur5e", "fairino5_v6"]) {
      final generated = MachineArtifacts.sourceLoader().load(root + "/build/cell-registration/" + id + "-cell.mtrg",
        SkipExtensions);
      final definition = generated.assemblyDefinition;
      if (definition == null) throw "Registered cell is missing its assembly definition";
      check(definition.lengthUnit == "m" && generated.objects.length > 100,
        "Registered cell imports must retain metre-scale fixtures and tool");
      final moving = [for (joint in definition.joints) if (joint.type != "fixed") joint];
      check(moving.length == 6, "Frozen fixture/tool states must leave only six arm joints");
      if (id == "zeroerr") {
        for (joint in moving) check(joint.passive == true, "Registered prototype must remain passive");
        final planning = std.json.Json.parse(std.fs.Files
          .readText(root + "/../zeroerr-arm/straight-planning-window.json").unwrap()).unwrap().asObject();
        final limitsDeg = planning?.object("limitsDeg");
        for (name in ["j3", "j4"]) {
          final restricted = [for (joint in moving) if (joint.id.endsWith("/" + name)) joint];
          final rawRange = limitsDeg?.array(name);
          final range:Array<Float> = rawRange == null ? [] : [for (v in rawRange) v.asNumber() ?? 0.0];
          check(restricted.length == 1, "Registered scene needs the restricted joint");
          final lower:Float = Present.of(restricted[0].limits.lower);
          final upper:Float = Present.of(restricted[0].limits.upper);
          check(Math.abs(lower - range[0] * Math.PI / 180) < 1e-12
            && Math.abs(upper - range[1] * Math.PI / 180) < 1e-12,
            "Registered scene must preserve planning restrictions");
        }
      }
      registeredModels.push(id);
    }
    var originalChecked = false;
    if (std.process.Environment.arguments().contains("--original-reference")) {
      final original = MachineArtifacts.sourceLoader().load(root + "/../zeroerr-arm/build/zeroerr5.mtrg",
        SkipExtensions);
      check(original.objects.length == 127, "Original supplier project must retain 127 occurrences");
      final definition = original.assemblyDefinition;
      if (definition == null) throw "Original supplier project is missing its assembly definition";
      final moving = [for (j in definition.joints) if (j.type == "revolute") j];
      check(moving.length == 6, "Original supplier project needs six joints");
      for (j in moving) {
        check(j.passive == true && j.limits.lower == null && j.limits.upper == null,
          "Original supplier project must remain passive without modified-arm limits");
      }
      final cell = MachineArtifacts.sourceLoader().load(root + "/build/cell-registration/zeroerr-original-cell.mtrg",
        SkipExtensions);
      final cellDefinition = cell.assemblyDefinition;
      if (cellDefinition == null) throw "Original registered cell is missing its assembly definition";
      final cellMoving = [for (j in cellDefinition.joints) if (j.type == "revolute") j];
      check(cell.objects.length > 127 && cellMoving.length == 6,
        "Original registered cell must import fixtures and six arm joints");
      for (j in cellMoving) check(j.passive == true, "Original registered arm must remain passive");
      originalChecked = true;
    }
    final text = std.json.Json.print(CanonicalJson.toJsonValue({
      scope: "source selection and 200 actual simulator steps for UR5e/FR5; static comparison and registered-cell imports; no hardware qualification",
      robots: reports,
      comparisonMountings: comparisonMountings,
      registeredModels: registeredModels,
      originalReferenceChecked: originalChecked,
      originalArtifactSha256: originalChecked ? digest(root + "/../zeroerr-arm/build/zeroerr5.mtrg") : null,
      originalCellArtifactSha256: originalChecked
        ? digest(root + "/build/cell-registration/zeroerr-original-cell.mtrg") : null,
      prototypeArtifactSha256: digest(root + "/../zeroerr-arm/build/straight/zeroerr5-straight80.mtrg"),
      prototypePlanningWindowSha256: digest(root + "/../zeroerr-arm/straight-planning-window.json")
    }),
      "  ");
    std.fs.Files.writeText(root + "/build/application-validation.json", text).unwrap();
    println(text);
    // The editor's background project workers outlive this headless check.
    std.process.Environment.exit(0);
  }
}
