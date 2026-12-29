package materia.robot.localization;

import materia.robot.core.RobotSnapshot;
import materia.robot.localization.LocalizationQuality;
import materia.spatial.Pose2;
import std.Int64;

/** Fuses wheel odometry with covariance-weighted external planar pose observations. */
class PoseFusionLocalization implements Localization {
  public final options:PoseFusionOptions;

  var latestOdometry:Null<LocalizationState> = null;
  var currentState:Null<LocalizationState> = null;
  var referenceFromOdometry:Null<Pose2> = null;
  var correctionCovariance:PoseCovariance2 = PoseCovariance2(1.0e6, 0.0, 0.0, 1.0e6, 0.0, 1.0e6);
  var hasAbsoluteObservation = false;
  var absoluteQuality:LocalizationQuality = Degraded;
  var lastAbsoluteReceivedTimestampNs:Null<Int64> = null;
  var lastAbsoluteReceivedClockId:String = "";
  var appliedStaleSeconds:Float = 0.0;
  final sourceOrders:Map<String, AbsoluteObservationOrder> = Map();

  public function new(public final odometry:Localization,
      public final frames:FrameTree2,
      public final referenceFrame:String = "map",
      public final bodyFrame:String = "base",
      ?options:PoseFusionOptions) {
    if (odometry == null || frames == null
      || referenceFrame == null || referenceFrame == "" || bodyFrame == null || bodyFrame == ""
      || referenceFrame == bodyFrame) {
      throw "Pose fusion requires odometry, a frame tree, and distinct frame IDs";
    }
    this.options = options ?? PoseFusionOptions();
  }

  public function update(snapshot:RobotSnapshot):LocalizationState {
    final odom = odometry.update(snapshot);
    latestOdometry = odom;
    ensureReferenceFromOdometry(odom.referenceFrame);
    ageCorrectionCovariance(odom);
    return publish(odom);
  }

  /** Fuses an external pose observation after transforming both frames explicitly. */
  public function fuse(observation:LocalizationState):LocalizationState {
    if (observation == null || observation.quality
      == LocalizationQuality.Invalid) {
      throw "Pose fusion requires a valid external localization observation";
    }
    final odom = latestOdometry;
    if (odom == null) throw "Pose fusion requires an odometry update before an external observation";
    if (odom.bodyFrame
      != bodyFrame) {
      throw 'Odometry body frame "${odom.bodyFrame}" does not match fusion body frame "$bodyFrame"';
    }

    ageCorrectionCovariance(odom);
    // Receive timestamps are comparable only when they share a local clock.
    if (observation.receivedClockId != odom.receivedClockId) return publish(odom);
    final observationAge = elapsedSeconds(odom.receivedTimestampNs, observation.receivedTimestampNs);
    if (observationAge > options.maxObservationAgeSeconds) return publish(odom);

    final previousOrder = sourceOrders.get(observation.sourceClockId);
    if (previousOrder != null && (Int64.compare(observation.sequence, previousOrder.sequence) <= 0
      || Int64.compare(observation.sourceTimestampNs,
      previousOrder.timestampNs) < 0)) {
      return publish(odom);
    }

    final referenceFromObservation = observation.referenceFrame == referenceFrame
      ? Pose2() : frames.lookup(referenceFrame,
      observation.referenceFrame);
    final observationBodyInTarget = observation.bodyFrame == bodyFrame
      ? Pose2() : frames.lookup(observation.bodyFrame,
      bodyFrame);
    final absoluteBodyPose = referenceFromObservation.compose(observation.pose).compose(observationBodyInTarget);

    var poseForCorrection = absoluteBodyPose;
    if (hasAbsoluteObservation && referenceFromOdometry != null) {
      final predictedPose = referenceFromOdometry.compose(odom.pose);
      final innovation = absoluteBodyPose.relativeTo(predictedPose);
      final positionInnovation = Math.sqrt(innovation.x * innovation.x + innovation.y * innovation.y);
      if (positionInnovation > options.maxPositionInnovationMeters
        || Math.abs(innovation.yaw) > options.maxYawInnovationRadians) {
        absoluteQuality = Degraded;
        return publish(odom);
      }

      // Bound each accepted correction so a returning absolute source cannot
      // snap the fused pose in one update.
      final correctionScale = positionInnovation
        > options.maxCorrectionStepMeters ? options.maxCorrectionStepMeters / positionInnovation : 1.0;
      final correctionYaw = clamp(innovation.yaw, -options.maxCorrectionStepRadians, options.maxCorrectionStepRadians);
      poseForCorrection = predictedPose.compose(Pose2(innovation.x * correctionScale,
        innovation.y * correctionScale,
        correctionYaw));
    }

    final odometryInverse = Pose2().relativeTo(odom.pose);
    final measuredCorrection = poseForCorrection.compose(odometryInverse);
    final summedCovariance = addCovariance(observation.covariance, odom.covariance);
    // This first planar fusion pass weights x, y, and yaw independently.
    final measurementCovariance = PoseCovariance2(summedCovariance.xx,
      0.0,
      0.0,
      summedCovariance.yy,
      0.0,
      summedCovariance.yawYaw);

    final prior = referenceFromOdometry;
    if (prior == null) {
      referenceFromOdometry = measuredCorrection;
      correctionCovariance = measurementCovariance;
    } else {
      final fusedX = fuseAxis(prior.x, correctionCovariance.xx, measuredCorrection.x, measurementCovariance.xx);
      final fusedY = fuseAxis(prior.y, correctionCovariance.yy, measuredCorrection.y, measurementCovariance.yy);
      final yawMeasurement = prior.yaw + Pose2.wrapAngle(measuredCorrection.yaw - prior.yaw);
      final fusedYaw = fuseAxis(prior.yaw, correctionCovariance.yawYaw, yawMeasurement, measurementCovariance.yawYaw);
      referenceFromOdometry = Pose2(fusedX.value, fusedY.value, fusedYaw.value);
      correctionCovariance = PoseCovariance2(fusedX.variance, 0.0, 0.0, fusedY.variance, 0.0, fusedYaw.variance);
    }
    hasAbsoluteObservation = true;
    absoluteQuality = observation.quality;
    sourceOrders.set(observation.sourceClockId,
      AbsoluteObservationOrder(observation.sequence, observation.sourceTimestampNs));
    lastAbsoluteReceivedTimestampNs = observation.receivedTimestampNs;
    lastAbsoluteReceivedClockId = observation.receivedClockId;
    appliedStaleSeconds = 0.0;
    return publish(odom);
  }

  public function state():Null<LocalizationState> return currentState;

  public function reset(?pose:Pose2):Void {
    odometry.reset(pose);
    latestOdometry = null;
    currentState = null;
    referenceFromOdometry = null;
    correctionCovariance = PoseCovariance2(1.0e6, 0.0, 0.0, 1.0e6, 0.0, 1.0e6);
    hasAbsoluteObservation = false;
    absoluteQuality = Degraded;
    lastAbsoluteReceivedTimestampNs = null;
    lastAbsoluteReceivedClockId = "";
    appliedStaleSeconds = 0.0;
    sourceOrders.clear();
  }

  function ensureReferenceFromOdometry(odometryReference:String):Void {
    if (referenceFromOdometry != null) return;
    if (referenceFrame == odometryReference) {
      referenceFromOdometry = Pose2();
      return;
    }
    try {
      referenceFromOdometry = frames.lookup(referenceFrame, odometryReference);
    } catch (_:Exception) {
      // Without a known transform, publish Invalid until an absolute pose arrives.
    }
  }

  function publish(odom:LocalizationState):LocalizationState {
    ageCorrectionCovariance(odom);
    final correction:Null<Pose2> = referenceFromOdometry;
    final pose = correction?.compose(odom.pose) ?? Pose2();
    final quality = switch odom.quality {
      case Invalid:
        Invalid;
      case _:
        if (hasAbsoluteObservation && absoluteQuality == LocalizationQuality.Good
          && isAbsoluteFresh(odom)) Good else if (correction == null) Invalid else Degraded;
    };
    final covariance = PoseCovariance2(odom.covariance.xx + correctionCovariance.xx,
      odom.covariance.xy + correctionCovariance.xy,
      odom.covariance.xYaw + correctionCovariance.xYaw,
      odom.covariance.yy + correctionCovariance.yy,
      odom.covariance.yYaw + correctionCovariance.yYaw,
      odom.covariance.yawYaw + correctionCovariance.yawYaw);
    currentState = LocalizationState(odom.sequence, pose, referenceFrame, bodyFrame, covariance, quality, {
      sourceTimestampNs: odom.sourceTimestampNs,
      receivedTimestampNs: odom.receivedTimestampNs,
      sourceClockId: odom.sourceClockId,
      receivedClockId: odom.receivedClockId
    });
    return currentState;
  }

  function ageCorrectionCovariance(odom:LocalizationState):Void {
    final lastReceived = lastAbsoluteReceivedTimestampNs;
    if (!hasAbsoluteObservation
      || lastReceived == null || odom.receivedClockId != lastAbsoluteReceivedClockId) {
      return;
    }
    final age = elapsedSeconds(odom.receivedTimestampNs, lastReceived);
    final staleSeconds = Math.max(0.0, age - options.absoluteTimeoutSeconds);
    final newlyStaleSeconds = Math.max(0.0, staleSeconds - appliedStaleSeconds);
    if (newlyStaleSeconds > 0.0) {
      final growth = options.staleCovarianceGrowthPerSecond * newlyStaleSeconds;
      correctionCovariance = PoseCovariance2(correctionCovariance.xx + growth,
        correctionCovariance.xy,
        correctionCovariance.xYaw,
        correctionCovariance.yy + growth,
        correctionCovariance.yYaw,
        correctionCovariance.yawYaw + growth);
    }
    appliedStaleSeconds = Math.max(appliedStaleSeconds, staleSeconds);
  }

  function isAbsoluteFresh(odom:LocalizationState):Bool {
    final lastReceived = lastAbsoluteReceivedTimestampNs;
    if (!hasAbsoluteObservation
      || lastReceived == null || odom.receivedClockId != lastAbsoluteReceivedClockId) {
      return false;
    }
    return elapsedSeconds(odom.receivedTimestampNs, lastReceived) <= options.absoluteTimeoutSeconds;
  }

  static function elapsedSeconds(later:Int64, earlier:Int64):Float {
    if (Int64.compare(later, earlier) <= 0) return 0.0;
    return Int64.toFloat(Int64.sub(later, earlier)) / 1000000000.0;
  }

  static function clamp(value:Float, minimum:Float, maximum:Float):Float return Math.max(minimum,
    Math.min(maximum, value));

  static function fuseAxis(prior:Float, priorVariance:Float, measurement:Float, measurementVariance:Float):FusedAxis {
    final sum = priorVariance + measurementVariance;
    if (sum <= 1e-12) return FusedAxis(measurement, 0.0);
    final gain = priorVariance / sum;
    return FusedAxis(prior + gain * (measurement - prior), priorVariance * measurementVariance / sum);
  }

  static function addCovariance(left:PoseCovariance2,
      right:PoseCovariance2):PoseCovariance2 return PoseCovariance2(left.xx + right.xx,
    left.xy + right.xy,
    left.xYaw + right.xYaw,
    left.yy + right.yy,
    left.yYaw + right.yYaw,
    left.yawYaw + right.yawYaw);
}

private class AbsoluteObservationOrder {

  public function new(public final sequence:Int64, public final timestampNs:Int64) {}
}

private class FusedAxis {

  public function new(public final value:Float, public final variance:Float) {}
}
