package materia.motion.robot;

import RobotKitRuntime;
import TrajectoryCore;
import materia.motion.event.TimedEvent;
import materia.motion.trajectory.ExecutionPlan;
import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotSnapshot;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessHoldPolicy;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.SegmentArrays;
import std.Int64;
import std.collections.ReadonlyArray;

/**
 * Native segment views over one growing program block. Chunk boundaries never
 * cross plans, so each chunk retains its own validation, anchors and events.
 */
private class BlockPlanSegments implements TrajectoryStream.StreamSegments {
  public final plans:Array<ExecutionPlan> = [];
  public final arrays:Array<SegmentArrays> = [];
  public final starts:Array<Int64> = [];
  final firstSegments:Array<Int> = [];
  var total:Int = 0;
  public private(set) var totalDurationNs:Int64 = Int64.ofInt(0);

  public function new() {}

  public function add(plan:ExecutionPlan, view:SegmentArrays):Void {
    if (view.count() < 1) throw "A queued plan needs native segments";
    plans.push(plan);
    arrays.push(view);
    starts.push(totalDurationNs);
    firstSegments.push(total);
    total += view.count();
    final last = view.count() - 1;
    totalDurationNs = Int64.add(totalDurationNs, Int64.add(view.starts.get(last), view.durations.get(last)));
  }

  public function owner(index:Int):Int {
    var lo = 0;
    var hi = firstSegments.length;
    while (lo + 1 < hi) {
      final mid = (lo + hi) >> 1;
      if (firstSegments[mid] <= index) lo = mid;
      else hi = mid;
    }
    return lo;
  }

  public function local(index:Int):Int return index - firstSegments[owner(index)];

  public function limit(index:Int):Int {
    final at = owner(index);
    return firstSegments[at] + arrays[at].count();
  }

  public function count():Int return total;
  public function jointCount():Int return arrays.length == 0 ? 0 : arrays[0].robotJointCount();

  public function startNs(index:Int):Int64 {
    final at = owner(index);
    return Int64.add(starts[at], arrays[at].starts.get(index - firstSegments[at]));
  }

  public function durationNsAt(index:Int):Int64 {
    final at = owner(index);
    return arrays[at].durations.get(index - firstSegments[at]);
  }

  public function durationNs(index:Int):Int64 return durationNsAt(index);

  public function degree(index:Int):Int {
    final at = owner(index);
    return arrays[at].degrees.get(index - firstSegments[at]);
  }

  public function coefficient(index:Int, joint:Int, power:Int):Float {
    final at = owner(index);
    return arrays[at].coefficient(index - firstSegments[at], joint, power);
  }
}

/** Submits a validated plan (or exact-stop block) in bounded chunks and tracks its owner-clock progress. */
class PlanExecutor {
  public final jointIndices:Array<Int>;
  public var elapsedSeconds:Float {
    get return if (block == null) stream.elapsedSeconds else stream.elapsedSeconds
      - (if (sequence.starts.length == 0) 0.0 else Int64.toFloat(sequence.starts[planIndex]) * 1e-9);
  }
  public private(set) var completed:Bool = false;
  public final session:MotionSession;
  final ownsSession:Bool;
  /** Optional measured endpoint allowance before advancing an exact-stop program. */
  final completionPositionTolerance:Null<Array<Float>>;
  /** Each plan joint's spring frequency (rad/s) when it hangs on one, else 0; null for none: see `outsideBand`. */
  final springFrequencies:Null<Array<Float>>;
  var plan:Null<ExecutionPlan>;
  var block:Null<ProgramBlock> = null;
  var sequence = BlockPlanSegments();
  /** Current authored plan in block streaming mode, derived from the scheduled owner clock. */
  public private(set) var planIndex:Int = 0;
  /** The active plan's segments, read in place over the robot's joints. */
  var planArrays:Null<SegmentArrays> = null;
  var planEvents:ReadonlyArray<TimedEvent> = [];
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

  public function new(public final robot:Robot,
      ?jointIndices:Array<Int>,
      ?session:MotionSession,
      ?completionPositionTolerance:Array<Float>,
      ?springFrequencies:Array<Float>,
      ?pathClock:PublishedPathClockSettings) {
    if (robot == null || !robot.capabilities().execution.plans)
      throw "PlanExecutor requires execution plan and trajectory queue support";
    ownsSession = session == null;
    this.session = session ?? MotionSession();
    stream = TrajectoryStream(robot, true, pathClock);
    this.jointIndices = jointIndices?.copy() ?? [for (i in 0...robot.description().joints.length) i];
    final frequencies = springFrequencies;
    if (frequencies != null && frequencies.length
      != this.jointIndices.length) {
      throw "PlanExecutor needs a spring frequency for each plan joint";
    }
    this.springFrequencies = frequencies?.copy();
    if (completionPositionTolerance != null) {
      if (completionPositionTolerance.length
        != this.jointIndices.length) {
        throw "Plan completion tolerances must match the planned joints";
      }
      for (value in completionPositionTolerance) {
        if (!Math.isFinite(value)
          || value <= 0.0) {
          throw "Plan completion tolerances must be finite and positive";
        }
      }
    }
    this.completionPositionTolerance = completionPositionTolerance?.copy();
  }

  public function start(plan:ExecutionPlan, endsAtRest:Bool = true):Void {
    session.requireReady();
    if (session.isStopping()
      || session.isHolding()) {
      throw "PlanExecutor must reach rest and resume before starting a plan";
    }
    preparePlan(plan, endsAtRest);
    if ((switch (session.state) {
      case Idle: true;
      default: false;
    })) {
      session.begin();
    }
    fill();
  }

  /** Retains an exact-stop block's immutable native plans on one owner clock; an open block may grow. */
  public function startBlock(block:ProgramBlock, endsAtRest:Bool = true):Void {
    session.requireReady();
    if (stream.pathClock != null)
      throw "Single-clock block streaming is for exact-stop execution without a published path clock";
    if (session.isStopping()
      || session.isHolding()) {
      throw "PlanExecutor must reach rest and resume before starting a block";
    }
    if (block == null || block.plans.length == 0 || this.plan != null)
      throw "PlanExecutor needs one inactive nonempty program block";
    fixedPositions = robot.snapshot().setpointPositions.toArray();
    this.block = block;
    sequence = BlockPlanSegments();
    planIndex = 0;
    plan = block.plans[0];
    this.endsAtRest = endsAtRest;
    completed = false;
    settlingSinceNs = null;
    stream.beginSegments(sequence, 0.0);
    refresh();
    deferredRefill = false;
    if ((switch (session.state) {
      case Idle: true;
      default: false;
    })) {
      session.begin();
    }
    fill();
  }

  public function refresh():Void {
    final source = block;
    if (source == null) return;
    for (index in sequence.plans.length...source.plans.length) {
      final next = source.plans[index];
      if (next.jointCount != jointIndices.length) throw "PlanExecutor plan and robot joint map disagree";
      if (ExecutionPlan.COEFFICIENT_STRIDE != SegmentArrays.STRIDE)
        throw "MotionKit and RobotKit disagree on the segment coefficient layout";
      sequence.add(next, SegmentArrays(next.segmentStarts(), next.segmentDurations(),
        next.segmentDegrees(), next.segmentCoefficients(), jointIndices, fixedPositions,
        robot.description().couplings));
    }
    stream.extendDuration(Int64.toFloat(sequence.totalDurationNs) * 1e-9);
  }

  /** Wait for the planning worker before advancing simulation into an empty tail. */
  public function needsPlans(dt:Float):Bool {
    final source = block;
    return source != null && !source.complete
      && Int64.toFloat(sequence.totalDurationNs) * 1e-9 - stream.elapsedSeconds
      <= TrajectoryStream.MIN_LEAD_SECONDS + 2 * dt;
  }

  function preparePlan(plan:ExecutionPlan, endsAtRest:Bool):Void {
    if (plan == null || this.plan != null) throw "PlanExecutor needs one inactive validated plan";
    if (plan.evaluate(0.0).positions.length
      != jointIndices.length) {
      throw "PlanExecutor plan and robot joint map disagree";
    }
    final sourceUnchecked = plan.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
      == TrajectoryCoreConstants.MK_CHECK_UNCHECKED;
    if (stream.pathClock != null
      && sourceUnchecked) {
      throw "Published path clock requires a continuously jerk-certified source plan";
    }
    planEvents = plan.events;
    fixedPositions = robot.snapshot().setpointPositions.toArray();
    if (ExecutionPlan.COEFFICIENT_STRIDE
      != SegmentArrays.STRIDE) {
      throw "MotionKit and RobotKit disagree on the segment coefficient layout";
    }
    final arrays = SegmentArrays(plan.segmentStarts(),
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
    stream.beginSegments(TrajectoryStream.NativeStreamSegments(arrays), plan.durationSeconds);
    deferredRefill = false;
  }

  /** Publish a separately certified normal-planner rest start against the
   * observed Held token. False means the device ACK is pending: retain the
   * same candidate and poll again. A later HOLD cancels this publication.
   * No old moving source is resumed or differentiated.
   */
  public function restartHeld(candidate:ExecutionPlan, endsAtRest:Bool = true):Bool {
    session.requireReady();
    final clock = stream.pathClock;
    final observation = robot.snapshot();
    final isHeld = switch (session.state) {
      case Held: true;
      default: false;
    };
    if (clock == null || !isHeld || observation.sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD
      || !observation.trajectoryActive || Int64.compare(observation.activePlanId,
      Int64.ofInt(0)) <= 0) {
      throw "Published path restart needs the current native Held revision";
    }
    var work = pendingRestart;
    if (work == null) {
      work = PlanExecutor(robot, jointIndices, session, completionPositionTolerance, springFrequencies, clock);
      work.preparePlan(candidate, endsAtRest);
      work.heldRestart = {planId: observation.activePlanId, timeNs: observation.trajectoryTimeNs};
      pendingRestart = work;
    } else if (work.plan != candidate || work.endsAtRest != endsAtRest
      || work.heldRestart == null || work.heldRestart.planId != observation.activePlanId || work.heldRestart.timeNs
      != observation.trajectoryTimeNs) {
      throw "Pending Held restart must retain its candidate and observed revision";
    }
    work.fill();
    if (!work.stream.submitted) return false;
    final feed = pendingFeedOverride;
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
    refresh();
    final awaitingResume = deferredRefill;
    final observation = sync();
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
    final isRunning = switch (session.state) {
      case Running: true;
      default: false;
    };
    if (awaitingResume
      && isRunning && observation.sessionState == RobotKitRuntimeConstants.RK_SESSION_HELD) {
      return false;
    }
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
    })) {
      return false;
    }
    final activeBlock = block;
    if (activeBlock != null && plan != null) {
      while (planIndex + 1 < sequence.plans.length
        && stream.elapsedSeconds >= Int64.toFloat(sequence.starts[planIndex + 1]) * 1e-9) {
        planIndex++;
      }
      plan = sequence.plans[planIndex];
    }
    final active = plan;
    if (active == null) return !awaitingResume;
    final finalPlan = activeBlock != null ? sequence.plans[sequence.plans.length - 1] : active;
    final finalEndsAtRest = activeBlock != null ? (finalPlan.endsAtRest && endsAtRest) : endsAtRest;
    final blockReady = activeBlock == null || activeBlock.complete;
    final finished = blockReady && stream.finishedProgram(observation, finalEndsAtRest);
    final outside = finished ? outsideBand(finalPlan, observation) : -1;
    if (finished && outside >= 0) {
      final since = settlingSinceNs;
      if (since == null) settlingSinceNs = observation.sourceTimestampNs;
      else if (Int64.toFloat(Int64.sub(observation.sourceTimestampNs, since)) * 1e-9 > SETTLE_TIMEOUT_SECONDS) {
        final index = jointIndices[outside];
        final tolerance = completionPositionTolerance;
        final error = observation.positions.get(index)
          - finalPlan.evaluate(finalPlan.durationSeconds).positions[outside];
        throw 'Joint "${robot.description().joints[index]}" stayed $error from the end of its plan, outside its '
          + '${tolerance == null ? 0.0 : tolerance[outside]} in-position band, $SETTLE_TIMEOUT_SECONDS s after the plan ran out';
      }
    }
    if (finished && outside < 0) {
      stream.markCompleted();
      completed = true;
      plan = null;
      block = null;
      sequence = BlockPlanSegments();
      planIndex = 0;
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
    final tolerance = completionPositionTolerance;
    if (!endsAtRest || tolerance == null) return -1;
    final target = active.evaluate(active.durationSeconds).positions;
    for (joint in 0...jointIndices.length) {
      final index = jointIndices[joint];
      final error = observation.positions.get(index) - target[joint];
      // A joint on a spring (a belt carriage) swings through its band, so it is settled when the amplitude its energy allows,
      // sqrt(x^2 + (v / w)^2) with w the spring's frequency, is inside the band; one with no spring is where it is.
      final frequency = springFrequencies == null ? 0.0 : springFrequencies[joint];
      final amplitude = frequency > 0.0
        ? Math.sqrt(error * error + Math.pow(observation.velocities.get(index) / frequency,
        2)) : Math.abs(error);
      if (amplitude > tolerance[joint]) return joint;
    }
    return -1;
  }

  public function hold():Void {
    final pending = pendingRestart;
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
    final observation = robot.snapshot();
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
      final source = heldSource();
      if (source == null || !endsAtRest || Int64.compare(source.timeNs,
        materia.motion.trajectory.Trajectory.nanoseconds(source.plan.durationSeconds)) != 0) {
        throw "Moving published paths resume through a certified rest-start publication";
      }
      // The certified source is fully consumed at physical rest. Resume its
      // process latches through the owner; there is no geometry to regenerate.
      if (session.resume()) {
        stream.submit(session, RobotCommand.Resume);
        deferredRefill = true;
      }
      return;
    }
    if (session.resume() && plan != null) {
      final observation = robot.snapshot();
      final activeBlock = block;
      if ((activeBlock == null || activeBlock.complete) && stream.finishedProgram(observation)) {
        // A hold can settle exactly at the plan's end. There is no path left for
        // the runtime to resume; retire it so the next program block can start.
        stream.markCompleted();
        completed = true;
        plan = null;
        block = null;
        sequence = BlockPlanSegments();
        planIndex = 0;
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
    final scale = pendingFeedOverride;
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
    final snapshot = robot.snapshot();
    if (snapshot.faultCode != 0) {
      session.observe(snapshot);
      throw 'Motion runtime fault ${snapshot.faultCode} remains after reset';
    }
    clear();
    session.reset();
  }

  public function clear():Void {
    final pending = pendingRestart;
    pendingRestart = null;
    pending?.clear();
    plan = null;
    block = null;
    sequence = BlockPlanSegments();
    planIndex = 0;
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
    final active = plan;
    if (stream.pathClock == null || active == null || session.state != Held) return null;
    final observation = robot.snapshot();
    if (observation.sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD) return null;
    final source = stream.observedSourceTimeNs(observation);
    return source == null ? null : {plan: active, timeNs: source};
  }

  /** All current coefficients are queued, so a certified successor may be queued. */
  public function allSubmitted():Bool return plan != null && stream.allSubmitted();

  public function sync():RobotSnapshot return plan == null ? robot.snapshot() : stream.sync();

  function fill():Void {
    if (plan == null) return;
    if (block != null) {
      var previous:Int;
      do {
        previous = stream.nextSegment;
        stream.fill(session, buildChunk, (first, last, error) -> {
          final snapshot = robot.snapshot();
          return 'plan chunk [$first,$last] of ${planArrays?.count() ?? 0}, '
            + 'events=$lastChunkEvents, jerkUnchecked=$jerkUnchecked, safety=${snapshot.safety}, '
            + 'active=${snapshot.trajectoryActive}, queue=${snapshot.trajectoryQueueDepth}: $error';
        }, false, sequence.limit);
        // A native plan boundary can end a chunk before the normal lead target.
        // Continue through short plans, but never spin against queue backpressure.
      } while (stream.nextSegment > previous
        && stream.chunkEndSeconds - stream.elapsedSeconds < TrajectoryStream.MIN_LEAD_SECONDS);
      return;
    }
    stream.fill(session, buildChunk, (first, last, error) -> {
      final snapshot = robot.snapshot();
      return 'plan chunk [$first,$last] of ${planArrays?.count() ?? 0}, '
        + 'events=$lastChunkEvents, jerkUnchecked=$jerkUnchecked, safety=${snapshot.safety}, '
        + 'active=${snapshot.trajectoryActive}, queue=${snapshot.trajectoryQueueDepth}: $error';
    }, heldRestart != null);
    publishFeedOverride();
  }

  var lastChunkEvents:Int = 0;

  function buildChunk(first:Int, last:Int, tag:Int64, startNs:Int64, endNs:Int64):ExecutionPlanSubmission {
    if (block != null) {
      final at = sequence.owner(first);
      final active = sequence.plans[at];
      final arrays = sequence.arrays[at];
      final localFirst = sequence.local(first);
      final localLast = localFirst + (last - first);
      final offset = sequence.starts[at];
      planArrays = arrays;
      planEvents = active.events;
      jerkUnchecked = active.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
        == TrajectoryCoreConstants.MK_CHECK_UNCHECKED;
      return stream.programSubmission(active,
        arrays,
        {
          first: localFirst,
          last: localLast,
          tag: tag,
          startNs: Int64.sub(startNs, offset),
          endNs: Int64.sub(endNs, offset)
        },
        chunkEvents,
        {
          endsAtRest: active.endsAtRest && endsAtRest,
          jerkUnchecked: jerkUnchecked
        });
    }
    final active = plan;
    final arrays = planArrays;
    if (active == null || arrays == null) throw "PlanExecutor needs an active plan";
    final restart = heldRestart;
    return stream.programSubmission(active,
      arrays,
      {
        first: first,
        last: last,
        tag: tag,
        startNs: startNs,
        endNs: endNs
      },
      chunkEvents,
      {
        endsAtRest: endsAtRest,
        jerkUnchecked: jerkUnchecked,
        replaceAfterPlanId: restart?.planId,
        replaceAfterTimeNs: restart?.timeNs,
        restartFromHeld: restart != null
      });
  }

  function chunkEvents(startNs:Int64, endNs:Int64,
      finalChunk:Bool):Array<ProcessTimedEvent> return eventsFor(planEvents,
    startNs,
    endNs,
    finalChunk);

  function eventsFor(source:ReadonlyArray<TimedEvent>, startNs:Int64, endNs:Int64,
      finalChunk:Bool):Array<ProcessTimedEvent> {
    final events:Array<ProcessTimedEvent> = [];
    for (event in source) {
      if (Int64.compare(event.timeNs,
        startNs) >= 0 && (Int64.compare(event.timeNs, endNs) < 0 || (finalChunk && Int64.compare(event.timeNs,
        endNs) <= 0))) {
        final value = switch event.value {
          case Digital(enabled):
            ProcessEventValue.Digital(enabled);
          case Analog(number):
            ProcessEventValue.Analog(number);
          case Process(command, argument):
            ProcessEventValue.Process(command, argument);
        };
        final hold = switch event.holdPolicy {
          case Keep:
            ProcessHoldPolicy.Keep;
          case SafeWhileHeld:
            ProcessHoldPolicy.SafeWhileHeld;
          case RestoreOnResume:
            ProcessHoldPolicy.RestoreOnResume;
        };
        events.push(ProcessTimedEvent(Int64.sub(event.timeNs, startNs), event.channel, value, hold));
      }
    }
    lastChunkEvents = events.length;
    return events;
  }

}
