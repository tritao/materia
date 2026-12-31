package materia.automation.navigation;

import materia.facility.FacilityRoute;
import materia.robot.navigation.Path;
import materia.robot.navigation.PathSpeedLimit;

/** Turns a planned facility route into what a robot's navigation follows. */
class FacilityNavigation {
  /** The route's path, for a robot to follow. */
  public static function path(route:FacilityRoute):Path return Path(route.path.poses(), route.path.frameId);

  /** The route's lane speed limits, over the arc lengths of `path`. */
  public static function speedLimits(route:FacilityRoute):Array<PathSpeedLimit> return [for (limit in route.speedLimits())
    PathSpeedLimit(limit.startDistanceMeters, limit.endDistanceMeters, limit.maximumSpeedMetersPerSecond)];
}
