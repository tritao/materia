package materia.robot.navigation;

import materia.robot.mobile.PlanarMath;
import materia.spatial.Pose2;

/** Immutable polyline of planar poses expressed in one named frame. */
class Path {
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

  public function count():Int return waypoints.length;

  /** Returns the accumulated arc length at one authored waypoint. */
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

  /** Returns the path pose at an arc-length distance from its start. */
  public function poseAt(distance:Float):Pose2 {
    if (!Math.isFinite(distance)) throw "Path distance must be finite";
    if (distance <= 0.0) return start();
    if (distance >= length) return goal();
    for (index in 0...waypoints.length - 1) {
      final startDistance = distances[index];
      final endDistance = distances[index + 1];
      final segmentLength = endDistance - startDistance;
      if (segmentLength <= 1e-9 || distance > endDistance) continue;
      final alpha = (distance - startDistance) / segmentLength;
      final from = waypoints[index];
      final to = waypoints[index + 1];
      final yawDelta = Pose2.wrapAngle(to.yaw - from.yaw);
      return Pose2(from.x + (to.x - from.x) * alpha, from.y + (to.y - from.y) * alpha, from.yaw + yawDelta * alpha);
    }
    return goal();
  }

  /**
   * Projects onto a bounded, not-yet-traversed portion of the path. Progress
   * never moves backwards; callers can also cap forward progress to avoid
   * jumping onto a later branch at a crossing or loop.
   */
  public function project(pose:Pose2, minimumDistance:Float, ?maximumDistance:Float):PathProjection {
    if (pose == null || !Math.isFinite(minimumDistance) || (maximumDistance != null
      && !Math.isFinite(maximumDistance))) {
      throw "Path projection requires a pose and finite progress";
    }
    var minimum = minimumDistance < 0.0 ? 0.0 : minimumDistance;
    if (minimum > length) minimum = length;
    var maximum = maximumDistance ?? length;
    if (maximum < 0.0) maximum = 0.0;
    if (maximum > length) maximum = length;
    if (maximum < minimum) throw "Path projection maximum progress must not precede its minimum";
    var bestDistance = 1.0e300;
    var bestProgress = minimum;
    var bestSegment = -1;
    var bestPose:Null<Pose2> = null;
    var bestTangent = 0.0;
    var bestCrossTrack = 0.0;
    for (index in 0...waypoints.length - 1) {
      final startDistance = distances[index];
      final endDistance = distances[index + 1];
      final segmentLength = endDistance - startDistance;
      if (segmentLength <= 1e-9 || endDistance < minimum || startDistance > maximum) continue;
      final from = waypoints[index];
      final to = waypoints[index + 1];
      final dx = to.x - from.x;
      final dy = to.y - from.y;
      var alpha = ((pose.x - from.x) * dx + (pose.y - from.y) * dy) / (segmentLength * segmentLength);
      final minimumAlpha = Math.max(0.0, (minimum - startDistance) / segmentLength);
      final maximumAlpha = Math.min(1.0, (maximum - startDistance) / segmentLength);
      if (alpha < minimumAlpha) alpha = minimumAlpha;
      if (alpha > maximumAlpha) alpha = maximumAlpha;
      final candidate = startDistance + alpha * segmentLength;
      final px = from.x + alpha * dx;
      final py = from.y + alpha * dy;
      final errorX = pose.x - px;
      final errorY = pose.y - py;
      final squaredError = errorX * errorX + errorY * errorY;
      if (squaredError < bestDistance) {
        bestDistance = squaredError;
        bestProgress = candidate;
        bestSegment = index;
        final yawDelta = Pose2.wrapAngle(to.yaw - from.yaw);
        bestPose = Pose2(px, py, from.yaw + yawDelta * alpha);
        bestTangent = PlanarMath.atan2(dy, dx);
        bestCrossTrack = (dx * errorY - dy * errorX) / segmentLength;
      }
    }
    if (bestPose == null) throw "Path projection could not find a non-degenerate segment";
    return PathProjection(bestProgress,
      bestSegment,
      bestPose,
      bestTangent,
      bestCrossTrack,
      Math.sqrt(bestDistance));
  }

  /** Compatibility helper returning only the projected arc length. */
  public function nearestDistance(pose:Pose2,
      minimumDistance:Float):Float return project(pose, minimumDistance).distanceAlongPath;
}
