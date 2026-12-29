package materia.robot.perception;

import materia.spatial.Pose2;

/** Detected dock pose and a configured approach pose in the same frame. */
class DockingTarget {
  public final approachPose:Pose2;

  public function new(public final detection:Detection, approachPose:Pose2) {
    if (detection == null || approachPose == null) throw "Docking target requires a detection and approach pose";
    this.approachPose = Pose2(approachPose.x, approachPose.y, approachPose.yaw);
  }
}
