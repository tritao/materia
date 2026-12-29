package materia.automation.facility;

import materia.robot.navigation.Path;
import materia.robot.navigation.PathSpeedLimit;
import std.collections.ReadonlyArray;

/** Shortest-time lane sequence and composed path through one facility frame. */
class FacilityRoute {
  public final path:Path;
  final legValues:Array<FacilityRouteLeg>;
  final speedLimitValues:Array<PathSpeedLimit>;

  public function new(public final facilityId:String,
      public final fromStationId:String,
      public final toStationId:String,
      legs:Array<FacilityRouteLeg>,
      path:Path,
      speedLimits:Array<PathSpeedLimit>,
      public final maximumSpeedMetersPerSecond:Float) {
    if (facilityId == null
      || facilityId == "" || fromStationId == null || fromStationId == "" || toStationId == null
      || toStationId == "" || fromStationId == toStationId || legs == null || legs.length == 0 || path == null
      || speedLimits == null || !Math.isFinite(maximumSpeedMetersPerSecond) || maximumSpeedMetersPerSecond
      <= 0.0) {
      throw "Facility route requires distinct stations, lane legs, a path, and speed limits";
    }
    legValues = legs.copy();
    for (leg in legValues) {
      if (leg == null) throw "Facility route legs cannot be null";
    }
    var previousStation = fromStationId;
    for (leg in legValues) {
      if (leg.fromStationId != previousStation) throw "Facility route legs must form a connected station sequence";
      previousStation = leg.toStationId;
    }
    if (previousStation != toStationId || legValues[0].lane.centerline.frameId
      != path.frameId) {
      throw "Facility route path frame and lane sequence must match its endpoints";
    }
    this.path = Path(path.poses(), path.frameId);
    speedLimitValues = speedLimits.copy();
    if (speedLimitValues.length != legValues.length) throw "Facility route requires one speed limit interval per lane";
    var previousEnd = 0.0;
    for (zone in speedLimitValues) {
      if (zone == null || Math.abs(zone.startDistanceMeters - previousEnd) > 1e-6 || zone.endDistanceMeters
        > this.path.length + 1e-6) {
        throw "Facility route speed limit intervals must cover its path in lane order";
      }
      previousEnd = zone.endDistanceMeters;
    }
    if (Math.abs(previousEnd - this.path.length)
      > 1e-6) {
      throw "Facility route speed limits must cover its complete path";
    }
  }

  public function legs():ReadonlyArray<FacilityRouteLeg> return legValues;
  public function speedLimits():ReadonlyArray<PathSpeedLimit> return speedLimitValues;
}
