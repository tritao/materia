package materia.robot.navigation;

import materia.spatial.Pose2;

/** Closest point on a path segment, with signed left-positive cross-track error. */
class PathProjection {

  public function new(public final distanceAlongPath:Float,
      public final segmentIndex:Int,
      public final pose:Pose2,
      public final tangentYaw:Float,
      public final crossTrackError:Float,
      public final distanceToPath:Float) {}
}
