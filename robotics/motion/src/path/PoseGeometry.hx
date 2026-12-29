package materia.motion.path;

import materia.motion.path.OrientationPolicy;
import materia.spatial.Transform3;

/** Fixed-orientation pose path retaining its exact typed geometry. */
class PoseGeometry implements PosePrimitive implements PosePositionBound {
  public function positionErrorBound(control:Array<Array<Float>>, from:Float, to:Float):Float {
    final remainder = switch geometry {
      case line is materia.motion.path.LineSegment:
        return line.positionErrorBound(control, from, to);
      case arc is materia.motion.path.ArcSegment:
        materia.motion.path.HermitePositionBound.circle(arc.radius, (to - from) / arc.radius);
      case arc is materia.motion.path.CircularSegment:
        materia.motion.path.HermitePositionBound.circle(arc.radius, arc.sweepAngle * (to - from) / arc.length());
      case blend is materia.motion.path.QuinticBlend:
        return blend.positionErrorBound(control, from, to);
      case _:
        throw Exception("Unsupported path primitive kind: " + geometry.kind());
    };
    return materia.motion.path.HermitePositionBound.of(this, control, from, to, remainder);
  }
  public final orientation:Transform3;

  public function new(public final geometry:PathPrimitive,
      public final feed:Float,
      public final positionTolerance:Float,
      public final orientationTolerance:Float,
      ?orientation:Transform3) {
    if (geometry == null || geometry.length() <= 0.0
      || !Math.isFinite(feed) || feed <= 0.0) {
      throw "Pose geometry needs geometry and positive feed";
    }
    this.orientation = orientation ?? Transform3();
  }

  public function length():Float return geometry.length();
  public function startWaypoint():PoseWaypoint return waypoint(geometry.pointAt(0.0));
  public function endWaypoint():PoseWaypoint return waypoint(geometry.pointAt(geometry.length()));
  public function speedLimit():Float return feed;
  public function orientationPolicy():OrientationPolicy return OrientationPolicy.Fixed;
  public function derivativesAt(distance:Float):PoseDerivatives return PoseDerivatives.ofGeometry(geometry, distance);
  public function waypointAt(distance:Float):PoseWaypoint return waypoint(geometry.pointAt(distance));

  function waypoint(point:PathPoint):PoseWaypoint return PoseWaypoint(Transform3(point.x, point.y, point.z,
    orientation.qx, orientation.qy, orientation.qz, orientation.qw),
    positionTolerance,
    orientationTolerance);
}
