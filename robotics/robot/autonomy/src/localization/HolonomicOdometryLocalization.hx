package materia.robot.localization;

import materia.robot.autonomy.mobile.HolonomicOdometry;
import materia.robot.core.RobotSnapshot;
import materia.spatial.Pose2;

/** Optional frames, variance rates, and initial pose for HolonomicOdometryLocalization. */
typedef HolonomicOdometryOptions = {
  ?referenceFrame:String,
  ?bodyFrame:String,
  ?variancePerMeter:Float,
  ?yawVariancePerRadian:Float,
  ?initialPose:Pose2
}

/**
 * Wheel odometry for a three-wheel omni/kiwi base exposed as an `odom` to
 * `base` localization service, mirroring `WheelOdometryLocalization`.
 * `HolonomicDrive.createOdometry()` returns `null` because the common drive
 * interface is typed to differential odometry, so this takes the wheel
 * joints/geometry directly from the authored holonomic role.
 */
class HolonomicOdometryLocalization implements Localization {
  public final referenceFrame:String;
  public final bodyFrame:String;
  public final variancePerMeter:Float;
  public final yawVariancePerRadian:Float;

  final odometry:HolonomicOdometry;
  var varianceX:Float = 0.0;
  var varianceY:Float = 0.0;
  var varianceYaw:Float = 0.0;
  var currentState:Null<LocalizationState> = null;

  public function new(wheelJoints:Array<Int>,
      wheelRadius:Float,
      baseRadius:Float,
      ?options:HolonomicOdometryOptions) {
    final variancePerMeter = options?.variancePerMeter ?? 0.01;
    final yawVariancePerRadian = options?.yawVariancePerRadian ?? 0.02;
    if (!Math.isFinite(variancePerMeter) || variancePerMeter < 0.0 || !Math.isFinite(yawVariancePerRadian)
      || yawVariancePerRadian < 0.0) {
      throw "Holonomic odometry noise rates must be finite and non-negative";
    }
    referenceFrame = options?.referenceFrame ?? "odom";
    bodyFrame = options?.bodyFrame ?? "base";
    this.variancePerMeter = variancePerMeter;
    this.yawVariancePerRadian = yawVariancePerRadian;
    odometry = HolonomicOdometry(wheelJoints, wheelRadius, baseRadius, options?.initialPose);
  }

  public function update(snapshot:RobotSnapshot):LocalizationState {
    final pose = odometry.update(snapshot);
    varianceX += variancePerMeter * Math.abs(odometry.lastDistance);
    varianceY += variancePerMeter * Math.abs(odometry.lastLateralDistance);
    varianceYaw += yawVariancePerRadian * Math.abs(odometry.lastHeadingChange);
    currentState = LocalizationState(snapshot.sourceSequence, pose, referenceFrame, bodyFrame,
      PoseCovariance2(varianceX, 0.0, 0.0, varianceY, 0.0, varianceYaw), LocalizationQuality.Degraded, {
        sourceTimestampNs: snapshot.sourceTimestampNs,
        receivedTimestampNs: snapshot.receivedTimestampNs,
        sourceClockId: snapshot.sourceClockId,
        receivedClockId: snapshot.receivedClockId
      });
    return currentState;
  }

  public function state():Null<LocalizationState> return currentState;

  public function reset(?pose:Pose2):Void {
    odometry.reset(pose);
    varianceX = 0.0;
    varianceY = 0.0;
    varianceYaw = 0.0;
    currentState = null;
  }
}
