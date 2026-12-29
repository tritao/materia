package materia.motion.robot;

import materia.motion.event.EventValue;
import materia.motion.event.TimedEvent;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.TrajectoryState;
import nativekit.sim.KinematicSession;
import nativekit.sim.SimulationFidelity;
import nativekit.sim.SimulationModelLayers;
import std.Int64;
import std.collections.ReadonlyArray;

/** Replays the normal compiler's ordered, bounded window stream. Owns planner
 * and its plans. Sampling uses the plan's native polynomial, never step counts
 * or a second planner. Input barriers require an explicit external observation;
 * no heater, spindle or contact answers are fabricated. Not a physical preview. */
class KinematicProgramReplay implements std.Disposable {
  public final fidelity:SimulationFidelity;
  public final modelLayers:SimulationModelLayers;
  public private(set) var completed:Bool = false;
  public private(set) var barrier:Null<ProgramBarrier> = null;
  final clock:KinematicSession<TrajectoryState>;
  var active:Null<ExecutionPlan> = null;
  var startNs:Int64 = Int64.ofInt(0);
  var localNs:Int64 = Int64.ofInt(0);
  var startedPlans:Int = 0;
  var finishedPlan:Bool = false;
  var endedAtRest:Bool = true;
  var initialSample:Bool = false;
  var events:ReadonlyArray<TimedEvent> = [];
  var eventCursor:Int = 0;
  var opIndex:Int = -1;
  var distance:Float = 0.0;
  var last:TrajectoryState;
  var dwellEnd:Null<Int64> = null;
  var disposed = false;

  public function new(final planner:ProgramPlanner, initialPositions:Array<Float>) {
    if (planner == null || initialPositions == null
      || initialPositions.length == 0) {
      throw "Kinematic program replay needs a planner and initial joints";
    }
    for (value in initialPositions) {
      if (!Math.isFinite(value)) throw "Non-finite kinematic start";
    }
    last = TrajectoryState(initialPositions.copy(),
      zeros(initialPositions.length),
      zeros(initialPositions.length),
      zeros(initialPositions.length));
    clock = KinematicSession(time -> {
      final plan = active;
      return plan?.evaluateNanoseconds(Int64.sub(time, startNs)) ?? last;
    });
    fidelity = clock.fidelity;
    modelLayers = clock.modelLayers;
  }

  static function zeros(count:Int):Array<Float> return [for (_ in 0...count) 0.0];
  public function simulationTimeNs():Int64 return clock.simulationTimeNs();
  public function simulationTime():Float return clock.simulationTime();

  /** Null means planning has not delivered another window, an input is needed,
   * or replay completed. At most one sample is retained; all event times and
   * window endpoints are emitted even when the requested step crosses them. */
  public function next(stepNs:Int64):Null<KinematicReplaySample> {
    ensureLive();
    if (Int64.compare(stepNs, Int64.ofInt(0)) <= 0) throw "Replay sample step must be positive";
    if (completed) return null;
    planner.poll();
    if (planner.failure != null) throw 'Kinematic planning failed: ${planner.failure}';
    if (finishedPlan) {
      final finished = active;
      if (finished == null) throw "Replay lost its consumed window";
      endedAtRest = finished.endsAtRest;
      planner.blocks.blocks[0].retireFirstPlan();
      active = null;
      events = [];
      finishedPlan = false;
    }
    while (active == null) {
      final stop = dwellEnd;
      if (stop != null) {
        final next = Int64.add(simulationTimeNs(), minimum(stepNs, Int64.sub(stop, simulationTimeNs())));
        final result = sample(next, Int64.ofInt(0), null, [], Int64.compare(next, stop) == 0);
        if (Int64.compare(next, stop) == 0) {
          dwellEnd = null;
          barrier = null;
          planner.blocks.retireFirstBlock();
        }
        return result;
      }
      if (barrier != null) return null;
      final blocks = planner.blocks.blocks;
      if (blocks.length == 0) {
        completed = planner.blocks.done;
        return null;
      }
      final block = blocks[0];
      if (block.plans.length > 0) {
        final nextPlan = block.plans[0];
        admit(nextPlan);
        active = nextPlan;
        startNs = simulationTimeNs();
        localNs = Int64.ofInt(0);
        initialSample = true;
        events = nextPlan.events;
        eventCursor = 0;
        opIndex = block.opIndices[0];
        planner.started(++startedPlans);
        break;
      }
      if (!block.complete) return null;
      final nextBarrier = block.barrier;
      if (nextBarrier == null) {
        planner.blocks.retireFirstBlock();
        continue;
      }
      if (!endedAtRest) throw "Kinematic barrier requires a certified stopped endpoint";
      barrier = nextBarrier;
      switch nextBarrier {
        case Dwell(seconds):
          last = TrajectoryState(last.positions.copy(),
            zeros(last.positions.length),
            zeros(last.positions.length),
            zeros(last.positions.length));
          dwellEnd = Int64.add(simulationTimeNs(), Trajectory.nanoseconds(seconds));
        case WaitInput(_, _, _):
          return null;
        case _:
          throw "Invalid replay barrier";
      }
    }
    final plan = active;
    if (plan == null) throw "Replay has no sampled window";
    var next = initialSample ? Int64.ofInt(0) : Int64.add(localNs,
      minimum(stepNs, Int64.sub(plan.durationNs, localNs)));
    if (eventCursor < events.length) next = minimum(next, events[eventCursor].timeNs);
    final due:Array<TimedEvent> = [];
    while (eventCursor < events.length && Int64.compare(events[eventCursor].timeNs, next) <= 0)
      due.push(events[eventCursor++]);
    initialSample = false;
    localNs = next;
    final result = sample(Int64.add(startNs, next),
      next,
      plan.planId,
      due,
      Int64.compare(next, Int64.ofInt(0)) == 0 || Int64.compare(next, plan.durationNs) == 0 || due.length > 0);
    finishedPlan = Int64.compare(next, plan.durationNs) == 0;
    return result;
  }

  /** External observation plus its elapsed simulation time. A mismatch leaves
   * the input barrier pending; an expired timeout is an error. A successful
   * observation returns the held sample so process geometry sees its elapsed time. */
  public function provideInput(channel:String, value:EventValue, elapsedNs:Int64):Null<KinematicReplaySample> {
    ensureLive();
    if (Int64.compare(elapsedNs, Int64.ofInt(0)) < 0) throw "Negative input wait duration";
    final current = barrier;
    if (current == null) throw "Kinematic replay is not waiting for input";
    switch current {
      case WaitInput(expected, predicate, timeout):
        if (timeout != null && Int64.compare(elapsedNs, Trajectory.nanoseconds(timeout)) > 0)
          throw "Kinematic input wait timed out";
        if (channel != expected) return null;
        final matches = switch predicate {
          case Equals(wanted): sameValue(wanted, value);
        };
        if (!matches) return null;
        last = TrajectoryState(last.positions.copy(),
          zeros(last.positions.length),
          zeros(last.positions.length),
          zeros(last.positions.length));
        final held = sample(Int64.add(simulationTimeNs(), elapsedNs), Int64.ofInt(0), null, [], true);
        barrier = null;
        planner.blocks.retireFirstBlock();
        return held;
      case _:
        throw "Kinematic replay is not waiting for input";
    }
  }

  static function sameValue(left:EventValue, right:EventValue):Bool return switch [left, right] {
    case [Digital(a), Digital(b)]: a == b;
    case [Analog(a), Analog(b)]: a == b;
    case [Process(ca, va), Process(cb, vb)]: ca == cb && va == vb;
    case _: false;
  };

  function admit(plan:ExecutionPlan):Void {
    if (plan.jointCount != last.positions.length) throw "Kinematic plan joint count changed";
    final p = plan.startPositions();
    final v = plan.startVelocities();
    final a = plan.startAccelerations();
    final pt = plan.positionTolerances();
    final vt = plan.velocityTolerances();
    final at = plan.accelerationTolerances();
    for (joint in 0...plan.jointCount) {
      if (Math.abs(last.positions[joint] - p[joint]) > pt[joint]
        || Math.abs(last.velocities[joint] - v[joint]) > vt[joint]
        || Math.abs(last.accelerations[joint] - a[joint]) > at[joint]) {
        throw 'Kinematic start-state mismatch at joint $joint';
      }
    }
  }

  function sample(time:Int64,
      local:Int64, id:Null<Int64>, due:Array<TimedEvent>, boundary:Bool = false):KinematicReplaySample {
    final previous = simulationTimeNs();
    final at = active == null ? distance : planner.blocks.blocks[0].distanceAt(0, Int64.toFloat(local) * 1e-9);
    final evaluated = clock.seek(time);
    // The caller owns its sample arrays. Retain a separate cursor state for
    // admission and barriers, so rendering cannot change a later plan start.
    last = TrajectoryState(evaluated.positions.copy(),
      evaluated.velocities.copy(),
      evaluated.accelerations.copy(),
      evaluated.jerks.copy());
    distance = at;
    return KinematicReplaySample({
      timeNs: time,
      elapsedNs: Int64.sub(time, previous),
      planId: id,
      localTimeNs: local
    }, opIndex, distance, evaluated, due, boundary);
  }

  static function minimum(a:Int64, b:Int64):Int64 return Int64.compare(a, b) < 0 ? a : b;

  function ensureLive():Void {
    if (disposed) throw "Kinematic replay has been disposed";
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    active = null;
    events = [];
    planner.dispose();
    clock.dispose();
  }
}
