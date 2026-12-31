package materia.human.facility;

import materia.facility.FacilityRoute;
import materia.facility.FloorPath;

/**
 * Bridges facility routing to HumanWalker, so a person can walk a FacilityRoute (or any floor path).
 * HumanKit itself does not depend on the facility model; this small package is the one place that knows both.
 */
class FacilityWalk {
  /**
   * Floor points ([x, y], metres) along path's waypoints in order, for
   * HumanWalker.follow. Consecutive waypoints closer than a millimetre are
   * collapsed, so a route never carries a zero-length final segment that
   * would leave the walker's ending heading undefined.
   */
  public static function routeFromPath(path:FloorPath):Array<Array<Float>> {
    final points:Array<Array<Float>> = [];
    for (pose in path.poses()) {
      final point = [pose.x, pose.y];
      if (points.length == 0 || distance(points[points.length - 1], point) > 1e-3) points.push(point);
    }
    if (points.length < 2) throw "A facility path needs at least two distinct points to walk";
    return points;
  }

  /** Floor points along a facility route's path, from its origin to its destination station. */
  public static function routeFromFacilityRoute(route:FacilityRoute):Array<Array<Float>> return routeFromPath(route.path);

  static function distance(a:Array<Float>, b:Array<Float>):Float {
    final dx = a[0] - b[0];
    final dy = a[1] - b[1];
    return Math.sqrt(dx * dx + dy * dy);
  }
}
