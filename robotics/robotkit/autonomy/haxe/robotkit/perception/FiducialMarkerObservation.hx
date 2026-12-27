package robotkit.perception;

import spatialkit.Pose2;
import spatialkit.Transform3;

/** Typed detector result for one fiducial pose in its camera frame. */
class FiducialMarkerObservation {
  public final markerId:Int;
  public final pose:Pose2;
  /** Full camera-frame pose when supplied by a 3D detector. */
  public final pose3:Null<Transform3>;
  public final confidence:Float;

  public function new(markerId:Int, pose:Pose2, confidence:Float, ?pose3:Transform3) {
    if (markerId < 0 || pose == null || !Math.isFinite(confidence) || confidence < 0.0 || confidence
      > 1.0) {
      throw "Fiducial observation requires a non-negative marker ID, pose, and confidence from zero to one";
    }
    this.markerId = markerId;
    this.pose = new Pose2(pose.x, pose.y, pose.yaw);
    this.pose3 = pose3 == null ? null : Transform3.checked(pose3, "Pose3", 1e-6);
    this.confidence = confidence;
  }

  /** Creates an observation whose translation and orientation use camera 3D axes. */
  public static function fromPose3(markerId:Int, pose:Transform3, confidence:Float):FiducialMarkerObservation {
    var checked = Transform3.checked(pose, "Pose3", 1e-6);
    return new FiducialMarkerObservation(markerId, new Pose2(checked.x, checked.y, checked.toYaw()), confidence,
      checked);
  }
}
