package materia.robot.autonomy.mobile;

import materia.robot.core.RobotSnapshot;
import materia.spatial.Pose2;
import std.Int64;

/** Wheel-position odometry that resets its integration baseline on source-clock changes. */
class DifferentialOdometry {
  /** +1 when a positive joint rate rolls the wheel forward, -1 when it rolls it back. */
  public final leftDirection:Int;
  public private(set) var lastDistance:Float = 0.0;
  public private(set) var lastHeadingChange:Float = 0.0;
  var pose:Pose2;
  var previousLeft:Null<Float> = null;
  var previousRight:Null<Float> = null;
  var previousTimestamp:Null<Int64> = null;
  var previousClock:Null<String> = null;

  public function new(public final leftWheelJoint:Int,
      public final rightWheelJoint:Int,
      public final wheelRadius:Float,
      public final trackWidth:Float,
      ?initialPose:Pose2,
      leftDirection:Int = 1,
      public final rightDirection:Int = 1) {
    if (leftWheelJoint < 0 || rightWheelJoint < 0
      || leftWheelJoint == rightWheelJoint) {
      throw "Odometry requires two distinct non-negative wheel joint indices";
    }
    if (!Math.isFinite(wheelRadius) || wheelRadius <= 0.0
      || !Math.isFinite(trackWidth) || trackWidth <= 0.0) {
      throw "Odometry dimensions must be finite and positive";
    }
    if (Math.abs(leftDirection) != 1
      || Math.abs(rightDirection) != 1) {
      throw "Odometry wheel directions must be 1 or -1";
    }
    this.leftDirection = leftDirection;
    pose = initialPose ?? Pose2();
  }

  /** Updates and returns odometry from an immutable RobotSnapshot. */
  public function update(snapshot:RobotSnapshot):Pose2 {
    if (snapshot == null) throw "Wheel odometry requires a robot snapshot";
    final positions = snapshot.positions;
    if (positions.length <= leftWheelJoint
      || positions.length <= rightWheelJoint) {
      throw "Wheel odometry joint index is outside the robot snapshot";
    }
    final left = positions.get(leftWheelJoint);
    final right = positions.get(rightWheelJoint);
    lastDistance = 0.0;
    lastHeadingChange = 0.0;
    final clockChanged = previousClock != null && previousClock != snapshot.sourceClockId;
    final timestampRegressed = previousTimestamp != null && Int64.compare(snapshot.sourceTimestampNs,
      previousTimestamp) <= 0;
    if (timestampRegressed && !clockChanged) return pose;
    if (previousLeft == null || previousRight == null || clockChanged) {
      setBaseline(snapshot, left, right);
      return pose;
    }
    final leftDistance = leftDirection * (left - previousLeft) * wheelRadius;
    final rightDistance = rightDirection * (right - previousRight) * wheelRadius;
    final distance = (leftDistance + rightDistance) * 0.5;
    final headingChange = (rightDistance - leftDistance) / trackWidth;
    lastDistance = distance;
    lastHeadingChange = headingChange;
    pose = pose.integrateDisplacement(distance, headingChange);
    setBaseline(snapshot, left, right);
    return pose;
  }

  public function current():Pose2 return pose;

  public function reset(?newPose:Pose2):Void {
    pose = newPose ?? Pose2();
    previousLeft = null;
    previousRight = null;
    previousTimestamp = null;
    previousClock = null;
    lastDistance = 0.0;
    lastHeadingChange = 0.0;
  }

  function setBaseline(snapshot:RobotSnapshot, left:Float, right:Float):Void {
    previousLeft = left;
    previousRight = right;
    previousTimestamp = snapshot.sourceTimestampNs;
    previousClock = snapshot.sourceClockId;
  }
}
