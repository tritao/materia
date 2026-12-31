package materia.facility;

import materia.spatial.Pose2;

/** Immutable polyline of planar poses expressed in one named frame. */
class FloorPath {
  final waypoints:Array<Pose2>;
  final distances:Array<Float>;
  public final length:Float;

  public function new(waypoints:Array<Pose2>, public final frameId:String = "map") {
    if (waypoints == null || waypoints.length < 2) throw "A path requires at least two poses";
    if (frameId == null || frameId == "") throw "A path requires a frame ID";
    this.waypoints = [];
    distances = [0.0];
    var total = 0.0;
    for (index in 0...waypoints.length) {
      final point = waypoints[index];
      if (point == null) throw "Path poses cannot be null";
      this.waypoints.push(Pose2(point.x, point.y, point.yaw));
      if (index > 0) {
        final previous = waypoints[index - 1];
        final dx = point.x - previous.x;
        final dy = point.y - previous.y;
        total += Math.sqrt(dx * dx + dy * dy);
        distances.push(total);
      }
    }
    if (!Math.isFinite(total) || total <= 1e-9) throw "Path length must be finite and positive";
    length = total;
  }

  /** The accumulated arc length at one authored waypoint. */
  public function distanceAtWaypoint(index:Int):Float {
    if (index < 0 || index >= distances.length) throw "Path waypoint index is out of range";
    return distances[index];
  }

  public function start():Pose2 {
    final point = waypoints[0];
    return Pose2(point.x, point.y, point.yaw);
  }

  public function goal():Pose2 {
    final point = waypoints[waypoints.length - 1];
    return Pose2(point.x, point.y, point.yaw);
  }

  public function poses():Array<Pose2> return [for (point in waypoints) Pose2(point.x, point.y, point.yaw)];
}
