package motionkit.robot;

import motionkit.event.TimedEvent;
import motionkit.trajectory.TrajectoryState;
import nativekit.sim.SimulationFidelity;
import std.Int64;

/** Owned polynomial sample, valid after its native window is retired. Events
 * belong exactly to this timestamp. elapsedNs excludes planning wall time. */
class KinematicReplaySample {
  /** A plan endpoint, event or process boundary; independent of caller sample cadence. */
  public final boundary:Bool;
  public final fidelity:SimulationFidelity = SimulationFidelity.Kinematic;
  public final timeNs:Int64;
  public final elapsedNs:Int64;
  public final planId:Null<Int64>;
  public final localTimeNs:Int64;
  public final opIndex:Int;
  public final distance:Float;
  public final state:TrajectoryState;
  public final events:Array<TimedEvent>;

  public function new(timeNs:Int64,
      elapsedNs:Int64,
      planId:Null<Int64>,
      localTimeNs:Int64,
      opIndex:Int,
      distance:Float,
      state:TrajectoryState,
      events:Array<TimedEvent>,
      boundary:Bool = false) {
    this.boundary = boundary;
    this.timeNs = timeNs;
    this.elapsedNs = elapsedNs;
    this.planId = planId;
    this.localTimeNs = localTimeNs;
    this.opIndex = opIndex;
    this.distance = distance;
    this.state = state;
    this.events = events;
  }
}
