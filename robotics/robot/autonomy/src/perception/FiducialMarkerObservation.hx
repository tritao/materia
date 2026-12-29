package materia.robot.perception;

import materia.spatial.Pose2;
import materia.spatial.Transform3;

/** Typed detector result for one fiducial pose in its camera frame. */
class FiducialMarkerObservation {
  public final pose:Pose2;
  /** Full camera-frame pose when supplied by a 3D detector. */
  public final pose3:Null<Transform3>;

  public function new(public final markerId:Int, pose:Pose2, public final confidence:Float, ?pose3:Transform3) {
    if (markerId < 0 || pose == null || !Math.isFinite(confidence) || confidence < 0.0 || confidence
      > 1.0) {
      throw "Fiducial observation requires a non-negative marker ID, pose, and confidence from zero to one";
    }
    this.pose = Pose2(pose.x, pose.y, pose.yaw);
    this.pose3 = pose3 == null ? null : Transform3.checked(pose3, "Pose3", 1e-6);
  }

  /** Creates an observation whose translation and orientation use camera 3D axes. */
  public static function fromPose3(markerId:Int, pose:Transform3, confidence:Float):FiducialMarkerObservation {
    final checked = Transform3.checked(pose, "Pose3", 1e-6);
    return FiducialMarkerObservation(markerId, Pose2(checked.x, checked.y, checked.toYaw()), confidence,
      checked);
  }
}
