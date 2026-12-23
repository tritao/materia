import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import machinekit.control.erob.ERobDriveStub;
import materia.project.SceneArtifact;
import motionkit.robot.JointMotionPolicy;
import motionkit.robot.JointPathTiming;
import robotkit.model.JointType;

/** Existing model/timing stack + simulation-only eRob boundary, with explicit commissioning gaps. */
class FrozenReferenceControl {
  static final DIRECTORY = ReferenceAssetLocation.DIRECTORY + "/../../zeroerr-arm";
  static function read(path:String):Dynamic return cadkit.parametric.DocumentCodec
    .parseJson(std.fs.Files.readText(path).unwrap());
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function run():Void {
    var profile = read(DIRECTORY + "/reference-control-profile.json");
    var build = DIRECTORY + "/build/reference-control";
    if (!std.fs.Files.metadata(build).isOk()) std.fs.Files.createDirectory(build).unwrap();
    var stub = new ERobDriveStub(), denied = false;
    try ERobDriveStub.requireHardwareReady(profile) catch (_:Exception) denied = true;
    check(denied, "Uncommissioned profile reached hardware");
    stub.configure(6);
    stub.command(0.0, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
    var rejected = false;
    try stub.command(0.0,
      [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]) catch (_:Exception) rejected = true;
    check(rejected, "Stub accepted stale command");
    stub.close();
    if (std.process.Environment.arguments().indexOf("--replay-approved") >= 0) {
      var approved = read(build + "/approved-commands.json");
      check(approved.simulationOnly == true && approved.passed == true, "Missing approved simulation trajectory");
      check(approved.profileSha256
        == std.crypto.Sha256.digest(std.bytes.Bytes
        .ofString(std.fs.Files.readText(DIRECTORY + "/reference-control-profile.json").unwrap())).toHex(),
        "Changed drive profile");
      check(approved.timedSourceSha256
        == std.crypto.Sha256
        .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(build + "/timed-paths.json").unwrap())).toHex(),
        "Changed timed trajectory");
      var inputsObj = materia.project.CanonicalJson.toJsonValue(approved.inputs).asObject();
      if (inputsObj != null) for (entry in inputsObj) {
        var name = entry.name;
        var expected = switch entry.value {
          case Text(text): text;
          default: null;
        };
        check(expected == std.crypto.Sha256
          .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY + "/" + name).unwrap())).toHex(),
          "Changed approved dynamics/curve dependency: " + name);
      }
      var runs:Array<Dynamic> = StudyInput.rows(approved.runs, "runs"), feedbacks:Array<Dynamic> = [], total = 0;
      for (run in runs) {
        stub = new ERobDriveStub();
        stub.configure(6);
        var samples:Array<Dynamic> = StudyInput.rows(run.commands, "commands");
        for (sample in samples) stub.command(sample.t, StudyInput.numbers(sample.q, "q"),
          StudyInput.numbers(sample.velocity, "velocity"), StudyInput.numbers(sample.torqueNm, "torqueNm"));
        feedbacks.push({id: run.id, feedback: stub.feedback()});
        total += samples.length;
        stub.close();
      }
      std.fs.Files.writeText(build + "/replay.json",
        materia.project.CanonicalJson.write({commands: total, runs: feedbacks, hardwareConnected: false,
        stubOnly: true})).unwrap();
      println('Replayed $total approved timed SI commands through eRob stub in four independent runs');
      return;
    }
    var scene = ComparisonProject.source("zeroerr-original");
    var converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(scene),
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    var joints = [for (j in converted.model.joints) if (j.type != JointType.Fixed) j];
    check(joints.length == 6, "Frozen reference requires six joints");
    var maxima:Array<Float> = StudyInput.numbers(profile.maximumVelocityDegS, "maximumVelocityDegS");
    var acceleration:Array<Float> = StudyInput.numbers(profile.rampDerivedAccelerationCeilingDegS2,
      "rampDerivedAccelerationCeilingDegS2");
    var window:Array<Float> = StudyInput.numbers(profile.simulationJointWindowRad, "simulationJointWindowRad");
    var rates:Array<motionkit.robot.JointMotionPolicy.JointMotionRates> = [];
    for (i in 0...6) {
      joints[i].limits.lower = window[0];
      joints[i].limits.upper = window[1];
      joints[i].limits.velocity = Math.min(maxima[i], profile.requestedVelocityDegS) * Math.PI / 180;
      joints[i].limits.maxAcceleration = Math.min(acceleration[i], profile.requestedAccelerationDegS2) * Math.PI / 180;
      joints[i].limits.assumptions.push({
        quantity: "position",
        label: "Diagnostic simulation window; vendor assembled/harness limits pending"
      });
      joints[i].limits.assumptions.push({quantity: "velocity", label: '${profile.velocityBasis}'});
      rates.push({
        velocity: joints[i].limits.requireVelocity(),
        acceleration: joints[i].limits.requireAcceleration(),
        jerk: profile.requestedJerkDegS3 * Math.PI / 180
      });
    }
    var source = read(ReferenceAssetLocation.DIRECTORY + "/arm-design/zeroerr-original-native.json");
    var tasks:Array<Dynamic> = StudyInput.rows(source.paths, "paths"), output:Array<Dynamic> = [];
    for (task in tasks) {
      check(task.complete == true && task.continuous.clear == true, "Missing original joint-path clearance");
      var path:Array<Array<Float>> = StudyInput.table(task.path, "path");
      for (q in path) for (i in 0...6) check(q[i] >= window[0] && q[i] <= window[1], "Path outside diagnostic window");
      var timing = new JointPathTiming(rates), trajectory = timing.trajectory(path), samples:Array<Dynamic> = [];
      var duration = trajectory.durationSeconds(), count = Math.ceil(duration / profile.commandPeriodSeconds);
      for (n in 0...count + 1) {
        var t = Math.min(duration, n * profile.commandPeriodSeconds), state = trajectory.evaluate(t);
        samples.push({t: t, q: state.positions, velocity: state.velocities, acceleration: state.accelerations});
      }
      output.push({
        id: task.id,
        durationSeconds: duration,
        samples: samples,
        clearanceBasis: "Existing original-arm straight joint-edge certificate; timing stops at each knot"
      });
      trajectory.dispose();
    }
    std.fs.Files.writeText(build + "/timed-paths.json",
      materia.project.CanonicalJson.write({
        simulationOnly: true,
        profileSha256: std.crypto.Sha256.digest(std.bytes.Bytes
          .ofString(std.fs.Files.readText(DIRECTORY + "/reference-control-profile.json").unwrap())).toHex(),
        sourceSha256: std.crypto.Sha256
          .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(ReferenceAssetLocation.DIRECTORY
          + "/arm-design/zeroerr-original-native.json").unwrap())).toHex(),
        timingProducerSha256: std.crypto.Sha256
          .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(ReferenceAssetLocation.DIRECTORY
          + "/../FrozenReferenceControl.hx").unwrap())).toHex(),
        paths: output,
        hardwareConnected: false
      })).unwrap();
    println("Timed four original-arm paths using JointPathTiming; hardware remains unavailable");
  }
}
