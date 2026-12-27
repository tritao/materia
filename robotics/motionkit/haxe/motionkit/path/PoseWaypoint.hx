package motionkit.path;

import spatialkit.Transform3;

/** Authored pose and maximum Cartesian and angular error, in metres and radians. */
class PoseWaypoint {
  public final pose:Transform3;
  public final positionTolerance:Float;
  public final orientationTolerance:Float;

  public function new(pose:Transform3, positionTolerance:Float, orientationTolerance:Float) {
    if (!Math.isFinite(positionTolerance) || positionTolerance < 0.0 || !Math.isFinite(orientationTolerance)
      || orientationTolerance < 0.0) {
      throw "Pose tolerances must be finite and non-negative";
    }
    this.pose = Transform3.checked(pose, "PoseWaypoint", 1e-6);
    this.positionTolerance = positionTolerance;
    this.orientationTolerance = orientationTolerance;
  }
}
