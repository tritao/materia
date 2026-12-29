package materia.robot.localization;

import materia.spatial.Pose2;

/** Static planar transform: child frame pose expressed in the parent frame. */
class FrameTransform2 {
  public final childPoseInParent:Pose2;

  public function new(public final parentFrame:String, public final childFrame:String, childPoseInParent:Pose2) {
    if (parentFrame == null || parentFrame == "" || childFrame == null || childFrame == "" || parentFrame
      == childFrame || childPoseInParent == null) {
      throw "Frame transform requires distinct frame IDs and a pose";
    }
    this.childPoseInParent = Pose2(childPoseInParent.x, childPoseInParent.y, childPoseInParent.yaw);
  }
}
