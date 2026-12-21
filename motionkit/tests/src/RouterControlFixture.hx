import motionkit.axis.MotionAxisBlueprint;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.trajectory.ValidationLimits;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import std.Int64;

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
    var contents = sys.io.File.getContent(configPath), raw:Dynamic = haxe.Json.parse(contents);
    configSha256 = haxe.crypto.Sha256.encode(contents);
    placement = new RouterControlPlacement(Sys.getEnv("MOTIONKIT_PATH_CONTROL_PLACEMENT"));
    if (Reflect.field(raw, "backend") != "affine" || Reflect.field(raw, "entry") != "rapid-x" || Reflect.field(raw,
      "control") != null) throw "Curved runner requires a nominal affine rapid-entry configuration";
    jerkSource = text(raw, "jerkSource");
    jerks = [number(raw, "jerkX"), number(raw, "jerkY"), number(raw, "jerkZ")];
    driveSource = text(raw, "driveSource");
    driveJerks = [number(raw, "driveJerkX"), number(raw, "driveJerkY"), number(raw, "driveJerkZ")];
    for (value in driveJerks) if (value <= 0) throw "Curved runner needs explicit positive drive jerk assumptions";
    var shape:Dynamic = Reflect.field(raw, "shaping"), clock:Dynamic = Reflect.field(raw, "clockAdmission");
    shapeKind = text(shape, "kind");
    frequencyHz = number(shape, "frequencyHz");
    dampingRatio = number(shape, "dampingRatio");
    accelerationStep = number(clock, "accelerationStepMPerS2");
    clockAdmissionSource = text(clock, "source");
    if (shapeKind != "none" && shapeKind != "zv" && shapeKind != "zvd" || accelerationStep <= 0 || shapeKind == "none"
      && (frequencyHz != 0 || dampingRatio != 0)) throw "Invalid curved runner shaping/clock configuration";
  }

  public function blueprint():MotionSystemBlueprint {
    var model = new RobotModel("unmeasured-router-runtime-timing-fixture");
    var links = [for (i in 0...4) model.addLink(new Link('link-$i'))];
    var axes:Array<MotionAxisBlueprint> = [], ids = ["x", "y", "z"];
    for (i in 0...3) {
      if (jerks[i] <= 0) throw "Curved runner requires explicit positive axis jerk";
      var joint = model.addJoint(new Joint(ids[i], JointType.Prismatic, links[i], links[i + 1]));
      joint.axis = [i == 0 ? 1.0 : 0.0, i == 1 ? 1.0 : 0.0, i == 2 ? 1.0 : 0.0];
      joint.limits.lower = -0.5;
      joint.limits.upper = 3.5;
      joint.limits.velocity = 40 / 60;
      joint.limits.maxAcceleration = 3;
      joint.limits.setJerk(driveJerks[i], driveSource);
      axes.push(new MotionAxisBlueprint(ids[i], [ids[i]], -0.5, 3.5, 40 / 60, 3));
    }
    var blueprint = MotionSystemBlueprint.fromRobotModel(model, axes, 1, 0.001);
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

  public function clockAdmission():trajectorykit.validation.ClockStepAdmission {
    return new trajectorykit.validation.ClockStepAdmission(Int64.ofInt(4),
      Int64.ofInt(1),
      [for (id in ["x", "y", "z"]) id == "z" ? null : new trajectorykit.validation.ClockStepCoordinate(id,
      "m",
      accelerationStep,
      2.384185791015625e-7,
      clockAdmissionSource
      + "; unit-ratio RKD6 binary32 c2 quantum at A<=3 m/s2; full endpoint arithmetic remains certified; computed/unmeasured fixture")]);
  }

  static function number(raw:Dynamic, name:String):Float {
    var v:Dynamic = raw == null ? null : Reflect.field(raw, name);
    if (!Std.isOfType(v, Float) && !Std.isOfType(v, Int)) throw 'Missing numeric curved runner field $name';
    var value:Float = v;
    if (!Math.isFinite(value)) throw 'Non-finite curved runner field $name';
    return value;
  }
  static function text(raw:Dynamic, name:String):String {
    var v:Dynamic = raw == null ? null : Reflect.field(raw, name);
    if (!Std.isOfType(v, String)) throw 'Missing text curved runner field $name';
    var value:String = v;
    if (StringTools.trim(value).length == 0) throw 'Empty curved runner field $name';
    return value;
  }
}
