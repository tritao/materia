package materia.robot.model;

import materia.hardware.MotorBrakeSpec;
import materia.hardware.MotorBrakeSpec.JointBrakeSpec;

/** Physical actuation delays and controller timeout bounds for a motor brake. */
typedef BrakeTiming = {
  releaseDelay:Float,
  applicationDelay:Float,
  releaseTimeoutMs:Int,
  feedbackMaxAgeMs:Int
}

/** Spring-applied brake on a motor joint. Effort and delays describe the physical device;
 * release timeout and feedback age describe the controller's admission policy. */
class Brake {
  public final releaseDelay:Float;
  public final applicationDelay:Float;
  public final releaseTimeoutMs:Int;
  public final feedbackMaxAgeMs:Int;

  public function new(public final id:String,
      public final joint:String,
      public final releaseChannel:String,
      public final releasedSensor:String,
      public final holdingEffort:Float,
      timing:BrakeTiming) {
    final releaseDelay = timing.releaseDelay;
    final applicationDelay = timing.applicationDelay;
    final releaseTimeoutMs = timing.releaseTimeoutMs;
    final feedbackMaxAgeMs = timing.feedbackMaxAgeMs;
    if (id == null || id == "" || joint == null
      || joint == "" || releaseChannel == null || releaseChannel == "" || releasedSensor == null
      || releasedSensor == "") {
      throw "Brake needs a joint, release channel and contact sensor";
    }
    if (!(holdingEffort > 0)
      || !Math.isFinite(holdingEffort) || releaseDelay < 0 || !Math.isFinite(releaseDelay) || applicationDelay < 0
      || !Math.isFinite(applicationDelay)) {
      throw "Brake needs finite positive effort and nonnegative physical delays";
    }
    if (releaseTimeoutMs <= 0 || feedbackMaxAgeMs <= 0
      || releaseTimeoutMs <= releaseDelay * 1000) {
      throw "Brake release timeout must exceed its physical release delay";
    }
    this.releaseDelay = releaseDelay;
    this.applicationDelay = applicationDelay;
    this.releaseTimeoutMs = releaseTimeoutMs;
    this.feedbackMaxAgeMs = feedbackMaxAgeMs;
  }

  public static function fromSpec(joint:String, spec:MotorBrakeSpec):Brake return Brake(spec.id,
    joint,
    spec.releaseChannel,
    spec.releasedSensor,
    spec.holdingEffort,
    {
      releaseDelay: spec.releaseDelay,
      applicationDelay: spec.applicationDelay,
      releaseTimeoutMs: spec.releaseTimeoutMs,
      feedbackMaxAgeMs: spec.feedbackMaxAgeMs
    });

  public function toSpec():MotorBrakeSpec return {
    id: id,
    releaseChannel: releaseChannel,
    releasedSensor: releasedSensor,
    holdingEffort: holdingEffort,
    releaseDelay: releaseDelay,
    applicationDelay: applicationDelay,
    releaseTimeoutMs: releaseTimeoutMs,
    feedbackMaxAgeMs: feedbackMaxAgeMs
  };

  public static function fromJointSpec(spec:JointBrakeSpec):Brake return fromSpec(spec.joint, spec.brake);

  public function toJointSpec():JointBrakeSpec return {joint: joint, brake: toSpec()};
}
