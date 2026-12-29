import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.project.SceneArtifact;
import materia.robot.model.JointType;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationSpace;
import std.json.JsonObject;
import std.text.StringBuilder;

/** Isolate dissipation in the exact loaded geometry; do not modify saved scene or vendor parameters. */
class PassiveDynamicsReview {
  static function digest(path:String):String {
    final hash = std.crypto.Sha256.digest(std.fs.Files.read(path).unwrap());
    final out = StringBuilder();
    for (i in 0...hash.length) out.append(std.text.Format.hex(hash.get(i), 2));
    return out.toString();
  }

  public static function run():Void {
    final root = ReferenceAssetLocation.DIRECTORY;
    final path = root + "/arm-design/zeroerr-original.mtrg";
    final reports:Array<JsonObject> = [];
    for (test in [
      {id: "zero_joint_losses", damping: 0.0, dt: 0.01},
      {id: "diagnostic_damping_1", damping: 1.0, dt: 0.01},
      {id: "diagnostic_damping_5", damping: 5.0, dt: 0.01},
      {id: "zero_joint_losses_half_timestep", damping: 0.0, dt: 0.005},
      {id: "zero_joint_losses_1ms", damping: 0.0, dt: 0.001},
      {id: "zero_joint_losses_half_ms", damping: 0.0, dt: 0.0005}
    ]) {
      final scene = SceneArtifact.decode(std.fs.Files.read(path).unwrap());
      final converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(scene),
        AssemblyPhysicalPartView.fromSceneArtifact(scene),
        scene.assemblyState);
      final moving = [for (j in converted.model.joints) if (j.type != JointType.Fixed) j];
      if (moving.length != 6) throw "Expected six original joints";
      final original = [for (j in moving) {
        id: j.id, passive: j.passive, damping: j.damping, frictionLoss: j.frictionLoss, armature: j.armature
      }];
      for (j in moving) {
        if (!j.passive) throw "Expected passive exported joint";
        j.damping = test.damping;
      }
      converted.model.collisionApproximation = materia.robot.model.CollisionApproximation.None;
      for (link in converted.model.links) link.collisionShapes = [];
      final blueprint = RobotRuntimeCompiler.compile(converted.model, converted.profile, 1);
      blueprint.linkCollisionShapes.truncate(0);
      final harness = SimulationHarness(test.dt, 1, SimulationSpace.MUJOCO);
      final samples:Array<JsonObject> = [];
      var failure:Null<String> = null;
      final robot = harness.simulation.addRobot(blueprint);
      final duration = 60.0;
      final count = (duration / test.dt).toInt();
      final stride = (0.1 / test.dt).toInt();
      try {
        for (step in 0...count) {
          harness.step();
          if (step % stride == 0 || step == count - 1) {
            final snapshot = robot.snapshot();
            final q = snapshot.q.toArray();
            final velocity = snapshot.dq.toArray();
            for (value in q.concat(velocity)) {
              if (!Math.isFinite(value)) throw "Nonfinite passive state";
            }
            var maxVelocity = 0.0;
            for (value in velocity) maxVelocity = Math.max(maxVelocity, Math.abs(value));
            samples.push(StudyReport.row([
              "t" => (step + 1) * test.dt,
              "q" => q,
              "velocity" => velocity,
              "maxVelocityRadS" => maxVelocity,
              "faultCode" => snapshot.faultCode
            ]));
          }
        }
      } catch (error:Exception) failure = '$error';
      harness.dispose();
      var lateMaximum = 0.0;
      var earlyMaximum = 0.0;
      for (sample in samples) {
        final t = StudyInput.number(sample, "t");
        final maxVelocity = StudyInput.number(sample, "maxVelocityRadS");
        if (t >= 50) lateMaximum = Math.max(lateMaximum, maxVelocity);
        if (t <= 10) earlyMaximum = Math.max(earlyMaximum, maxVelocity);
      }
      var totalMass = 0.0;
      for (link in converted.model.links) totalMass += link.mass;
      reports.push(StudyReport.row([
        "id" => test.id,
        "sourceJointProperties" => original,
        "diagnosticDampingNmPerRadS" => test.damping,
        "timestepSeconds" => test.dt,
        "seconds" => duration,
        "early10SecondsMaxVelocityRadS" => earlyMaximum,
        "last10SecondsMaxVelocityRadS" => lateMaximum,
        "convertedSceneMassKg" => totalMass,
        "brakes" => blueprint.brakes.length,
        "actuators" => converted.model.actuators.length,
        "failure" => failure,
        "samples" => samples
      ]));
      println(test.id
        + ": early max=" + earlyMaximum + " rad/s; late max=" + lateMaximum + " rad/s; failure=" + failure);
      _ = std.io.Stdio.stdout().flush();
    }
    final directory = root + "/passive-dynamics";
    if (!std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
    std.fs.Files.writeText(directory + "/review.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        scope: "MuJoCo 60-second contact-free isolation using the loaded original scene state. No floor/self contacts; diagnostic damping values are not vendor data. No saved geometry/scene changes or hardware commands.",
        sourceSha256: digest(path),
        producerSha256: std.crypto.Sha256.digest(std.bytes.Bytes
          .ofString(std.fs.Files.readText(root + "/../PassiveDynamicsReview.hx").unwrap())).toHex(),
        nativeModuleSha256: digest(std.process.Environment.programPath().toString()),
        cases: reports
      }),
      "  ")).unwrap();
  }
}
