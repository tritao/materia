package motionkit.robot;

import RobotKitRuntime;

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
  var stream:TrajectoryStream;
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
  var heldRestart:Null<{planId:Int64, timeNs:Int64}> = null;
  var pendingRestart:Null<PlanExecutor> = null;
  var pendingFeedOverride:Null<Float> = null;

  public function new(robot:Robot,
      ?jointIndices:Array<Int>,
      ?session:MotionSession,
      ?completionPositionTolerance:Array<Float>,
      ?springFrequencies:Array<Float>,
      ?pathClock:PublishedPathClockSettings) {
    if (robot == null || !robot.capabilities().execution.plans)
      throw "PlanExecutor requires execution plan and trajectory queue support";
    this.robot = robot;
    ownsSession = session == null;
    this.session = session == null ? new MotionSession() : session;
    stream = new TrajectoryStream(robot, true, pathClock);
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
    preparePlan(plan, endsAtRest);
    if ((switch (session.state) {
      case Idle: true;
      default: false;
    })) session.begin();
    fill();
  }

  function preparePlan(plan:ExecutionPlan, endsAtRest:Bool):Void {
    if (plan == null || this.plan != null) throw "PlanExecutor needs one inactive validated plan";
    if (plan.evaluate(0.0).positions.length
      != jointIndices.length) throw "PlanExecutor plan and robot joint map disagree";
    var sourceUnchecked = plan.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
      == TrajectoryCoreConstants.MK_CHECK_UNCHECKED;
    if (stream.pathClock != null
      && sourceUnchecked) throw "Published path clock requires a continuously jerk-certified source plan";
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
    jerkUnchecked = sourceUnchecked;
    completed = false;
    settlingSinceNs = null;
    stream.beginSegments(new TrajectoryStream.NativeStreamSegments(arrays), plan.durationSeconds);
    deferredRefill = false;
  }

  /** Publish a separately certified normal-planner rest start against the
   * observed Held token. False means the device ACK is pending: retain the
   * same candidate and poll again. A later HOLD cancels this publication.
   * No old moving source is resumed or differentiated.
   */
  public function restartHeld(candidate:ExecutionPlan, endsAtRest:Bool = true):Bool {
    session.requireReady();
    var clock = stream.pathClock;
    var observation = robot.snapshot();
    var isHeld = switch (session.state) {
      case Held: true;
      default: false;
    };
    if (clock == null || !isHeld || observation.sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD
      || !observation.trajectoryActive || Int64.compare(observation.activePlanId,
      Int64.ofInt(0)) <= 0) throw "Published path restart needs the current native Held revision";
    var work = pendingRestart;
    if (work == null) {
      work = new PlanExecutor(robot, jointIndices, session, completionPositionTolerance, springFrequencies, clock);
      work.preparePlan(candidate, endsAtRest);
      work.heldRestart = {planId: observation.activePlanId, timeNs: observation.trajectoryTimeNs};
      pendingRestart = work;
    } else if (work.plan != candidate || work.endsAtRest != endsAtRest
      || work.heldRestart == null || work.heldRestart.planId != observation.activePlanId || work.heldRestart.timeNs
      != observation.trajectoryTimeNs) throw "Pending Held restart must retain its candidate and observed revision";
    work.fill();
    if (!work.stream.submitted) return false;
    var feed = pendingFeedOverride;
    pendingRestart = null;
    clear();
    plan = work.plan;
    planArrays = work.planArrays;
    planEvents = work.planEvents;
    fixedPositions = work.fixedPositions;
    stream = work.stream;
    this.endsAtRest = work.endsAtRest;
    jerkUnchecked = work.jerkUnchecked;
    heldRestart = null;
    deferredRefill = true;
    if (!session.resume()) throw "Admitted Held restart lost its session";
    pendingFeedOverride = feed;
    publishFeedOverride();
    return true;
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
    // A host may poll more often than the owner or transport publishes.
    // Keep waiting for native activation instead of counting host updates.
    var isRunning = switch (session.state) {
      case Running: true;
      default: false;
    };
    if (awaitingResume
      && isRunning && observation.sessionState == RobotKitRuntimeConstants.RK_SESSION_HELD) return false;
    if (!awaitingResume && stream.pathClock != null && plan != null
      && isRunning && observation.sessionState == RobotKitRuntimeConstants.RK_SESSION_HELD
      && stream.observedSourceTimeNs(observation) != null) {
      // The ready stop also handles missing future publications. Adopt the
      // observed physical rest; a queued future source must not claim it.
      session.hold();
      session.rest();
    }
    if (stream.pathClock != null && plan != null && !endsAtRest && session.isHolding()
      && stream.finishedProgram(observation,
      false)) {
      // Braking can cross a continuous publication boundary. Retire the
      // consumed predecessor while the actual successor remains Held.
      stream.markCompleted();
      completed = true;
      plan = null;
      planArrays = null;
      deferredRefill = false;
    }
    if ((switch (session.state) {
      case Holding: true;
      default: false;
    })) {
      if (TrajectoryStream.atRest(observation)) {
        session.rest();
        if (session.resumePending && (stream.pathClock == null || stream.finishedProgram(observation))) {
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
    var pending = pendingRestart;
    if (pending != null) {
      pendingRestart = null;
      pending.clear();
      // A later HOLD invalidates the device's staged restart as well.
      stream.submit(session, RobotCommand.Hold);
    }
    if (!session.hold() || plan == null) return;
    // Feedback may still be settling after the owner has emptied this plan.
    // Keep the program held locally: an empty runtime has no path to hold.
    if (!stream.finishedProgram(sync())) stream.submit(session, RobotCommand.Hold);
  }
  /** The owner finished this rest-ended plan, but feedback may still be settling.
   * A local hold then has no native held-source token to restart.
   */
  public function ownerFinishedAtRest():Bool {
    if (plan == null || !endsAtRest) return false;
    var observation = robot.snapshot();
    return observation.sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE && stream.finishedProgram(observation);
  }

  public function resume():Void {
    if (session.state == Held && ownerFinishedAtRest()) {
      // Retire through update(), including its normal feedback-settling check.
      // The idle owner has no executable motion or process hold to resume.
      session.resume();
      return;
    }
    if (stream.pathClock != null && plan != null && session.state == Held) {
      var source = heldSource();
      if (source == null || !endsAtRest || Int64.compare(source.timeNs,
        motionkit.trajectory.Trajectory.nanoseconds(source.plan.durationSeconds)) != 0)
        throw "Moving published paths resume through a certified rest-start publication";
      // The certified source is fully consumed at physical rest. Resume its
      // process latches through the owner; there is no geometry to regenerate.
      if (session.resume()) {
        stream.submit(session, RobotCommand.Resume);
        deferredRefill = true;
      }
      return;
    }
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
  /** Feed changes go directly to the published executor clock. The native
   * owner caps above 100%, filters the rate and keeps HOLD latched.
   */
  public function setFeedOverride(scale:Float):Void {
    session.requireReady();
    if (stream.pathClock == null) throw "Feed override needs a published path clock";
    if (!Math.isFinite(scale) || scale <= 0) throw "Feed override must be finite and positive";
    pendingFeedOverride = Math.min(1.0, scale);
    publishFeedOverride();
  }

  function publishFeedOverride():Void {
    var scale = pendingFeedOverride;
    // A pending restart owns an immutable Held revision. Publish operator
    // intent against the admitted replacement, never its retiring source.
    if (scale == null || pendingRestart != null || plan == null || !stream.submitted) return;
    stream.submit(session, RobotCommand.FeedOverride(scale));
    pendingFeedOverride = null;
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
    var pending = pendingRestart;
    pendingRestart = null;
    if (pending != null) pending.clear();
    plan = null;
    planArrays = null;
    stream.clear();
    completed = false;
    deferredRefill = false;
    heldRestart = null;
    pendingFeedOverride = null;
  }

  /** Borrow the materialized source actually observed at physical Held.
   * Retain the plan before handing it to a planner worker. Ownership of a
   * queued successor is proved by its tag, never inferred from queue order.
   */
  public function heldSource():Null<{plan:ExecutionPlan, timeNs:Int64}> {
    var active = plan;
    if (stream.pathClock == null || active == null || session.state != Held) return null;
    var observation = robot.snapshot();
    if (observation.sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD) return null;
    var source = stream.observedSourceTimeNs(observation);
    return source == null ? null : {plan: active, timeNs: source};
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
    }, heldRestart != null);
    publishFeedOverride();
  }

  var lastChunkEvents:Int = 0;

  function buildChunk(first:Int, last:Int, tag:Int64, startNs:Int64, endNs:Int64):ExecutionPlanSubmission {
    var active = plan, arrays = planArrays;
    if (active == null || arrays == null) throw "PlanExecutor needs an active plan";
    var restart = heldRestart;
    return stream.programSubmission(active,
      arrays,
      first,
      last,
      tag,
      startNs,
      endNs,
      chunkEvents,
      endsAtRest,
      jerkUnchecked,
      restart == null ? null : restart.planId,
      restart == null ? null : restart.timeNs,
      restart != null);
  }

  function chunkEvents(startNs:Int64, endNs:Int64,
      finalChunk:Bool):Array<ProcessTimedEvent> return eventsFor(planEvents,
    startNs,
    endNs,
    finalChunk);

  function eventsFor(source:Array<TimedEvent>, startNs:Int64, endNs:Int64, finalChunk:Bool):Array<ProcessTimedEvent> {
    var events:Array<ProcessTimedEvent> = [];
    for (event in source) if (Int64.compare(event.timeNs,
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
