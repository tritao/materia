package materia.motion.robot;

import RobotKitRuntime;
import TrajectoryCore;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.TimedJointTrajectory;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.TrajectoryState;
import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.StopMode;
import materia.robot.execution.ExecutionPlanPurpose;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.SegmentArrays;
import materia.robot.execution.TrajectorySegment;
import materia.robot.runtime.RobotRuntimeError;
import std.Int64;

private typedef StreamSegment = {timeFromStartNs:Int64, durationNs:Int64, coefficients:Array<Array<Float>>};

/** Segment range, tag and start clock for a raw motion chunk submission. */
typedef MotionChunkRange = {
  first:Int,
  last:Int,
  tag:Int64,
  startNs:Int64
}

/** Revisions, tolerances and purpose for a raw motion chunk submission. */
typedef MotionSubmissionContext = {
  modelRevision:Int64,
  calibrationRevision:Int64,
  jerkUnchecked:Bool,
  jointTolerances:Array<Float>,
  ?purpose:ExecutionPlanPurpose,
  ?positionTolerances:Array<Float>
}

/** Segment slice and timing window for a program chunk submission. */
typedef ProgramChunkWindow = {
  first:Int,
  last:Int,
  tag:Int64,
  startNs:Int64,
  endNs:Int64
}

/** Completion, validation and replacement flags for a program chunk submission. */
typedef ProgramSubmissionOptions = {
  endsAtRest:Bool,
  jerkUnchecked:Bool,
  ?replaceAfterPlanId:Int64,
  ?replaceAfterTimeNs:Int64,
  ?restartFromHeld:Bool
}

/** Anchor, revisions and tolerances for a smooth replacement submission. */
typedef SmoothReplacementOptions = {
  anchorNs:Int64,
  modelRevision:Int64,
  calibrationRevision:Int64,
  jointTolerances:Array<Float>,
  ?purpose:ExecutionPlanPurpose
}

/** Owner period, anchor margin and ownership policy for retried trajectory replacement. */
typedef ReplacementRetryTiming = {
  ownerPeriodSeconds:Float,
  marginPeriods:Int,
  ?requireOwnedPublication:Bool,
  ?queuedOrigin:(RobotSnapshot) -> Null<Int64>,
  ?sourceUntilNs:Int64
}

/** The segments a stream submits: their timing, and each one's degree and coefficients. */
interface StreamSegments {
  function count():Int;
  function jointCount():Int;
  function startNs(index:Int):Int64;
  function durationNs(index:Int):Int64;
  function degree(index:Int):Int;
  function coefficient(index:Int, joint:Int, power:Int):Float;
}

/** Segments held as Haxe values, such as a trajectory's. */
class ArrayStreamSegments implements StreamSegments {
  final segments:Array<StreamSegment>;

  public function new(segments:Array<StreamSegment>) this.segments = segments;

  public function count():Int return segments.length;
  public function jointCount():Int return segments.length == 0 ? 0 : segments[0].coefficients.length;
  public function startNs(index:Int):Int64 return segments[index].timeFromStartNs;
  public function durationNs(index:Int):Int64 return segments[index].durationNs;
  public function degree(index:Int):Int return segments[index].coefficients[0].length - 1;
  public function coefficient(index:Int, joint:Int, power:Int):Float return segments[index].coefficients[joint][power];
}

/** A plan's segments read in place from native arrays, over the robot's joints. */
class NativeStreamSegments implements StreamSegments {
  public final arrays:SegmentArrays;

  public function new(arrays:SegmentArrays) this.arrays = arrays;

  public function count():Int return arrays.count();
  public function jointCount():Int return arrays.robotJointCount();
  public function startNs(index:Int):Int64 return arrays.starts.get(index);
  public function durationNs(index:Int):Int64 return arrays.durations.get(index);
  public function degree(index:Int):Int return arrays.degrees.get(index);
  public function coefficient(index:Int, joint:Int, power:Int):Float return arrays.coefficient(index, joint, power);
}

/** Bounded owner-clock stream shared by machine motion and validated programs. */
class TrajectoryStream {
  @:processWide("thread-safe monotonic plan tag counter via Guarded")
  static final programTagCounter = PlanTagCounter(Int64.ofInt(1000000));

  public final robot:Robot;
  public final pathClock:Null<PublishedPathClockSettings>;
  public var planCheck:Null<PlanCheck> = null;
  public final planChecks:PlanCheckSummary = PlanCheckSummary();
  var checkedTrajectory:Null<Trajectory> = null;

  /** Check the whole direct move once, before any part reaches the robot. */
  public function checkMotion(trajectory:Trajectory):Void {
    if (checkedTrajectory == trajectory) return;
    final check = planCheck;
    if (check != null && check.checks()) {
      final result = check.checkTrajectory(trajectory);
      planChecks.add(result);
      if (check.options.rejects && result.diagnostics.length
        > 0) {
        throw 'plan check: ${[for (diagnostic in result.diagnostics) diagnostic.describe()].join("; ")}';
      }
    }
    checkedTrajectory = trajectory;
  }
  public private(set) var elapsedSeconds:Float = 0.0;
  public private(set) var submitted:Bool = false;
  public private(set) var nextSegment:Int = 0;
  public private(set) var chunkStartSeconds:Float = 0.0;
  public private(set) var chunkEndSeconds:Float = 0.0;
  public private(set) var finalTag:Int64 = Int64.ofInt(0);
  public private(set) var finalEndSeconds:Float = 0.0;
  public private(set) var finalDurationNs:Int64 = Int64.ofInt(0);
  var segments:StreamSegments = ArrayStreamSegments([]);
  /** Segments before this one have run: the submitted ones that are still to run are queued whatever the snapshot has seen. */
  var finishedSegments:Int = 0;
  /** Knots of the runtime's queue left unused: it counts a closing knot for each chunk it holds besides the segments'. */
  static inline final QUEUE_MARGIN:Int = 128;
  var durationSeconds:Float = 0.0;
  var references:Map<String, Float> = Map();
  var referenceTags:Array<Int64> = [];
  var nextMotionTag:Int64 = Int64.ofInt(1);
  final programTags:Bool;
  var tagBeforeSubmission:Int64 = Int64.ofInt(0);
  var scheduledOrigin:Null<Int64>;

  public function new(robot:Robot, programTags:Bool = false, ?pathClock:PublishedPathClockSettings) {
    this.robot = robot;
    this.programTags = programTags;
    this.pathClock = pathClock;
  }

  public function begin(segments:Array<StreamSegment>,
      durationSeconds:Float):Void beginSegments(ArrayStreamSegments(segments),
    durationSeconds);

  public function beginSegments(segments:StreamSegments, durationSeconds:Float, ?previousTag:Int64):Void {
    checkedTrajectory = null;
    tagBeforeSubmission = previousTag ?? (if (programTags
      && segments.count() > 0) robot.snapshot().trajectoryTag else Int64.ofInt(0));
    this.segments = segments;
    this.durationSeconds = durationSeconds;
    elapsedSeconds = 0.0;
    submitted = false;
    nextSegment = 0;
    finishedSegments = 0;
    chunkStartSeconds = 0.0;
    chunkEndSeconds = 0.0;
    finalTag = Int64.ofInt(0);
    finalEndSeconds = 0.0;
    finalDurationNs = Int64.ofInt(0);
    references = Map();
    referenceTags = [];
    scheduledOrigin = null;
  }

  /** An open program block can acquire more immutable plans while streaming. */
  public function extendDuration(seconds:Float):Void {
    if (!Math.isFinite(seconds) || seconds < durationSeconds) throw "A stream may only extend its duration";
    if (seconds == durationSeconds) return;
    durationSeconds = seconds;
    finalTag = Int64.ofInt(0);
    finalEndSeconds = 0.0;
    finalDurationNs = Int64.ofInt(0);
  }

  public function clear():Void begin([], 0.0);

  public function markCompleted():Void {
    elapsedSeconds = durationSeconds;
    // Release borrowed native arrays before the owner disposes a consumed plan.
    segments = ArrayStreamSegments([]);
    references = Map();
    referenceTags = [];
  }

  public function allSubmitted():Bool return submitted && nextSegment >= segments.count();

  /** Owner-clock origin proved by an observed tag or an accepted initial /
   * replacement submission. Native source-token admission stays authoritative.
   */
  public function observedOrigin(observation:RobotSnapshot):Null<Int64> {
    final start = references.get(Int64.toStr(observation.trajectoryTag));
    if (start == null) {
      final accepted = scheduledOrigin;
      return (accepted != null && submitted && Int64.compare(observation.trajectoryTimeNs,
        accepted) <= 0) ? accepted : null;
    }
    return Int64.sub(observation.trajectoryTimeNs,
      Int64.add(Trajectory.nanoseconds(start), observation.trajectoryTagTimeNs));
  }

  /** Source coordinate only when this publication owns the observed tag.
   * Future queued sources and a previous owner's retained tag are not evidence.
   */
  public function observedSourceTimeNs(observation:RobotSnapshot):Null<Int64> {
    if (!submitted) return null;
    final start = references.get(Int64.toStr(observation.trajectoryTag));
    if (start == null) return null;
    final local = Int64.add(Trajectory.nanoseconds(start), observation.trajectoryTagTimeNs);
    if (Int64.compare(local,
      Int64.ofInt(0)) < 0 || Int64.compare(local, Trajectory.nanoseconds(durationSeconds)) > 0) {
      return null;
    }
    return local;
  }

  public function sync():RobotSnapshot {
    final observation = robot.snapshot();
    final start = references.get(Int64.toStr(observation.trajectoryTag));
    if (start != null) {
      // Retire only after observing one of this stream's own publications.
      // Before the owner applies a new command, its snapshot can still carry
      // a numerically larger homing tag from a different identity domain.
      while (programTags && referenceTags.length > 0 && Int64.compare(referenceTags[0],
        observation.trajectoryTag) < 0) {
        final retired = referenceTags[0];
        referenceTags.shift();
        references.remove(Int64.toStr(retired));
      }
      elapsedSeconds = elapsedFromSnapshot(observation, start, durationSeconds);
    }
    return observation;
  }

  /** Observe and submit through the same fault boundary for axes and arms. */
  public function observe(session:MotionSession, snapshot:RobotSnapshot):RobotSnapshot {
    session.observe(snapshot);
    session.requireReady();
    return snapshot;
  }

  public function submit(session:MotionSession, command:RobotCommand):Void {
    try robot.submit(command) catch (error:Exception) {
      session.reject();
      throw error;
    }
    observe(session, robot.snapshot());
  }

  /**
    Submits a chunk of a plan. False when the runtime had no room for it, which is flow control and not a fault (a dense
    path can fill the runtime's queue before the two seconds the stream keeps ahead are in it); any other refusal faults
    the session.
   **/
  function submitChunk(session:MotionSession, command:RobotCommand):Bool {
    try robot.submit(command) catch (error:RobotRuntimeError) {
      if (error.status == RobotKitRuntimeConstants.RK_ERROR_QUEUE_FULL) return false;
      session.reject();
      throw error;
    } catch (error:Exception) {
      session.reject();
      throw error;
    }
    observe(session, robot.snapshot());
    return true;
  }

  public function stop(session:MotionSession, mode:StopMode):Void {
    try robot.stop(mode) catch (error:Exception) {
      session.reject();
      throw error;
    }
    observe(session, robot.snapshot());
  }

  public static function atRest(snapshot:RobotSnapshot):Bool return (snapshot.sessionState
    == RobotKitRuntimeConstants.RK_SESSION_HELD
    || !snapshot.trajectoryActive) && snapshot.sessionState != RobotKitRuntimeConstants.RK_SESSION_STOPPING;

  public static function elapsedFromSnapshot(observation:RobotSnapshot,
      startSeconds:Float, durationSeconds:Float):Float {
    final runtimeSeconds = Int64.toFloat(observation.trajectoryTagTimeNs) * 1e-9;
    return Math.isFinite(runtimeSeconds) ? Math.min(durationSeconds,
      Math.max(0.0, startSeconds + runtimeSeconds)) : 0.0;
  }

  /** Seconds of motion a stream keeps submitted ahead of the robot. */
  public static inline final BUFFER_SECONDS = 2.0;
  /**
    Seconds of motion one call adds at most. The robot checks every segment it
    takes, so topping the buffer up a little a tick keeps that cost even
    instead of a burst when a plan starts or the buffer runs low.
   **/
  public static inline final CHUNK_SECONDS = 0.1;
  /** Seconds of motion always submitted ahead of the robot, however long its ticks. */
  public static inline final MIN_LEAD_SECONDS = 0.25;

  /**
    Keeps a bounded window of motion submitted ahead of the robot, whatever
    the transport and within the room left in its queue: one submission a
    call, of `CHUNK_SECONDS` or as much as brings the robot's lead to
    `MIN_LEAD_SECONDS`, until `BUFFER_SECONDS` is ahead.
   **/
  public function fill(session:MotionSession,
      build:(Int, Int, Int64, Int64, Int64) -> ExecutionPlanSubmission,
      describeFailure:(Int, Int, Exception) -> String,
      replacingHeldQueue:Bool = false,
      ?chunkLimit:(Int) -> Int):Void {
    final total = segments.count();
    final ahead = chunkEndSeconds - elapsedSeconds;
    final clock = pathClock;
    final minimum = clock == null ? CHUNK_SECONDS : Math.max(CHUNK_SECONDS, clock.minimumWindowSeconds());
    final buffer = clock == null ? BUFFER_SECONDS : Math.max(BUFFER_SECONDS, minimum + MIN_LEAD_SECONDS);
    if (nextSegment >= total || ahead >= buffer) return;
    // A submission is bounded only by the room left in the runtime's queue. The depth the snapshot reports lags the
    // submissions still on their way to it, and a dense path (a shaped curve) can fill the queue in a tick or two, so what
    // was submitted and has not run yet is counted as well (and a margin: the runtime counts a knot at the end of every chunk it holds).
    while (finishedSegments < nextSegment && Int64.toFloat(Int64.add(segments.startNs(finishedSegments),
      segments.durationNs(finishedSegments))) * 1e-9 <= elapsedSeconds) {
      finishedSegments++;
    }
    final queued = replacingHeldQueue ? 0 : Math.max(robot.snapshot().trajectoryQueueDepth,
      nextSegment - finishedSegments).toInt();
    final available = RobotKitRuntimeConstants.RK_MAX_TRAJECTORY_QUEUE_POINTS - queued - QUEUE_MARGIN;
    final limit = chunkLimit == null ? total : chunkLimit(nextSegment);
    if (limit <= nextSegment || limit > total) throw "Invalid stream chunk boundary";
    final room = Math.min(available, limit - nextSegment).toInt();
    // A queue with no room to speak of is waited on rather than fed a segment at a time.
    if (room < Math.min(16, limit - nextSegment)) return;
    final horizonNs = Trajectory.nanoseconds(Math.max(elapsedSeconds, chunkEndSeconds) + Math.max(minimum,
      MIN_LEAD_SECONDS - ahead));
    var count = 1;
    while (count < room && Int64.compare(segments.startNs(nextSegment + count), horizonNs) < 0) count++;
    final first = nextSegment;
    if (clock != null && room >= total - first) {
      final selectedEnd = Int64.add(segments.startNs(first + count - 1), segments.durationNs(first + count - 1));
      final sourceEnd = Int64.add(segments.startNs(total - 1), segments.durationNs(total - 1));
      // Keep a short source tail in this window, rather than emitting a
      // separate moving publication with no room for its stop support.
      if (Int64.compare(Int64.sub(sourceEnd,
        selectedEnd), Int64.add(clock.guardNs, clock.ownerPeriodNs)) < 0) {
        count = total - first;
      }
    }
    final last = first + count;
    final startNs = segments.startNs(first);
    final endNs = Int64.add(segments.startNs(last - 1), segments.durationNs(last - 1));
    final tag = programTags ? programTagCounter.take() : nextMotionTag;
    final submission = build(first, last, tag, startNs, endNs);
    // An accepted first program chunk starts a fresh zero-origin runtime
    // queue. Its old observed tag may remain until the first owner tick; keep
    // the accepted origin rather than waiting one host frame to observe it.
    final clockPolicy = submission.pathClock;
    final startsQueue = programTags && !submitted && first == 0 && Int64.compare(startNs, Int64.ofInt(0)) == 0
      && (!robot.snapshot().trajectoryActive || (clockPolicy != null && clockPolicy.restartFromHeld));
    try {
      if (!submitChunk(session, RobotCommand.ExecutionPlan(submission))) {
        // The runtime's queue is full: nothing was taken, and the chunk goes again once the robot has run some of it.
        if (programTags) programTagCounter.giveBack(tag);
        return;
      }
    } catch (error:Exception) throw describeFailure(first, last, error);
    if (!programTags) nextMotionTag = Int64.add(nextMotionTag, Int64.ofInt(1));
    final startSeconds = Int64.toFloat(startNs) * 1e-9;
    references.set(Int64.toStr(tag), startSeconds);
    referenceTags.push(tag);
    if (startsQueue) scheduledOrigin = Int64.ofInt(0);
    submitted = true;
    nextSegment = last;
    chunkStartSeconds = startSeconds;
    chunkEndSeconds = Int64.toFloat(endNs) * 1e-9;
    if (last == total) {
      finalTag = tag;
      finalEndSeconds = chunkEndSeconds;
      finalDurationNs = Int64.sub(endNs, startNs);
    }
  }

  public function motionSubmission(trajectory:Trajectory,
      range:MotionChunkRange,
      context:MotionSubmissionContext):ExecutionPlanSubmission {
    final first = range.first;
    final last = range.last;
    final tag = range.tag;
    final startNs = range.startNs;
    final modelRevision = context.modelRevision;
    final calibrationRevision = context.calibrationRevision;
    final jerkUnchecked = context.jerkUnchecked;
    final jointTolerances = context.jointTolerances;
    final purpose = context.purpose ?? ExecutionPlanPurpose.Program;
    final positionTolerances = context.positionTolerances;
    checkMotion(trajectory);
    final startSeconds = Int64.toFloat(startNs) * 1e-9;
    final payload:Array<TrajectorySegment> = [];
    for (index in first...last) {
      payload.push(TrajectorySegment(Int64.sub(segments.startNs(index), startNs),
        segments.durationNs(index),
        [for (joint in 0...segments.jointCount())
        [for (power in 0...segments.degree(index) + 1) segments.coefficient(index,
        joint,
        power)]]));
    }
    final state = trajectory.evaluate(startSeconds);
    var velocity = state.velocities;
    var acceleration = state.accelerations;
    if (segments.degree(first) == 1) {
      velocity = [for (_ in state.positions) 0.0];
      if (first > 0) {
        for (joint in 0...velocity.length) velocity[joint] = segments.coefficient(first - 1, joint, 1);
      }
      acceleration = [for (_ in state.positions) 0.0];
    }
    final accelerationTolerance = jointTolerances.copy();
    if (!jerkUnchecked && first > 0 && segments.degree(first) != 1) {
      // Ruckig phases meet on a rounded nanosecond boundary. State the clock
      // allowance here; the runtime also bounds it by the compiled acceleration cap.
      final previous = trajectory.evaluate(Math.max(0.0, startSeconds - 1e-9));
      for (joint in 0...state.positions.length) {
        accelerationTolerance[joint] = jointTolerances[joint]
          + 0.5e-9 * (Math.abs(previous.jerks[joint]) + Math.abs(state.jerks[joint]));
      }
    }
    if (jerkUnchecked && segments.degree(first) != 1) {
      final previousAcceleration = first == 0 ? [for (_ in state.positions) 0.0] : trajectory.evaluate(Math.max(0.0,
        startSeconds - 1e-9)).accelerations;
      for (joint in 0...state.positions.length) {
        accelerationTolerance[joint] = Math.abs(acceleration[joint]
          - previousAcceleration[joint]) + 10.0 * jointTolerances[joint];
      }
    }
    return ExecutionPlanSubmission(tag, modelRevision, calibrationRevision, 1, {
      position: state.positions,
      velocity: velocity,
      acceleration: acceleration
    }, payload, {
      positionTolerances: first == 0 && positionTolerances != null ? positionTolerances : jointTolerances,
      velocityTolerances: jointTolerances,
      accelerationTolerances: accelerationTolerance,
      endsAtRest: last == segments.count(),
      jerkUnchecked: jerkUnchecked,
      controlAcceleration: trajectory.controlAcceleration,
      purpose: purpose
    });
  }

  /**
    Build a program chunk over the robot's joints from the plan's segment
    arrays, which go to the robot in place, after the caller selects events.
   **/
  public function programSubmission(plan:ExecutionPlan,
      arrays:SegmentArrays,
      window:ProgramChunkWindow,
      selectEvents:(Int64, Int64, Bool) -> Array<ProcessTimedEvent>,
      options:ProgramSubmissionOptions):ExecutionPlanSubmission {
    final first = window.first;
    final last = window.last;
    final tag = window.tag;
    final startNs = window.startNs;
    final endNs = window.endNs;
    final endsAtRest = options.endsAtRest;
    final jerkUnchecked = options.jerkUnchecked;
    final replaceAfterPlanId = options.replaceAfterPlanId;
    final replaceAfterTimeNs = options.replaceAfterTimeNs;
    final restartFromHeld = options.restartFromHeld ?? false;
    final startSeconds = Int64.toFloat(startNs) * 1e-9;
    final state = plan.evaluate(startSeconds);
    final chunk = arrays.slice(first, last);
    final events = selectEvents(startNs, endNs, last == arrays.count());
    final fixedPositions = arrays.heldPositions;
    // Joints coupled to planned ones, such as lead screws, start where their leaders put them.
    final positions = arrays.robotValues(state.positions, fixedPositions, true);
    final zero = [for (_ in fixedPositions) 0.0];
    var startVelocity = arrays.robotValues(first == 0 ? plan.startVelocities() : state.velocities, zero, false);
    var startAcceleration = arrays.robotValues(first == 0 ? plan.startAccelerations() : state.accelerations,
      zero,
      false);
    // Linear chunks promise the preceding chord at a continuation anchor.
    if (chunk.degrees.get(0) == 1) {
      startAcceleration = zero.copy();
      startVelocity = first == 0 ? zero.copy() : [for (joint in 0...fixedPositions.length) arrays.coefficient(first - 1,
        joint,
        1)];
    }
    // A coupled joint allows its leader's error, scaled by the ratio: a lead screw's turns are
    // its axis's travel times thousands.
    final tolerance = [for (_ in fixedPositions) 0.02];
    final sourceTolerance = [for (_ in state.positions) 0.02];
    final pTol = arrays.robotTolerances(first == 0 ? plan.positionTolerances() : sourceTolerance, tolerance);
    final vTol = arrays.robotTolerances(first == 0 ? plan.velocityTolerances() : sourceTolerance, tolerance);
    var aTol = arrays.robotTolerances(first == 0 ? plan.accelerationTolerances() : sourceTolerance, tolerance);
    final scale = arrays.robotTolerances([for (_ in state.positions) 1.0], [for (_ in fixedPositions) 1.0]);
    // Retain the authored tolerances; the runtime caps checked-C2 seams by its
    // nanosecond rounding bound in the robot's actual joint units.
    if (!jerkUnchecked && first > 0) aTol = arrays.robotTolerances(plan.accelerationTolerances(), tolerance);
    if (chunk.degrees.get(0) > 1) {
      final preceding = plan.evaluate(Math.max(0.0, startSeconds - 1e-9));
      final precedingAcceleration = first == 0 ? zero : arrays.robotValues(preceding.accelerations, zero, false);
      // The runtime compares with the previous segment's end, which the instant a nanosecond before stands for: they
      // differ by the jerk over that nanosecond, which a quintic with a large jerk makes more than the fixed slack.
      final precedingJerk = first == 0 ? zero : arrays.robotValues(preceding.jerks, zero, false);
      final startJerk = first == 0 ? zero : arrays.robotValues(state.jerks, zero, false);
      for (joint in 0...fixedPositions.length) {
        final polynomialAcceleration = 2.0 * chunk.coefficient(0, joint, 2);
        final clock = 1e-9 * (Math.abs(precedingJerk[joint]) + Math.abs(startJerk[joint]));
        if (jerkUnchecked || first == 0) {
          aTol[joint] = Math.max(aTol[joint],
            Math.abs(polynomialAcceleration - startAcceleration[joint]) + 1e-5 * scale[joint] + clock);
          aTol[joint] = Math.max(aTol[joint],
            Math.abs(polynomialAcceleration - precedingAcceleration[joint]) + 1e-5 * scale[joint] + clock);
        }
        startAcceleration[joint] = polynomialAcceleration;
      }
    }
    return ExecutionPlanSubmission(tag, plan.modelRevision, plan.calibrationRevision, 1, {
      position: positions,
      velocity: startVelocity,
      acceleration: startAcceleration
    }, null, {
      replaceAfterPlanId: replaceAfterPlanId,
      replaceAfterTimeNs: replaceAfterTimeNs,
      positionTolerances: pTol,
      velocityTolerances: vTol,
      accelerationTolerances: aTol,
      endsAtRest: last == arrays.count() && endsAtRest,
      events: events,
      jerkUnchecked: jerkUnchecked,
      arrays: chunk,
      purpose: Program,
      pathClock: pathClock?.policy(Int64.sub(endNs, startNs),
        last == arrays.count() && endsAtRest,
        restartFromHeld)
    });
  }

  public function finishedMotion(observation:RobotSnapshot):Bool {
    if (!submitted || Int64.compare(finalTag,
      Int64.ofInt(0)) == 0 || finalEndSeconds < durationSeconds - 1e-9 || Int64.compare(observation.trajectoryTag,
      finalTag) != 0) {
      return false;
    }
    final finalTime = Int64.toFloat(observation.trajectoryTagTimeNs) * 1e-9;
    return Math.isFinite(finalTime) && finalEndSeconds - chunkStartSeconds <= finalTime + 1e-9
      && !observation.trajectoryActive && observation.trajectoryQueueDepth == 0;
  }

  public function finishedProgram(observation:RobotSnapshot, endsAtRest:Bool = true):Bool {
    if (Int64.compare(finalTag, Int64.ofInt(0)) == 0) return false;
    // A previous owner's retained tag is not evidence that this plan ran.
    if (programTags && Int64.compare(observation.trajectoryTag, tagBeforeSubmission) == 0) return false;
    final tagOrder = Int64.compare(observation.trajectoryTag, finalTag);
    if (!endsAtRest && tagOrder > 0) return true;
    if (tagOrder != 0 || Int64.compare(observation.trajectoryTagTimeNs, finalDurationNs) < 0) return false;
    return !endsAtRest || (!observation.trajectoryActive && observation.trajectoryQueueDepth == 0);
  }

  public function shouldRefill(dt:Float, fixedTimestepSeconds:Float):Bool {
    if (nextSegment >= segments.count()) return false;
    final lead = Math.max(BUFFER_SECONDS, Math.max(fixedTimestepSeconds, dt) * 2.0);
    if (chunkEndSeconds - elapsedSeconds <= lead + 1e-9) return true;
    if (elapsedSeconds <= 1e-9) return false;
    final observation = robot.snapshot();
    return !observation.trajectoryActive || observation.trajectoryQueueDepth == 0;
  }

  /** Replace a queued program transactionally, then refill the successor with
   * the ordinary bounded stream. All local ownership changes follow admission.
   * The caller keeps the certified plan and its arrays alive while executing.
   */
  public function replaceCertified(plan:ExecutionPlan,
      arrays:SegmentArrays,
      observation:RobotSnapshot,
      anchorNs:Int64,
      sourceNs:Int64,
      selectEvents:(Int64, Int64, Bool) -> Array<ProcessTimedEvent>):Void {
    if (!programTags || arrays.count() < 1 || Int64.compare(observation.activePlanId,
      Int64.ofInt(0)) <= 0 || Int64.compare(anchorNs,
      observation.committedUntilNs) <= 0) {
      throw "Certified replacement requires an active program and future anchor";
    }
    final room = RobotKitRuntimeConstants.RK_MAX_TRAJECTORY_QUEUE_POINTS - QUEUE_MARGIN;
    var count = 1;
    final horizon = Trajectory.nanoseconds(MIN_LEAD_SECONDS);
    while (count < arrays.count() && count < room && Int64.compare(arrays.starts.get(count), horizon) < 0) count++;
    final endNs = Int64.add(arrays.starts.get(count - 1), arrays.durations.get(count - 1));
    final tag = programTagCounter.take();
    final unchecked = plan.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
      == TrajectoryCoreConstants.MK_CHECK_UNCHECKED;
    var sourceTag:Null<Int64> = null;
    for (ownedTag in referenceTags) {
      final start = references.get(Int64.toStr(ownedTag));
      if (start != null && Int64.compare(Trajectory.nanoseconds(start), sourceNs) <= 0) sourceTag = ownedTag;
    }
    if (sourceTag == null || Int64.compare(sourceNs, Trajectory.nanoseconds(chunkEndSeconds))
      > 0) {
      throw "Certified replacement anchor has no submitted source revision";
    }
    final submission = programSubmission(plan,
      arrays,
      {first: 0, last: count, tag: tag, startNs: Int64.ofInt(0), endNs: endNs},
      selectEvents,
      {
        endsAtRest: plan.endsAtRest,
        jerkUnchecked: unchecked,
        replaceAfterPlanId: sourceTag,
        replaceAfterTimeNs: anchorNs
      });
    robot.submit(RobotCommand.ExecutionPlan(submission));
    // Preserve the pre-admission tag: the owner may already have applied the
    // replacement by the next snapshot. No second runtime observation is needed.
    beginSegments(NativeStreamSegments(arrays), plan.durationSeconds, observation.trajectoryTag);
    scheduledOrigin = anchorNs;
    submitted = true;
    nextSegment = count;
    chunkEndSeconds = Int64.toFloat(endNs) * 1e-9;
    references.set(Int64.toStr(tag), 0.0);
    referenceTags.push(tag);
    if (count == arrays.count()) {
      finalTag = tag;
      finalEndSeconds = chunkEndSeconds;
      finalDurationNs = endNs;
    }
  }

  /** Record a smooth replacement already accepted by the runtime. */
  public function recordReplacement(tag:Int64):Void {
    submitted = true;
    nextSegment = segments.count();
    chunkStartSeconds = 0.0;
    chunkEndSeconds = durationSeconds;
    finalTag = tag;
    finalEndSeconds = durationSeconds;
    finalDurationNs = Trajectory.nanoseconds(durationSeconds);
    references.set(Int64.toStr(tag), 0.0);
    referenceTags.push(tag);
  }

  public function submitSmoothReplacement(planned:Trajectory,
      state:TrajectoryState,
      observation:RobotSnapshot,
      options:SmoothReplacementOptions):Int64 {
    final anchorNs = options.anchorNs;
    final modelRevision = options.modelRevision;
    final calibrationRevision = options.calibrationRevision;
    final jointTolerances = options.jointTolerances;
    final purpose = options.purpose ?? ExecutionPlanPurpose.Program;
    checkMotion(planned);
    final tag = nextMotionTag;
    final payload = [for (segment in planned.segments()) TrajectorySegment(segment.timeFromStartNs,
      segment.durationNs,
      segment.coefficients)];
    robot.submit(RobotCommand.ExecutionPlan(ExecutionPlanSubmission(tag, modelRevision, calibrationRevision, 1, {
      position: state.positions,
      velocity: state.velocities,
      acceleration: state.accelerations
    }, payload, {
      replaceAfterPlanId: observation.activePlanId,
      replaceAfterTimeNs: anchorNs,
      positionTolerances: jointTolerances,
      velocityTolerances: jointTolerances,
      accelerationTolerances: jointTolerances,
      endsAtRest: true,
      jerkUnchecked: false,
      controlAcceleration: planned.controlAcceleration,
      purpose: purpose
    })));
    nextMotionTag = Int64.add(nextMotionTag, Int64.ofInt(1));
    return tag;
  }

  /** Free-motion replacement through the same owner-clock transaction as certified paths. */
  public function replaceWithRetry(executing:Trajectory,
      observe:() -> RobotSnapshot,
      ownerPeriodSeconds:Float,
      marginPeriods:Int,
      planFromState:(TrajectoryState) -> Trajectory,
      submit:(Trajectory, TrajectoryState, RobotSnapshot, Int64) -> Trajectory):Null<Trajectory> {
    return replaceTimedWithRetry(executing,
      observe,
      {ownerPeriodSeconds: ownerPeriodSeconds, marginPeriods: marginPeriods},
      (state, sourceNs) -> planFromState(state),
      submit,
      planned -> planned.dispose());
  }

  /** Reobserve the committed horizon after a rejected replacement. The source
   * clock is exact integer time in the executing motion, including streamed tag
   * offsets. A path caller must generate from its retained law at that clock and
   * certify the candidate before submitting it. This helper owns only rejected
   * candidates; a successful submit transfers ownership to the caller.
   */
  public function replaceTimedWithRetry<T>(executing:TimedJointTrajectory,
      observe:() -> RobotSnapshot,
      timing:ReplacementRetryTiming,
      planFromState:(TrajectoryState, Int64) -> T,
      submit:(T, TrajectoryState, RobotSnapshot, Int64) -> T,
      discard:(T) -> Void):Null<T> {
    final ownerPeriodSeconds = timing.ownerPeriodSeconds;
    final marginPeriods = timing.marginPeriods;
    final requireOwnedPublication = timing.requireOwnedPublication ?? false;
    final queuedOrigin = timing.queuedOrigin;
    final sourceUntilNs = timing.sourceUntilNs;
    if (!Math.isFinite(ownerPeriodSeconds) || ownerPeriodSeconds <= 0.0
      || marginPeriods < 1) {
      throw "Replacement requires a positive owner period and future anchor margin";
    }
    for (_ in 0...2) {
      final observation = observe();
      final profile = (#if wasm (null:Null<String>) #else std.process.Environment
        .variable("MOTIONKIT_REPLACEMENT_PROFILE") #end) == "1";
      if (!observation.trajectoryActive || Int64.compare(observation.activePlanId, Int64.ofInt(0)) == 0) return null;
      // Tags name streamed chunks. Recover the trajectory origin using the
      // chunk's recorded offset, rather than treating every tag as time zero.
      final chunkStart = references.get(Int64.toStr(observation.trajectoryTag));
      var queuedStart:Null<Int64> = chunkStart == null ? observedOrigin(observation) : null;
      if (chunkStart == null && queuedStart == null && queuedOrigin != null) queuedStart = queuedOrigin(observation);
      // A certified source must own the observed publication. Runtime plan
      // IDs name submitted chunks, not ExecutionPlan.planId, and may already
      // name an appended successor before the next owner tick selects it.
      if (requireOwnedPublication && chunkStart == null && queuedStart == null) {
        if (profile) {
          println("PATH_REPLACEMENT "
            + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
              std.json.JsonField("reason", std.json.JsonValue.Text("unowned-tag")),
              std.json.JsonField("tag", std.json.JsonValue.Text(Int64.toStr(observation.trajectoryTag))),
              std.json.JsonField("clock", std.json.JsonValue.Text(Int64.toStr(observation.trajectoryTimeNs))),
              std.json.JsonField("committed", std.json.JsonValue.Text(Int64.toStr(observation.committedUntilNs))),
              std.json.JsonField("duration", std.json.JsonValue.Number(executing.duration()))
            ]))));
        }
        return null;
      }
      var localNs = Int64.ofInt(0);
      if (chunkStart != null) localNs = Int64.add(Trajectory.nanoseconds(chunkStart), observation.trajectoryTagTimeNs);
      else if (queuedStart == null && Int64.compare(observation.trajectoryTimeNs, Int64.ofInt(0)) != 0) return null;
      // Before the first owner cycle the accepted queue has no observed tag
      // yet. Its trajectory clock is still zero, so that origin is known.
      final startNs = queuedStart ?? Int64.sub(observation.trajectoryTimeNs, localNs);
      final marginNs = Trajectory.nanoseconds(ownerPeriodSeconds * marginPeriods);
      var anchorNs = Int64.add(observation.committedUntilNs, marginNs);
      if (Int64.compare(anchorNs, startNs) < 0) anchorNs = startNs;
      // A replaced publication owns only its retained prefix. Its original
      // coefficients after this anchor have already been cancelled.
      if (sourceUntilNs != null && Int64.compare(anchorNs, sourceUntilNs) >= 0) return null;
      final sourceNs = Int64.sub(anchorNs, startNs);
      final localSeconds = Int64.toFloat(sourceNs) * 1e-9;
      if (profile) {
        println("PATH_REPLACEMENT "
          + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
            std.json.JsonField("reason", std.json.JsonValue.Text("source-anchor")),
            std.json.JsonField("tag", std.json.JsonValue.Text(Int64.toStr(observation.trajectoryTag))),
            std.json.JsonField("clock", std.json.JsonValue.Text(Int64.toStr(observation.trajectoryTimeNs))),
            std.json.JsonField("committed", std.json.JsonValue.Text(Int64.toStr(observation.committedUntilNs))),
            std.json.JsonField("anchor", std.json.JsonValue.Text(Int64.toStr(anchorNs))),
            std.json.JsonField("local", std.json.JsonValue.Number(localSeconds)),
            std.json.JsonField("duration", std.json.JsonValue.Number(executing.duration()))
          ]))));
      }
      // Any interior executor tick owns a source state. Reserving another
      // complete owner period at the publication tail skips a valid anchor
      // and delays requests just before a window boundary by one tick.
      if (Int64.compare(sourceNs, Int64.ofInt(0)) < 0 || Int64.compare(sourceNs,
        Trajectory.nanoseconds(executing.duration())) >= 0) {
        return null;
      }
      final state = executing.evaluate(localSeconds);
      final planned = planFromState(state, sourceNs);
      try {
        return submit(planned, state, observation, anchorNs);
      } catch (error:RobotRuntimeError) {
        discard(planned);
        if (error.status != RobotKitRuntimeConstants.RK_ERROR_INVALID_STATE) throw error;
      } catch (error:Exception) {
        discard(planned);
        throw error;
      }
    }
    return null;
  }
}
