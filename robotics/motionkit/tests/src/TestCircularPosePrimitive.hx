import motionkit.path.OrientationPolicy;
import motionkit.path.PathPoint;
import motionkit.path.PathPrimitive;
import motionkit.path.PosePrimitive;
import motionkit.path.PoseWaypoint;
import spatialkit.Transform3;

/** Exact geometric primitive for MotionKit's circular compiler test. */
class TestCircularPosePrimitive implements PosePrimitive {

  public function new(final geometry:PathPrimitive, final feed:Float) {}

  public function length():Float return geometry.length();
  public function startWaypoint():PoseWaypoint return waypoint(geometry.pointAt(0.0));
  public function endWaypoint():PoseWaypoint return waypoint(geometry.pointAt(geometry.length()));
  public function speedLimit():Float return feed;
  public function orientationPolicy():OrientationPolicy return Fixed;
  public function derivativesAt(distance:Float):motionkit.path.PoseDerivatives return motionkit.path.PoseDerivatives
    .numeric(this,
    distance);
  public function waypointAt(distance:Float):PoseWaypoint return waypoint(geometry.pointAt(distance));

  function waypoint(point:PathPoint):PoseWaypoint return PoseWaypoint(Transform3(point.x, point.y, point.z),
    0.0005,
    0.02);
}
