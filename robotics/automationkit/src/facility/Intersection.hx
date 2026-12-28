package materia.automation.facility;

import std.collections.ReadonlyArray;

/** Shared conflict region whose configured lanes require exclusive passage. */
class Intersection {
  final laneValues:Array<String>;

  public function new(public final id:String, public final name:String, public final zoneId:String,
      public final frameId:String, laneIds:Array<String>) {
    if (id == null || id == "" || name == null || name == ""
      || zoneId == null || zoneId == "" || frameId == null || frameId == "" || laneIds == null
      || laneIds.length < 2) {
      throw "Intersection requires an ID, zone, frame, and at least two lanes";
    }
    laneValues = [];
    for (laneId in laneIds) {
      if (laneId == null || laneId == ""
        || laneValues.contains(laneId)) {
        throw "Intersection lane IDs must be non-empty and unique";
      }
      laneValues.push(laneId);
    }
  }

  public function lanes():ReadonlyArray<String> return laneValues;
}
