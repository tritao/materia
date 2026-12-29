package materia.automation.facility;

import materia.robot.navigation.Path;
import materia.robot.navigation.PathSpeedLimit;
import materia.spatial.Pose2;

/** Plans the minimum-travel-time lane route between named facility stations. */
class FacilityRouter {

  public function new(public final facility:Facility, public final endpointToleranceMeters:Float = 0.1) {
    if (facility == null || !Math.isFinite(endpointToleranceMeters)
      || endpointToleranceMeters < 0.0) {
      throw "Facility router requires a facility and non-negative endpoint tolerance";
    }
  }

  /** Returns the least-time route, respecting lane speeds and one-way direction. */
  public function route(fromStationId:String,
      toStationId:String,
      ?unavailableLaneIds:Array<String>,
      ?laneSpeedLimits:Map<String, Float>):FacilityRoute {
    final start = facility.station(fromStationId);
    final goal = facility.station(toStationId);
    if (start == null || goal == null) throw "Facility route endpoints must name existing stations";
    if (fromStationId == toStationId) throw "Facility route requires distinct start and goal stations";
    if (start.frameId != goal.frameId) throw "Facility route endpoints must share a frame";

    final remaining = [for (station in facility.stations()) station.id];
    final travelTimes = Map<String, Float>();
    final previous = Map<String, FacilityRouteLeg>();
    travelTimes.set(fromStationId, 0.0);
    while (remaining.length > 0) {
      var current:Null<String> = null;
      var currentTime = 1.0e300;
      for (stationId in remaining) {
        final candidate = travelTimes.exists(stationId) ? travelTimes.get(stationId) : 1.0e300;
        if (candidate < currentTime || (candidate == currentTime && current != null && std.Comparison.compare(stationId,
          current) < 0)) {
          current = stationId;
          currentTime = candidate;
        }
      }
      if (current == null || currentTime >= 1.0e300) break;
      final currentId:String = current;
      remaining.remove(currentId);
      if (currentId == toStationId) break;

      for (lane in facility.lanes()) {
        if (unavailableLaneIds != null && unavailableLaneIds.contains(lane.id)) continue;
        final laneFrom = facility.station(lane.fromStationId);
        final laneTo = facility.station(lane.toStationId);
        if (laneFrom == null || laneTo == null || !near(lane.centerline.start(), laneFrom.pose)
          || !near(lane.centerline.goal(),
          laneTo.pose)) {
          continue;
        }
        var nextStationId:Null<String> = null;
        var reversed = false;
        if (lane.fromStationId == currentId) nextStationId = lane.toStationId;
        else if (lane.bidirectional && lane.toStationId == currentId) {
          nextStationId = lane.fromStationId;
          reversed = true;
        }
        if (nextStationId == null) continue;
        final nextId:String = nextStationId;
        if (!remaining.contains(nextId)) continue;
        final candidateTime = currentTime + lane.centerline.length / effectiveSpeed(lane, laneSpeedLimits);
        final oldTime = travelTimes.exists(nextId) ? travelTimes.get(nextId) : 1.0e300;
        if (candidateTime + 1e-9 < oldTime) {
          travelTimes.set(nextId, candidateTime);
          previous.set(nextId, FacilityRouteLeg(lane, currentId, nextId, reversed));
        }
      }
    }
    if (!previous.exists(toStationId))
      throw 'No directed facility route exists from "$fromStationId" to "$toStationId"';

    final legs:Array<FacilityRouteLeg> = [];
    var stationId = toStationId;
    while (stationId != fromStationId) {
      final leg:Null<FacilityRouteLeg> = previous.get(stationId);
      if (leg == null) throw "Facility route predecessor chain is incomplete";
      legs.push(leg);
      stationId = leg.fromStationId;
    }
    legs.reverse();
    final poses:Array<Pose2> = [];
    final legPoseRanges:Array<FacilityRoutePoseRange> = [];
    var maximumSpeed = 1.0e300;
    for (leg in legs) {
      final from = facility.station(leg.fromStationId);
      final to = facility.station(leg.toStationId);
      if (from == null || to == null) throw "Facility route contains a missing station";
      final lanePoses = leg.lane.centerline.poses();
      if (leg.reversed) lanePoses.reverse();
      requireEndpoint(lanePoses[0], from.pose, leg.lane.id);
      requireEndpoint(lanePoses[lanePoses.length - 1], to.pose, leg.lane.id);
      lanePoses[0] = Pose2(from.pose.x, from.pose.y, from.pose.yaw);
      lanePoses[lanePoses.length - 1] = Pose2(to.pose.x, to.pose.y, to.pose.yaw);
      final startIndex = poses.length == 0 ? 0 : poses.length - 1;
      if (poses.length == 0) poses.push(lanePoses[0]);
      else poses[poses.length - 1] = lanePoses[0];
      for (index in 1...lanePoses.length) poses.push(lanePoses[index]);
      final speed = effectiveSpeed(leg.lane, laneSpeedLimits);
      legPoseRanges.push(FacilityRoutePoseRange(startIndex, poses.length - 1, speed));
      maximumSpeed = Math.min(maximumSpeed, speed);
    }
    final routePath = Path(poses, start.frameId);
    final speedLimits:Array<PathSpeedLimit> =
      [for (range in legPoseRanges) PathSpeedLimit(routePath.distanceAtWaypoint(range.startIndex),
      routePath.distanceAtWaypoint(range.endIndex),
      range.maximumSpeed)];
    return FacilityRoute(facility.id, fromStationId, toStationId, legs, routePath, speedLimits, maximumSpeed);
  }

  static function effectiveSpeed(lane:Lane, limits:Null<Map<String, Float>>):Float {
    final limit = limits?.get(lane.id);
    if (limit == null) return lane.maximumSpeedMetersPerSecond;
    if (!Math.isFinite(limit) || limit <= 0.0) throw 'Lane "${lane.id}" has an invalid route speed limit';
    return Math.min(lane.maximumSpeedMetersPerSecond, limit);
  }

  function requireEndpoint(pathPose:Pose2, stationPose:Pose2, laneId:String):Void {
    final dx = pathPose.x - stationPose.x;
    final dy = pathPose.y - stationPose.y;
    if (Math.sqrt(dx * dx + dy * dy) > endpointToleranceMeters)
      throw 'Lane "$laneId" centerline does not reach its station endpoint';
  }

  function near(left:Pose2, right:Pose2):Bool {
    final dx = left.x - right.x;
    final dy = left.y - right.y;
    return Math.sqrt(dx * dx + dy * dy) <= endpointToleranceMeters;
  }
}

private class FacilityRoutePoseRange {

  public function new(public final startIndex:Int, public final endIndex:Int, public final maximumSpeed:Float) {}
}
