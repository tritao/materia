package robotkit.simulation;

import std.Int64;

/** Runs controller logic once per simulation tick, after physics, with the tick's source time. */
class ControllerTickObserver implements SimulationStepObserver {
  final tick:(Int64) -> Void;

  public function new(tick:(Int64) -> Void) {
    if (tick == null) throw "A controller tick needs its logic";
    this.tick = tick;
  }

  public function afterSimulationStep(sourceTimestampNs:Int64):Void tick(sourceTimestampNs);
}
