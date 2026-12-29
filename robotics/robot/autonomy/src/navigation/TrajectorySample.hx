package materia.robot.navigation;

import materia.robot.mobile.Twist2;
import materia.spatial.Pose2;

/** One immutable pose and body velocity sample along a trajectory. */
class TrajectorySample {
  public final pose:Pose2;
  public final twist:Twist2;

  public function new(public final timeFromStartSeconds:Float, pose:Pose2, twist:Twist2) {
    if (!Math.isFinite(timeFromStartSeconds) || timeFromStartSeconds < 0.0
      || pose == null || twist == null) {
      throw "Trajectory samples require a finite time, pose, and twist";
    }
    this.pose = Pose2(pose.x, pose.y, pose.yaw);
    this.twist = Twist2(twist.linear, twist.angular, twist.lateral);
  }
}
