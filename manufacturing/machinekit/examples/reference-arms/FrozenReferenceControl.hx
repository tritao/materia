import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import machinekit.control.erob.ERobDriveStub;
import machinekit.control.erob.ERobDriveStub.ERobHardwareProfile;
import materia.project.SceneArtifact;
import motionkit.robot.JointMotionPolicy.JointMotionRates;
import motionkit.robot.JointPathTiming;
import robotkit.model.JointType;
import std.json.JsonObject;

/** Existing model/timing stack + simulation-only eRob boundary, with explicit commissioning gaps. */
class FrozenReferenceControl {
  static final DIRECTORY = ReferenceAssetLocation.DIRECTORY + "/../../zeroerr-arm";
  static function hardware(profile:JsonObject):ERobHardwareProfile {
    function counts(name:String):Null<Array<Int>> return StudyInput.optionalNumbers(profile, name)
      ?.map(value -> value.toInt());
    return {
      hardwareArmAllowed: profile.bool("hardwareArmAllowed"),
      limitsConfirmed: profile.bool("limitsConfirmed"),
      driveCurvesConfirmed: profile.bool("driveCurvesConfirmed"),
      vendorPositionLimitsRad: StudyInput.has(profile, "vendorPositionLimitsRad")
        ? StudyInput.table(profile, "vendorPositionLimitsRad") : null,
      commandSigns: counts("commandSigns"),
      encoderZeroCounts: counts("encoderZeroCounts"),
      esiRevision: profile.string("esiRevision")
    };
  }
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function run():Void {
    var profile = StudyInput.read(DIRECTORY + "/reference-control-profile.json");
    var build = DIRECTORY + "/build/reference-control";
    if (!std.fs.Files.metadata(build).isOk()) std.fs.Files.createDirectory(build).unwrap();
    var stub = new ERobDriveStub(), drives = hardware(profile), denied = false;
    try ERobDriveStub.requireHardwareReady(drives) catch (_:Exception) denied = true;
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
    if (std.process.Environment.arguments().contains("--replay-approved")) {
      var approved = StudyInput.read(build + "/approved-commands.json");
      check(approved.bool("simulationOnly") == true && approved.bool("passed") == true,
        "Missing approved simulation trajectory");
      check(approved.string("profileSha256")
        == std.crypto.Sha256.digest(std.bytes.Bytes
        .ofString(std.fs.Files.readText(DIRECTORY + "/reference-control-profile.json").unwrap())).toHex(),
        "Changed drive profile");
      check(approved.string("timedSourceSha256")
        == std.crypto.Sha256
        .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(build + "/timed-paths.json").unwrap())).toHex(),
        "Changed timed trajectory");
      var inputsObj = approved.object("inputs");
      if (inputsObj != null) {
        for (entry in inputsObj) {
          var name = entry.name;
          var expected = switch entry.value {
            case Text(text): text;
            default: null;
          };
          check(expected == std.crypto.Sha256
            .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY + "/" + name).unwrap())).toHex(),
            "Changed approved dynamics/curve dependency: " + name);
        }
      }
      var runs = StudyInput.rows(approved, "runs"), feedbacks:Array<JsonObject> = [], total = 0;
      for (run in runs) {
        stub = new ERobDriveStub();
        stub.configure(6);
        var samples = StudyInput.rows(run, "commands");
        for (sample in samples) {
          stub.command(StudyInput.number(sample, "t"), StudyInput.numbers(sample, "q"),
            StudyInput.numbers(sample, "velocity"), StudyInput.numbers(sample, "torqueNm"));
        }
        feedbacks.push(StudyReport.row(["id" => run.field("id"), "feedback" => stub.feedback()]));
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
    var maxima = StudyInput.numbers(profile, "maximumVelocityDegS");
    var acceleration = StudyInput.numbers(profile, "rampDerivedAccelerationCeilingDegS2");
    var window = StudyInput.numbers(profile, "simulationJointWindowRad");
    var requestedVelocity = StudyInput.number(profile, "requestedVelocityDegS"),
      requestedAcceleration = StudyInput.number(profile, "requestedAccelerationDegS2"),
      requestedJerk = StudyInput.number(profile, "requestedJerkDegS3"),
      period = StudyInput.number(profile, "commandPeriodSeconds");
    var rates:Array<JointMotionRates> = [];
    for (i in 0...6) {
      joints[i].limits.lower = window[0];
      joints[i].limits.upper = window[1];
      joints[i].limits.velocity = Math.min(maxima[i], requestedVelocity) * Math.PI / 180;
      joints[i].limits.maxAcceleration = Math.min(acceleration[i], requestedAcceleration) * Math.PI / 180;
      joints[i].limits.assumptions.push({
        quantity: "position",
        label: "Diagnostic simulation window; vendor assembled/harness limits pending"
      });
      joints[i].limits.assumptions.push({quantity: "velocity", label: StudyInput.text(profile, "velocityBasis")});
      rates.push(new JointMotionRates(velocity: joints[i].limits.requireVelocity(),
        acceleration: joints[i].limits.requireAcceleration(),
        jerk: requestedJerk * Math.PI / 180));
    }
    var source = StudyInput.read(ReferenceAssetLocation.DIRECTORY + "/arm-design/zeroerr-original-native.json");
    var tasks = StudyInput.rows(source, "paths"), output:Array<JsonObject> = [];
    for (task in tasks) {
      check(task.bool("complete") == true && task.object("continuous")?.bool("clear") == true,
        "Missing original joint-path clearance");
      var path = StudyInput.table(task, "path");
      for (q in path) {
        for (i in 0...6) check(q[i] >= window[0] && q[i] <= window[1], "Path outside diagnostic window");
      }
      var timing = new JointPathTiming(rates), trajectory = timing.trajectory(path), samples:Array<JsonObject> = [];
      var duration = trajectory.durationSeconds(), count = Math.ceil(duration / period);
      for (n in 0...count + 1) {
        var t = Math.min(duration, n * period), state = trajectory.evaluate(t);
        samples.push(StudyReport.row([
          "t" => t,
          "q" => state.positions,
          "velocity" => state.velocities,
          "acceleration" => state.accelerations
        ]));
      }
      output.push(StudyReport.row([
        "id" => task.field("id"),
        "durationSeconds" => duration,
        "samples" => samples,
        "clearanceBasis" => "Existing original-arm straight joint-edge certificate; timing stops at each knot"
      ]));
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
