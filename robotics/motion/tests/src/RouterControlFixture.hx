import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import std.Int64;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.fs.Files;
import std.json.Json;
import std.json.JsonObject;

/** Setpoint/runtime latency fixture, not a structural or selected-drive model.
 * FE error remains the separate frozen-mode screen on the canonical panel.
 */
class RouterControlFixture {
  public final jerks:Array<Float>;
  public final jerkSource:String;
  public final driveJerks:Array<Float>;
  public final driveSource:String;
  public final shapeKind:String;
  public final frequencyHz:Float;
  public final dampingRatio:Float;
  public final accelerationStep:Float;
  public final clockAdmissionSource:String;
  public final configSha256:String;
  public final placement:RouterControlPlacement;

  public function new(configPath:String) {
    final contents = Files.readText(configPath).unwrap();
    final raw = Json.parse(contents).unwrap().asObject();
    if (raw == null) throw "Curved runner configuration must be a JSON object";
    configSha256 = Sha256.digest(Bytes.ofString(contents)).toHex();
    placement = RouterControlPlacement(std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_PLACEMENT"));
    final control = raw.field("control");
    if (raw.string("backend") != "affine" || raw.string("entry") != "rapid-x" || (control != null
      && control != std.json.JsonValue.Null)) {
      throw "Curved runner requires a nominal affine rapid-entry configuration";
    }
    jerkSource = text(raw, "jerkSource");
    jerks = [number(raw, "jerkX"), number(raw, "jerkY"), number(raw, "jerkZ")];
    driveSource = text(raw, "driveSource");
    driveJerks = [number(raw, "driveJerkX"), number(raw, "driveJerkY"), number(raw, "driveJerkZ")];
    for (value in driveJerks) {
      if (value <= 0) throw "Curved runner needs explicit positive drive jerk assumptions";
    }
    final shape = raw.object("shaping");
    final clock = raw.object("clockAdmission");
    shapeKind = text(shape, "kind");
    frequencyHz = number(shape, "frequencyHz");
    dampingRatio = number(shape, "dampingRatio");
    accelerationStep = number(clock, "accelerationStepMPerS2");
    clockAdmissionSource = text(clock, "source");
    if ((shapeKind != "none" && shapeKind != "zv" && shapeKind != "zvd") || accelerationStep <= 0
      || (shapeKind == "none"
      && (frequencyHz != 0 || dampingRatio != 0))) {
      throw "Invalid curved runner shaping/clock configuration";
    }
  }

  public function blueprint():MotionSystemBlueprint {
    final model = RobotModel("unmeasured-router-runtime-timing-fixture");
    final links = [for (i in 0...4) model.addLink(Link('link-$i'))];
    final axes:Array<MotionAxisBlueprint> = [];
    final ids = ["x", "y", "z"];
    for (i in 0...3) {
      if (jerks[i] <= 0) throw "Curved runner requires explicit positive axis jerk";
      final joint = model.addJoint(Joint(ids[i], JointType.Prismatic, links[i], links[i + 1]));
      joint.axis = [i == 0 ? 1.0 : 0.0, i == 1 ? 1.0 : 0.0, i == 2 ? 1.0 : 0.0];
      joint.limits.lower = -0.5;
      joint.limits.upper = 3.5;
      joint.limits.velocity = 40 / 60;
      joint.limits.maxAcceleration = 3;
      joint.limits.setJerk(driveJerks[i], driveSource);
      axes.push(MotionAxisBlueprint(ids[i], [ids[i]], -0.5, 3.5, 40 / 60, 3));
    }
    final blueprint = MotionSystemBlueprint.fromRobotModel(model, axes, 1, 0.001);
    blueprint.runtime.ownerPeriodNs = Int64.ofInt(1000000);
    blueprint.runtime.clockAdmission = clockAdmission();
    return blueprint;
  }

  public function claimContinuity(limits:ValidationLimits):Void {
    // Same explicitly allocated executor resolution as the offline sampler.
    limits.continuity(0, (40 / 60) * 1e-9);
    limits.continuity(1, 5.960464477539063e-8);
    limits.continuity(2, 1e-8);
    limits.admitClockSteps(clockAdmission());
  }

  public function clockAdmission():materia.trajectory.validation.ClockStepAdmission {
    return materia.trajectory.validation.ClockStepAdmission(Int64.ofInt(4),
      Int64.ofInt(1),
      [for (id in ["x", "y", "z"]) id == "z" ? null : materia.trajectory.validation.ClockStepCoordinate(id,
      "m",
      accelerationStep,
      2.384185791015625e-7,
      clockAdmissionSource
      + "; unit-ratio RKD6 binary32 c2 quantum at A<=3 m/s2; full endpoint arithmetic remains certified; computed/unmeasured fixture")]);
  }

  static function number(raw:Null<JsonObject>, name:String):Float {
    final value = raw?.number(name);
    if (value == null) throw 'Missing numeric curved runner field $name';
    if (!Math.isFinite(value)) throw 'Non-finite curved runner field $name';
    return value;
  }
  static function text(raw:Null<JsonObject>, name:String):String {
    final value = raw?.string(name);
    if (value == null) throw 'Missing text curved runner field $name';
    if (value.trim() == "") throw 'Empty curved runner field $name';
    return value;
  }
}
