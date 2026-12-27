package materia.automation.fleet;

import std.collections.ReadonlyArray;

/** Temporary speed cap applied to the configured facility lanes. */
class TrafficSpeedZone {
  public final id:String;
  public final maximumSpeedMetersPerSecond:Float;
  final laneValues:Array<String>;

  public function new(id:String, laneIds:Array<String>, maximumSpeedMetersPerSecond:Float) {
    if (id == null || id == "" || laneIds == null
      || laneIds.length == 0 || !Math.isFinite(maximumSpeedMetersPerSecond) || maximumSpeedMetersPerSecond
      <= 0.0) {
      throw "Traffic speed zone requires an ID, lanes, and a positive finite speed";
    }
    laneValues = [];
    for (laneId in laneIds) {
      if (laneId == null || laneId == ""
        || laneValues.contains(laneId)) {
        throw "Traffic speed zone lane IDs must be non-empty and unique";
      }
      laneValues.push(laneId);
    }
    this.id = id;
    this.maximumSpeedMetersPerSecond = maximumSpeedMetersPerSecond;
  }

  public function lanes():ReadonlyArray<String> return laneValues;
}
