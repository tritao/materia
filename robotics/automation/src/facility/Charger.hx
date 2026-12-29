package materia.automation.facility;

import materia.spatial.Pose2;

/** Station with a known charging interface and rated power. */
class Charger extends Station {

  public function new(id:String,
      name:String,
      zoneId:String,
      frameId:String,
      pose:Pose2,
      public final connector:String,
      public final maximumPowerKilowatts:Float) {
    super(id, name, zoneId, frameId, pose);
    if (connector == null || connector == "" || !Math.isFinite(maximumPowerKilowatts)
      || maximumPowerKilowatts <= 0.0) {
      throw "Charger requires a connector and positive rated power";
    }
  }
}
