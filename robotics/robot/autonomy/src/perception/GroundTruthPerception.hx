package materia.robot.perception;

import materia.robot.core.SensorFrame;

/** Supplies scene truth through the same API used by sensor-derived perception. */
class GroundTruthPerception implements Perception {

  /**
   * The provider should read the simulation or test scene at observation time.
   * Sensor frames are intentionally ignored; all returned values must already
   * carry the scene's reference frame and timestamp metadata.
   */
  public function new(final snapshotProvider:() -> PerceptionSnapshot) {
    if (snapshotProvider == null) throw "Ground-truth perception requires a scene snapshot provider";
  }

  public function observe(frames:Array<SensorFrame>):PerceptionSnapshot {
    if (frames == null) throw "Ground-truth perception requires a sensor frame batch";
    final value = snapshotProvider();
    if (value == null) throw "Ground-truth scene provider returned no snapshot";
    return PerceptionSnapshot(value.detections(), value.obstacles(), value.pallets(), value.dockingTargets());
  }
}
