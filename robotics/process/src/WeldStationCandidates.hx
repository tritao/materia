package materia.process;

import materia.process.WeldStationPlanner.WeldStationCandidate;
import materia.spatial.Pose2;
import materia.spatial.Vec3;

/** Optional polar-position and heading grid resolution for `WeldStationCandidates.aroundWithHeadings`. */
typedef WeldStationGridOptions = {
  ?radialSteps:Int,
  ?positionSectors:Int,
  ?headingSamples:Int
}

/**
 * Parking candidates around the bounds of CAD seam endpoints in their work frame.
 * Standoff is measured from the mounted arm, not the chassis: a long carrier can park its
 * arm close to work while keeping its deck farther away. The work frame defines the grid's
 * axes, so translating or rotating the work translates or rotates every candidate.
 * These are proposals only; navigation, reach and swept clearance decide their coverage.
 */
class WeldStationCandidates {
  /**
   * Propose a polar grid of arm-mount positions with an independent base-heading grid.
   * The original `around` form remains useful when the base should face the work centre.
   */
  public static function aroundWithHeadings(points:Array<Vec3>,
      map_T_work:Pose2,
      chassis_T_arm:Vec3,
      minimumStandoff:Float,
      maximumStandoff:Float,
      ?grid:WeldStationGridOptions):Array<WeldStationCandidate> {
    final radialSteps = grid?.radialSteps ?? 3;
    final positionSectors = grid?.positionSectors ?? 12;
    final headingSamples = grid?.headingSamples ?? 4;
    if (headingSamples < 1) throw "Station heading grid needs at least one heading";
    final sites = around(points,
      map_T_work,
      chassis_T_arm,
      minimumStandoff,
      maximumStandoff,
      radialSteps,
      positionSectors);
    final result:Array<WeldStationCandidate> = [];
    for (siteIndex in 0...sites.length) {
      final site = sites[siteIndex];
      final armMap = site.pose.compose(Pose2(chassis_T_arm.x, chassis_T_arm.y));
      final armWork = armMap.relativeTo(map_T_work);
      final position = (siteIndex / radialSteps).toInt();
      final radial = siteIndex % radialSteps;
      for (heading in 0...headingSamples) {
        final yaw = 2 * Math.PI * heading / headingSamples;
        final c = Math.cos(yaw);
        final s = Math.sin(yaw);
        final baseX = armWork.x - (c * chassis_T_arm.x - s * chassis_T_arm.y);
        final baseY = armWork.y - (s * chassis_T_arm.x + c * chassis_T_arm.y);
        result.push(WeldStationCandidate('station:$position:$radial:$heading',
          map_T_work.compose(Pose2(baseX, baseY, yaw))));
      }
    }
    return result;
  }

  public static function around(points:Array<Vec3>,
      map_T_work:Pose2,
      chassis_T_arm:Vec3,
      minimumStandoff:Float,
      maximumStandoff:Float,
      radialSteps:Int = 3,
      headings:Int = 12):Array<WeldStationCandidate> {
    if (points == null || points.length == 0 || map_T_work == null || chassis_T_arm
      == null) {
      throw "Station candidates require seam endpoints, work placement and the mounted arm offset";
    }
    if (!Math.isFinite(minimumStandoff)
      || !Math.isFinite(maximumStandoff) || minimumStandoff <= 0 || maximumStandoff < minimumStandoff || radialSteps < 1
      || headings < 4) {
      throw "Station candidates require positive standoffs, ordered bounds and a finite sampling grid";
    }
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    for (point in points) {
      if (point == null || !Math.isFinite(point.x)
        || !Math.isFinite(point.y) || !Math.isFinite(point.z)) {
        throw "Station candidate seam endpoints must be finite";
      }
      minX = Math.min(minX, point.x);
      minY = Math.min(minY, point.y);
      maxX = Math.max(maxX, point.x);
      maxY = Math.max(maxY, point.y);
    }
    if (!Math.isFinite(chassis_T_arm.x) || !Math.isFinite(chassis_T_arm.y)
      || !Math.isFinite(chassis_T_arm.z)) {
      throw "Station candidate arm offset must be finite";
    }
    final x = minX / 2 + maxX / 2;
    final y = minY / 2 + maxY / 2;
    final result:Array<WeldStationCandidate> = [];
    for (heading in 0...headings) {
      final yaw = 2 * Math.PI * heading / headings;
      final c = Math.cos(yaw);
      final s = Math.sin(yaw);
      for (radial in 0...radialSteps) {
        final distance = radialSteps
          == 1 ? minimumStandoff : minimumStandoff + (maximumStandoff - minimumStandoff) * radial / (radialSteps - 1);
        final armX = x - c * distance;
        final armY = y - s * distance;
        final baseX = armX - (c * chassis_T_arm.x - s * chassis_T_arm.y);
        final baseY = armY - (s * chassis_T_arm.x + c * chassis_T_arm.y);
        result.push(WeldStationCandidate('station:$heading:$radial',
          map_T_work.compose(Pose2(baseX, baseY, yaw))));
      }
    }
    return result;
  }
}
