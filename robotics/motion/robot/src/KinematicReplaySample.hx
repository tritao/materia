package materia.motion.robot;

import materia.motion.event.TimedEvent;
import materia.motion.trajectory.TrajectoryState;
import nativekit.sim.SimulationFidelity;
import std.Int64;

/** Simulation and plan-local timestamps for a kinematic replay sample. */
typedef KinematicReplayTiming = {
  timeNs:Int64,
  elapsedNs:Int64,
  ?planId:Int64,
  localTimeNs:Int64
}

/** Owned polynomial sample, valid after its native window is retired. Events
 * belong exactly to this timestamp. elapsedNs excludes planning wall time. */
class KinematicReplaySample {
  public final timeNs:Int64;
  public final elapsedNs:Int64;
  public final planId:Null<Int64>;
  public final localTimeNs:Int64;
  /** A plan endpoint, event or process boundary; independent of caller sample cadence. */
  public final boundary:Bool;
  public final fidelity:SimulationFidelity = SimulationFidelity.Kinematic;

  public function new(timing:KinematicReplayTiming,
      public final opIndex:Int,
      public final distance:Float,
      public final state:TrajectoryState,
      public final events:Array<TimedEvent>,
      boundary:Bool = false) {
    this.timeNs = timing.timeNs;
    this.elapsedNs = timing.elapsedNs;
    this.planId = timing.planId;
    this.localTimeNs = timing.localTimeNs;
    this.boundary = boundary;
  }
}
