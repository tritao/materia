import materia.motion.path.OrientationPolicy;
import materia.motion.path.PathPoint;
import materia.motion.path.PathPrimitive;
import materia.motion.path.PosePrimitive;
import materia.motion.path.PoseWaypoint;
import materia.spatial.Transform3;

/** Exact geometric primitive for MotionKit's circular compiler test. */
class TestCircularPosePrimitive implements PosePrimitive {

  public function new(final geometry:PathPrimitive, final feed:Float) {}

  public function length():Float return geometry.length();
  public function startWaypoint():PoseWaypoint return waypoint(geometry.pointAt(0.0));
  public function endWaypoint():PoseWaypoint return waypoint(geometry.pointAt(geometry.length()));
  public function speedLimit():Float return feed;
  public function orientationPolicy():OrientationPolicy return Fixed;
  public function derivativesAt(distance:Float):materia.motion.path.PoseDerivatives return materia.motion
    .path.PoseDerivatives
    .numeric(this,
    distance);
  public function waypointAt(distance:Float):PoseWaypoint return waypoint(geometry.pointAt(distance));

  function waypoint(point:PathPoint):PoseWaypoint return PoseWaypoint(Transform3(point.x, point.y, point.z),
    0.0005,
    0.02);
}
