import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import materia.project.SceneArtifact;
import robotkit.model.JointType;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulationHarness;
import robotkit.simulation.SimulationSpace;
import std.json.JsonObject;
import std.text.StringBuilder;

/** Isolate dissipation in the exact loaded geometry; do not modify saved scene or vendor parameters. */
class PassiveDynamicsReview {
  static function digest(path:String):String {
    var hash = std.crypto.Sha256.digest(std.fs.Files.read(path).unwrap()), out = new StringBuilder();
    for (i in 0...hash.length) out.append(std.text.Format.hex(hash.get(i), 2));
    return out.toString();
  }

  public static function run():Void {
    var root = ReferenceAssetLocation.DIRECTORY;
    var path = root + "/arm-design/zeroerr-original.mtrg";
    var reports:Array<JsonObject> = [];
    for (test in [
      {id: "zero_joint_losses", damping: 0.0, dt: 0.01},
      {id: "diagnostic_damping_1", damping: 1.0, dt: 0.01},
      {id: "diagnostic_damping_5", damping: 5.0, dt: 0.01},
      {id: "zero_joint_losses_half_timestep", damping: 0.0, dt: 0.005},
      {id: "zero_joint_losses_1ms", damping: 0.0, dt: 0.001},
      {id: "zero_joint_losses_half_ms", damping: 0.0, dt: 0.0005}
    ]) {
      var scene = SceneArtifact.decode(std.fs.Files.read(path).unwrap());
      var converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(scene),
        AssemblyPhysicalPartView.fromSceneArtifact(scene),
        scene.assemblyState);
      var moving = [for (j in converted.model.joints) if (j.type != JointType.Fixed) j];
      if (moving.length != 6) throw "Expected six original joints";
      var original = [for (j in moving) {
        id: j.id, passive: j.passive, damping: j.damping, frictionLoss: j.frictionLoss, armature: j.armature
      }];
      for (j in moving) {
        if (!j.passive) throw "Expected passive exported joint";
        j.damping = test.damping;
      }
      converted.model.collisionApproximation = robotkit.model.CollisionApproximation.None;
      for (link in converted.model.links) link.collisionShapes = [];
      var blueprint = RobotRuntimeCompiler.compile(converted.model, converted.profile, 1);
      blueprint.linkCollisionShapes.truncate(0);
      var harness = new SimulationHarness(test.dt, 1, SimulationSpace.MUJOCO);
      var samples:Array<JsonObject> = [], failure:Null<String> = null;
      var robot = harness.simulation.addRobot(blueprint);
      var duration = 60.0, count = (duration / test.dt).toInt(), stride = (0.1 / test.dt).toInt();
      try {
        for (step in 0...count) {
          harness.step();
          if (step % stride == 0 || step == count - 1) {
            var snapshot = robot.snapshot(), q = snapshot.q.toArray(), velocity = snapshot.dq.toArray();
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
      var lateMaximum = 0.0, earlyMaximum = 0.0;
      for (sample in samples) {
        var t = StudyInput.number(sample, "t"), maxVelocity = StudyInput.number(sample, "maxVelocityRadS");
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
    var directory = root + "/passive-dynamics";
    if (!std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
    std.fs.Files.writeText(directory + "/review.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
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
