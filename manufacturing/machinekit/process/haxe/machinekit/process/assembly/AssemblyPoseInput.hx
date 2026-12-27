package machinekit.process.assembly;

import robotkit.core.SensorFrame;
import robotkit.spatial.FrameTree3;
import spatialkit.Transform3;
import std.Int64;

typedef AssemblyPoseObservation = {
  var member:String;
  var frame:SensorFrame;
  var frameTmember:Transform3;
  var confidence:Float;
  var positionErrorM:Float;
  var angleErrorRad:Float;
};

typedef AssemblyPosePolicy = {
  var sensorId:String;
  var sourceFrame:String;
  var targetFrame:String;
  var clockId:String;
  var calibrationId:String;
  var maximumAgeNs:Int64;
  var minimumConfidence:Float;
  var maximumPositionErrorM:Float;
  var maximumAngleErrorRad:Float;
  var calibrationPositionErrorM:Float;
  var calibrationAngleErrorRad:Float;
};

/**
 * Qualified full 3D input, with provenance and conservative error bounds.
 * It supplies a planning target; it does not move the observed member or
 * qualify grip/seating forces. Detection/image processing remains upstream.
 */
class AssemblyPoseEstimate {
  public final member:String;
  public final pose:Transform3;
  public final frameId:String;
  public final calibrationId:String;
  public final clockId:String;
  public final sequence:Int64;
  public final acquiredAtNs:Int64;
  public final positionErrorM:Float;
  public final angleErrorRad:Float;

  public function new(member:String,
      pose:Transform3,
      policy:AssemblyPosePolicy,
      source:SensorFrame,
      position:Float,
      angle:Float) {
    this.member = member;
    this.pose = pose;
    frameId = policy.targetFrame;
    calibrationId = policy.calibrationId;
    clockId = policy.clockId;
    sequence = source.sequence;
    acquiredAtNs = source.sourceTimestampNs;
    positionErrorM = position;
    angleErrorRad = angle;
  }
}

/**
 * Validates detector/CAD registration inputs in one calibrated frame and clock.
 * A batch commits sequence history only after all estimates qualify. Static
 * fixtures/trays retain these poses for the operation; this is not visual servo.
 */
class AssemblyPoseInput {
  final policy:AssemblyPosePolicy;
  final targetTsource:Transform3;
  final previous:Map<String, {sequence:Int64, time:Int64}> = [];

  public function new(frames:FrameTree3, policy:AssemblyPosePolicy) {
    if (frames == null || policy == null) throw "Pose input needs frame calibration and policy";
    for (name in [policy.sensorId, policy.sourceFrame, policy.targetFrame, policy.clockId, policy.calibrationId]) {
      if (name == null || name.trim() == "" || name == "unspecified")
        throw "Pose input needs explicit identity/frame/clock/calibration";
    }
    if (Int64.compare(policy.maximumAgeNs, Int64.ofInt(0)) <= 0 || !Math.isFinite(policy.minimumConfidence)
      || policy.minimumConfidence < 0 || policy.minimumConfidence > 1) {
      throw "Pose input needs bounded age and confidence";
    }
    for (value in [policy.maximumPositionErrorM, policy.maximumAngleErrorRad]) {
      if (!Math.isFinite(value) || value <= 0) throw "Pose input needs positive finite error limits";
    }
    for (value in [policy.calibrationPositionErrorM, policy.calibrationAngleErrorRad]) {
      if (!Math.isFinite(value) || value < 0) throw "Pose calibration error bounds must be finite and nonnegative";
    }
    if (policy.maximumAngleErrorRad > Math.PI || policy.calibrationAngleErrorRad > Math.PI)
      throw "Pose angular bounds cannot exceed pi radians";
    this.policy = {
      sensorId: policy.sensorId,
      sourceFrame: policy.sourceFrame,
      targetFrame: policy.targetFrame,
      clockId: policy.clockId,
      calibrationId: policy.calibrationId,
      maximumAgeNs: policy.maximumAgeNs,
      minimumConfidence: policy.minimumConfidence,
      maximumPositionErrorM: policy.maximumPositionErrorM,
      maximumAngleErrorRad: policy.maximumAngleErrorRad,
      calibrationPositionErrorM: policy.calibrationPositionErrorM,
      calibrationAngleErrorRad: policy.calibrationAngleErrorRad
    };
    targetTsource = frames.lookup(policy.targetFrame, policy.sourceFrame);
    validatePose(targetTsource);
  }

  public function qualify(observation:AssemblyPoseObservation, nowNs:Int64):AssemblyPoseEstimate
    return qualifyBatch([observation], nowNs)[0];

  public function qualifyBatch(observations:Array<AssemblyPoseObservation>, nowNs:Int64):Array<AssemblyPoseEstimate> {
    if (observations == null || observations.length == 0 || Int64.compare(nowNs, Int64.ofInt(0)) < 0)
      throw "Pose input needs a nonempty observation batch and current clock";
    var seen:Map<String, Bool> = [], accepted:Array<AssemblyPoseEstimate> = [];
    for (observation in observations) {
      if (observation == null || observation.member == null || observation.member == ""
        || seen.exists(observation.member)) {
        throw "Pose batch needs distinct identified members";
      }
      seen.set(observation.member, true);
      var f = observation.frame;
      if (f == null || f.sensorId != policy.sensorId || f.frameId != policy.sourceFrame
        || (switch f.kind {
          case "camera" | "camera_detections" | "pose_estimate": false;
          default: true;
        })
          || f.sourceClockId != policy.clockId || f.receivedClockId != policy.clockId) {
        throw "Pose observation source/frame/clock does not match calibration";
      }
      var zero = Int64.ofInt(0);
      if (Int64.compare(f.sequence, zero) <= 0 || Int64.compare(f.sourceTimestampNs, zero) < 0
        || Int64.compare(f.receivedTimestampNs, f.sourceTimestampNs) < 0
        || Int64.compare(nowNs, f.receivedTimestampNs) < 0
        || Int64.compare(nowNs - f.sourceTimestampNs, policy.maximumAgeNs) > 0) {
        throw "Pose observation is stale, future-dated or has invalid sequence/receipt time";
      }
      var last = previous.get(observation.member);
      if (last != null && (Int64.compare(f.sequence, last.sequence) <= 0
        || Int64.compare(f.sourceTimestampNs, last.time) < 0)) {
        throw "Pose observation was repeated or its source clock regressed";
      }
      if (!Math.isFinite(observation.confidence) || observation.confidence < policy.minimumConfidence
        || observation.confidence > 1) {
        throw "Pose observation confidence is insufficient";
      }
      for (value in [observation.positionErrorM, observation.angleErrorRad]) {
        if (!Math.isFinite(value) || value < 0) throw "Pose observation needs finite nonnegative error bounds";
      }
      if (observation.angleErrorRad > Math.PI) throw "Pose angle error cannot exceed pi radians";
      validatePose(observation.frameTmember);
      // A calibration rotation moves the observed origin by a range-dependent
      // chord. Pose errors are bounds, not covariances or confidence scores.
      var position = policy.calibrationPositionErrorM + observation.positionErrorM
        + 2 * (observation.frameTmember.translation().norm() + observation.positionErrorM)
        * Math.sin(policy.calibrationAngleErrorRad / 2);
      var angle = policy.calibrationAngleErrorRad + observation.angleErrorRad;
      if (position > policy.maximumPositionErrorM || angle > policy.maximumAngleErrorRad)
        throw "Pose observation plus calibration exceeds the operation error budget";
      accepted.push(new AssemblyPoseEstimate(observation.member,
        targetTsource.compose(observation.frameTmember),
        policy,
        f,
        position,
        angle));
    }
    for (estimate in accepted) {
      previous.set(estimate.member,
        {sequence: estimate.sequence, time: estimate.acquiredAtNs});
    }
    return accepted;
  }

  static function validatePose(p:Transform3):Void {
    if (p == null) throw "Pose observation/calibration is missing";
    for (value in [p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw]) {
      if (!Math.isFinite(value)) throw "Pose observation/calibration must be finite";
    }
  }
}
