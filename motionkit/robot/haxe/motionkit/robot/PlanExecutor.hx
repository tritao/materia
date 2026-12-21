package motionkit.robot;

import std.Int64;
import motionkit.event.TimedEvent;
import motionkit.trajectory.ExecutionPlan;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.ProcessHoldPolicy;
import robotkit.execution.ProcessTimedEvent;
import robotkit.core.Robot;
import robotkit.core.RobotCommand;
import robotkit.core.RobotSnapshot;
import robotkit.execution.SegmentArrays;
import TrajectoryCore;

/** Submits a validated plan in bounded chunks and tracks its owner-clock progress. */
class PlanExecutor {
  public final robot:Robot;
  public final jointIndices:Array<Int>;
  public var elapsedSeconds(get, never):Float;
  public var completed(default, null):Bool = false;
  public final session:MotionSession;
  final ownsSession:Bool;
  /** Optional measured endpoint allowance before advancing an exact-stop program. */
  final completionPositionTolerance:Null<Array<Float>>;
  /** Each plan joint's spring frequency (rad/s) when it hangs on one, else 0; null for none: see `outsideBand`. */
  final springFrequencies:Null<Array<Float>>;
  var plan:Null<ExecutionPlan>;
  /** The active plan's segments, read in place over the robot's joints. */
  var planArrays:Null<SegmentArrays> = null;
  var planEvents:Array<TimedEvent> = [];
  var fixedPositions:Array<Float> = [];
  final stream:TrajectoryStream;
  var endsAtRest:Bool = true;
  var jerkUnchecked:Bool = false;
  var deferredRefill:Bool = false;
  /** Robot clock when the active plan's last segment ran out with a joint still outside its band; null while none has. */
  var settlingSinceNs:Null<Int64> = null;
  /**
   * How long a plan that ends at rest may wait for its joints to come inside their completion bands after its
   * trajectory has run out, s: a controller's in-position check timeout. A joint that cannot reach its end (a drive
   * too soft for its load, an unmodelled force, a band finer than the drive holds) faults instead of waiting forever.
   */
  public static inline final SETTLE_TIMEOUT_SECONDS = 5.0;

  public function new(robot:Robot,
      ?jointIndices:Array<Int>,
      ?session:MotionSession,
      ?completionPositionTolerance:Array<Float>,
      ?springFrequencies:Array<Float>) {
    if (robot == null || !robot.capabilities().execution.plans)
      throw "PlanExecutor requires execution plan and trajectory queue support";
    this.robot = robot;
    ownsSession = session == null;
    this.session = session == null ? new MotionSession() : session;
    stream = new TrajectoryStream(robot, true);
    this.jointIndices = jointIndices
      == null ? [for (i in 0...robot.description().joints.length) i] : jointIndices.copy();
    var frequencies = springFrequencies;
    if (frequencies != null && frequencies.length
      != this.jointIndices.length) throw "PlanExecutor needs a spring frequency for each plan joint";
    this.springFrequencies = frequencies == null ? null : frequencies.copy();
    if (completionPositionTolerance != null) {
      if (completionPositionTolerance.length
        != this.jointIndices.length) throw "Plan completion tolerances must match the planned joints";
      for (value in completionPositionTolerance) if (!Math.isFinite(value)
        || value <= 0.0) throw "Plan completion tolerances must be finite and positive";
    }
    this.completionPositionTolerance = completionPositionTolerance == null ? null : completionPositionTolerance.copy();
  }

  public function start(plan:ExecutionPlan, ?endsAtRest:Bool = true):Void {
    session.requireReady();
    if (session.isStopping()
      || session.isHolding()) throw "PlanExecutor must reach rest and resume before starting a plan";
    if (plan == null || this.plan != null) throw "PlanExecutor needs one inactive validated plan";
    if (plan.evaluate(0.0).positions.length
      != jointIndices.length) throw "PlanExecutor plan and robot joint map disagree";
    planEvents = plan.events;
    fixedPositions = robot.snapshot().setpointPositions.toArray();
    if (ExecutionPlan.COEFFICIENT_STRIDE
      != SegmentArrays.STRIDE) throw "MotionKit and RobotKit disagree on the segment coefficient layout";
    var arrays = new SegmentArrays(plan.segmentStarts(),
      plan.segmentDurations(),
      plan.segmentDegrees(),
      plan.segmentCoefficients(),
      jointIndices,
      fixedPositions,
      robot.description().couplings);
    planArrays = arrays;
    this.plan = plan;
    this.endsAtRest = endsAtRest;
    jerkUnchecked = plan.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
      == TrajectoryCoreConstants.MK_CHECK_UNCHECKED;
    completed = false;
    settlingSinceNs = null;
    stream.beginSegments(new TrajectoryStream.NativeStreamSegments(arrays), plan.durationSeconds);
    deferredRefill = false;
    if ((switch (session.state) {
      case Idle: true;
      default: false;
    })) session.begin();
    fill();
  }

  /** False while a hold or resume command still needs an owner tick before another plan can start. */
  public function update():Bool {
    var awaitingResume = deferredRefill;
    var observation = sync();
    stream.observe(session, observation);
    if (session.isStopping()) {
      if (TrajectoryStream.atRest(observation)) {
        session.rest();
        clear();
        // The caller must observe Idle in this update to launch a replacement
        // program; there will be no later update while the session is idle.
        return true;
      }
      return false;
    }
    if ((switch (session.state) {
      case Holding: true;
      default: false;
    })) {
      if (TrajectoryStream.atRest(observation)) {
        session.rest();
        if (session.resumePending) {
          resume();
          // The owner tick after this update applies Resume before the next
          // update can refill, so no second defer is needed.
          deferredRefill = false;
        }
      }
      return false;
    }
    if ((switch (session.state) {
      case Held: true;
      default: false;
    })) return false;
    var active = plan;
    if (active == null) return !awaitingResume;
    var finished = stream.finishedProgram(observation, endsAtRest);
    var outside = finished ? outsideBand(active, observation) : -1;
    if (finished && outside >= 0) {
      var since = settlingSinceNs;
      if (since == null) settlingSinceNs = observation.sourceTimestampNs;
      else if (Int64.toFloat(Int64.sub(observation.sourceTimestampNs, since)) * 1e-9 > SETTLE_TIMEOUT_SECONDS) {
        var index = jointIndices[outside], tolerance = completionPositionTolerance;
        var error = observation.positions.get(index) - active.evaluate(active.durationSeconds).positions[outside];
        throw 'Joint "${robot.description().joints[index]}" stayed $error from the end of its plan, outside its '
          + '${tolerance == null ? 0.0 : tolerance[outside]} in-position band, $SETTLE_TIMEOUT_SECONDS s after the plan ran out';
      }
    }
    if (finished && outside < 0) {
      stream.markCompleted();
      completed = true;
      plan = null;
      planArrays = null;
      deferredRefill = false;
      if (ownsSession) session.completed();
      return !awaitingResume;
    }
    if (deferredRefill) {
      deferredRefill = false;
      return false;
    }
    fill();
    return true;
  }

  /** The first plan joint outside its completion band at rest, or -1 when all are inside (or the plan does not end at rest). */
  function outsideBand(active:ExecutionPlan, observation:RobotSnapshot):Int {
    var tolerance = completionPositionTolerance;
    if (!endsAtRest || tolerance == null) return -1;
    var target = active.evaluate(active.durationSeconds).positions;
    for (joint in 0...jointIndices.length) {
      var index = jointIndices[joint];
      var error = observation.positions.get(index) - target[joint];
      // A joint on a spring (a belt carriage) swings through its band, so it is settled when the amplitude its energy allows,
      // sqrt(x^2 + (v / w)^2) with w the spring's frequency, is inside the band; one with no spring is where it is.
      var frequency = springFrequencies == null ? 0.0 : springFrequencies[joint];
      var amplitude = frequency > 0.0
        ? Math.sqrt(error * error + Math.pow(observation.velocities.get(index) / frequency,
        2)) : Math.abs(error);
      if (amplitude > tolerance[joint]) return joint;
    }
    return -1;
  }

  public function hold():Void {
    if (!session.hold() || plan == null) return;
    // Feedback may still be settling after the owner has emptied this plan.
    // Keep the program held locally: an empty runtime has no path to hold.
    if (!stream.finishedProgram(sync())) stream.submit(session, RobotCommand.Hold);
  }
  public function resume():Void {
    if (session.resume() && plan != null) {
      var observation = robot.snapshot();
      if (stream.finishedProgram(observation)) {
        // A hold can settle exactly at the plan's end. There is no path left for
        // the runtime to resume; retire it so the next program block can start.
        stream.markCompleted();
        completed = true;
        plan = null;
        planArrays = null;
        if (ownsSession) session.completed();
      } else {
        stream.submit(session, RobotCommand.Resume);
        deferredRefill = true;
      }
    }
  }
  public function abort():Void {
    session.requireReady();
    if (session.isStopping()) return;
    if ((switch (session.state) {
      case Idle: true;
      default: false;
    })) {
      clear();
      return;
    }
    stream.submit(session, RobotCommand.Abort);
    session.stop(Discard, []);
  }

  public function reset():Void {
    if (!session.isFaulted()) return;
    robot.resetSafety();
    var snapshot = robot.snapshot();
    if (snapshot.faultCode != 0) {
      session.observe(snapshot);
      throw 'Motion runtime fault ${snapshot.faultCode} remains after reset';
    }
    clear();
    session.reset();
  }

  public function clear():Void {
    plan = null;
    planArrays = null;
    stream.clear();
    completed = false;
    deferredRefill = false;
  }

  /** All current coefficients are queued, so a certified successor may be queued. */
  public function allSubmitted():Bool return plan != null && stream.allSubmitted();

  function get_elapsedSeconds():Float return stream.elapsedSeconds;

  public function sync():RobotSnapshot return plan == null ? robot.snapshot() : stream.sync();

  function fill():Void {
    if (plan == null) return;
    stream.fill(session, buildChunk, (first, last, error) -> {
      var snapshot = robot.snapshot();
      return 'plan chunk [$first,$last] of ${planArrays == null ? 0 : planArrays.count()}, '
        + 'events=$lastChunkEvents, jerkUnchecked=$jerkUnchecked, safety=${snapshot.safety}, '
        + 'active=${snapshot.trajectoryActive}, queue=${snapshot.trajectoryQueueDepth}: $error';
    });
  }

  var lastChunkEvents:Int = 0;

  function buildChunk(first:Int, last:Int, tag:Int64, startNs:Int64, endNs:Int64):ExecutionPlanSubmission {
    var active = plan, arrays = planArrays;
    if (active == null || arrays == null) throw "PlanExecutor needs an active plan";
    return stream.programSubmission(active,
      arrays,
      first,
      last,
      tag,
      startNs,
      endNs,
      chunkEvents,
      endsAtRest,
      jerkUnchecked);
  }

  function chunkEvents(startNs:Int64, endNs:Int64, finalChunk:Bool):Array<ProcessTimedEvent> {
    var events:Array<ProcessTimedEvent> = [];
    for (event in planEvents) if (Int64.compare(event.timeNs,
      startNs) >= 0 && (Int64.compare(event.timeNs, endNs) < 0 || (finalChunk && Int64.compare(event.timeNs,
      endNs) <= 0))) {
      var value = switch event.value {
        case Digital(enabled):
          ProcessEventValue.Digital(enabled);
        case Analog(number):
          ProcessEventValue.Analog(number);
        case Process(command, argument):
          ProcessEventValue.Process(command, argument);
      };
      var hold = switch event.holdPolicy {
        case Keep:
          ProcessHoldPolicy.Keep;
        case SafeWhileHeld:
          ProcessHoldPolicy.SafeWhileHeld;
        case RestoreOnResume:
          ProcessHoldPolicy.RestoreOnResume;
      };
      events.push(new ProcessTimedEvent(Int64.sub(event.timeNs, startNs), event.channel, value, hold));
    }
    lastChunkEvents = events.length;
    return events;
  }

}
