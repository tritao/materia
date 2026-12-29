package materia.process.session;

import materia.process.perception.LaserSeamTracker.LaserProfileCapture;
import materia.spatial.Transform3;

/** Active subscription to a simulated laser profiler source. */
interface MissionLaserSubscription {
  function dispose():Void;
}

/** Host for rendered laser profile observations consumed by tracked welding missions. */
interface MissionLaserHost {
  function acquire(id:String):MissionLaserSubscription;
  function latestObservation(id:String, workFrame:String, mapToWork:Transform3):Null<LaserProfileCapture>;
}
