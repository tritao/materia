package materia.robot.navigation;

import materia.spatial.Pose2;

/** Framed target pose and arrival tolerances for path following. */
class NavigationGoal {
  public final pose:Pose2;

  public function new(pose:Pose2,
      public final frameId:String = "map",
      public final positionTolerance:Float = 0.1,
      public final headingTolerance:Float = 0.1) {
    if (pose == null || frameId == null || frameId == ""
      || !Math.isFinite(positionTolerance) || positionTolerance <= 0.0 || !Math.isFinite(headingTolerance)
      || headingTolerance <= 0.0) {
      throw "Navigation goal requires a pose, frame, and positive finite tolerances";
    }
    this.pose = Pose2(pose.x, pose.y, pose.yaw);
  }
}
