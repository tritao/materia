package robotkit.localization;

import robotkit.autonomy.mobile.HolonomicOdometry;
import robotkit.core.RobotSnapshot;
import spatialkit.Pose2;

/**
 * Wheel odometry for a three-wheel omni/kiwi base exposed as an `odom` to
 * `base` localization service, mirroring `WheelOdometryLocalization`.
 * `HolonomicDrive.createOdometry()` returns `null` because the common drive
 * interface is typed to differential odometry, so this takes the wheel
 * joints/geometry directly from the authored holonomic role.
 */
class HolonomicOdometryLocalization implements Localization {

  final odometry:HolonomicOdometry;
  var varianceX:Float = 0.0;
  var varianceY:Float = 0.0;
  var varianceYaw:Float = 0.0;
  var currentState:Null<LocalizationState> = null;

  public function new(wheelJoints:Array<Int>,
      wheelRadius:Float,
      baseRadius:Float,
      public final referenceFrame:String = "odom",
      public final bodyFrame:String = "base",
      public final variancePerMeter:Float = 0.01,
      public final yawVariancePerRadian:Float = 0.02,
      ?initialPose:Pose2) {
    if (!Math.isFinite(variancePerMeter) || variancePerMeter < 0.0 || !Math.isFinite(yawVariancePerRadian)
      || yawVariancePerRadian < 0.0) {
      throw "Holonomic odometry noise rates must be finite and non-negative";
    }
    odometry = HolonomicOdometry(wheelJoints, wheelRadius, baseRadius, initialPose);
  }

  public function update(snapshot:RobotSnapshot):LocalizationState {
    final pose = odometry.update(snapshot);
    varianceX += variancePerMeter * Math.abs(odometry.lastDistance);
    varianceY += variancePerMeter * Math.abs(odometry.lastLateralDistance);
    varianceYaw += yawVariancePerRadian * Math.abs(odometry.lastHeadingChange);
    currentState = LocalizationState(snapshot.sourceSequence,
      pose,
      referenceFrame,
      bodyFrame,
      PoseCovariance2(varianceX, 0.0, 0.0, varianceY, 0.0, varianceYaw),
      LocalizationQuality.Degraded,
      snapshot.sourceTimestampNs,
      snapshot.receivedTimestampNs,
      snapshot.sourceClockId,
      snapshot.receivedClockId);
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
