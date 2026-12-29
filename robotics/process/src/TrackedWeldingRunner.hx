package materia.process;

import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.PlanningLimits;
import materia.motion.robot.ServoPlan.ServoPlanOptions;
import materia.motion.robot.ServoSession;
import materia.motion.robot.StructuredJointPathPlanner;
import materia.process.WeldTrackingMotion.WeldTrackingReference;
import materia.process.WelderProcessDevice.WelderChannels;
import materia.process.perception.LaserSeamTracker.LaserProfileCapture;
import materia.process.perception.LaserSeamTracker;
import materia.process.skill.WeldPlan.WeldSegment;
import materia.process.skill.WeldPlan;
import materia.process.tool.WeldFault;
import materia.process.tool.WeldSensor;
import materia.process.tool.WeldSensor.WeldReading;
import materia.robot.core.Robot;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.manipulation.ClearanceWorld;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;
import std.collections.ReadonlyArray;

private enum TrackingPhase {
  Idle;
  Preparing;
  Approaching;
  Aligning;
  Igniting;
  Depositing;
  Crater;
  Releasing;
  Exiting;
  Recovering;
  Done;
  Failed;
}

private class TrackingFeedback implements WelderFeedback {
  public var value:WeldReading = WeldSensor.idle();

  public function new() {}

  public function reading():WeldReading return value;
}

/** Sensor, channel, planning, and clearance configuration for `TrackedWeldingRunner`. */
typedef TrackedWeldingConfig = {
  sensorFrame:String,
  capture:() -> Null<LaserProfileCapture>,
  eventSource:() -> {events:Array<FiredProcessEvent>, overflow:Bool},
  channels:WelderChannels,
  limits:PlanningLimits,
  wireDiameterMeters:Float,
  ?clearance:ClearanceWorld,
  ?maxRestarts:Int,
  ?viewRolls:Array<Float>,
  ?seamLimits:materia.process.perception.LaserSeamEstimator.LaserSeamLimits
}

/** Checked air motion and measured welding share one exclusive arm owner.
 * The process lifecycle is ProcessRun's; laser failures fail safely, while arc
 * interruptions use its ordinary stopped-state backoff and re-engagement. */
class TrackedWeldingRunner implements materia.process.skill.WeldRunner implements std.Disposable {
  public final motion:ManipulatorMotion;
  public final tracking:WeldTrackingMotion;
  public var configuration:Null<materia.motion.kinematics.SixAxisConfiguration> = null;
  public private(set) var current:Null<ProcessRun> = null;
  public private(set) var distance:Float = 0.0;
  public private(set) var planningSeconds:Float = 0.0;
  public private(set) var planningIkSolves:Int = 0;
  public private(set) var runCount:Int = 0;
  public private(set) var runIndex:Int = 0;
  final checked:materia.process.WeldingPlanRunner.WeldPlanning;
  final clearance:Null<ClearanceWorld>;
  final feedback = TrackingFeedback();
  final outputs:ChannelWelderOutputs;
  final sequence:WeldServoSequence;
  final viewRolls:Array<Float>;
  var phase:TrackingPhase = Idle;
  var problem:Null<WeldPathProblem> = null;
  var original:Null<WeldPathProblem> = null;
  var failureMessage:Null<String> = null;
  var restartCount:Int = 0;
  var waiting:Float = 0.0;
  var lastCorrection:Vec3 = Vec3.zero();
  var overlapEnd:Float = 0.0;
  var pendingRuns:Array<WeldPlan> = [];
  var recoveringEntry:Bool = false;
  var schedule:Null<WeldTrackingSchedule> = null;
  var depositionEpoch:Float = 0.0;
  public static inline final ALIGNMENT_TIMEOUT:Float = 5.0;
  /** The mounted profiler must retain its authored transverse sheet orientation. */
  public static final ORIENTATION_POLICY:OrientationPolicy = OrientationPolicy.Interpolated;

  final eventSource:() -> {events:Array<FiredProcessEvent>, overflow:Bool};
  final channels:WelderChannels;
  final wireDiameterMeters:Float;
  final maxRestarts:Int;

  public function new(robot:Robot, final group:Manipulator, config:TrackedWeldingConfig) {
    final sensorFrame = config.sensorFrame;
    final capture = config.capture;
    final eventSource = config.eventSource;
    final channels = config.channels;
    final limits = config.limits;
    final wireDiameterMeters = config.wireDiameterMeters;
    final clearance = config.clearance;
    final maxRestarts = config.maxRestarts ?? 3;
    final viewRolls = config.viewRolls;
    final seamLimits = config.seamLimits;
    if (robot == null || group == null || eventSource == null || channels == null || limits == null || maxRestarts < 0)
      throw "Tracked welding needs its robot, arm, observation, events, channels and planning limits";
    if (!Math.isFinite(wireDiameterMeters) || wireDiameterMeters <= 0)
      throw "Tracked welding needs its CAD wire diameter";
    limits.requireGroup(group);
    this.eventSource = eventSource;
    this.channels = channels;
    this.wireDiameterMeters = wireDiameterMeters;
    this.maxRestarts = maxRestarts;
    this.clearance = clearance;
    this.viewRolls = viewRolls?.copy() ?? [0.0];
    checked = WeldingPlanRunner.planningWithLimits(group, limits, clearance);
    final inputFn = (channel:String) -> channel == WeldEngagementPolicy.ARC_ESTABLISHED
      ? EventValue.Digital(feedback.value.arc) : null;
    motion = ManipulatorMotion(robot, checked.compiler, inputFn, eventSource, group.jointIndices());
    final servo = ServoSession(robot, group, 0.01, 1e-3, 1e-4,
      ServoPlanOptions(limits.modelRevision, limits.calibrationRevision, 0.02, limits.acceleration,
      limits.velocity));
    final driveCheck = servo.planCheck;
    if (driveCheck == null) throw "Tracked welding servo has no plan check";
    driveCheck.options.rejects = true;
    servo.clearance = clearance;
    servo.clearanceContactAt = (q, bound) -> {
      final currentProblem = problem;
      return currentProblem != null && currentProblem.contactNeighborhood(checked.compiler.solver.forward(q), bound);
    };
    tracking = WeldTrackingMotion(servo, LaserSeamTracker(sensorFrame, WeldingPlanRunner.FRAME,
      robot.snapshot().sourceClockId, 0.1, materia.process.perception.LaserSeamEstimator(seamLimits)), capture);
    outputs = ChannelWelderOutputs(channels);
    sequence = WeldServoSequence(servo, inputFn);
  }

  public function running():Bool return phase != Idle && phase != Done && phase != Failed;
  public function completed():Bool return phase == Done;
  public function failure():Null<String> return failureMessage;
  public function restarts():Int return restartCount;
  public function phaseName():String return '$phase';

  public function run(plan:WeldPlan):Void {
    if (running() || motion.running || !tracking.atRest()) {
      final snapshot = motion.robot.snapshot();
      throw 'Tracked welding requires a stopped, released arm: session=${snapshot.sessionState}, '
        + 'trajectory=${snapshot.trajectoryActive}/${snapshot.trajectoryQueueDepth}, '
        + 'joint velocities=${[for (index in group.jointIndices()) snapshot.velocities.get(index)]}';
    }
    for (segment in plan.segments) {
      if (segment.joint == null)
        throw "Tracked welding requires the CAD joint's two faces and root line";
    }
    final began = std.time.Clock.unixTime();
    final before = group.numericSolveCount();
    final parts = checked.checkedRuns(plan, positions(), ORIENTATION_POLICY, viewRolls, configuration,
      portion -> WeldContactPath.interiorEnds(portion, wireDiameterMeters));
    pendingRuns = [for (part in parts) WeldContactPath.interiorEnds(plan.portion(part.from, part.to),
      wireDiameterMeters)];
    runCount = pendingRuns.length;
    runIndex = 0;
    restartCount = 0;
    failureMessage = null;
    planningSeconds = 0.0;
    planningIkSolves = 0;
    beginRun();
    planningSeconds = std.time.Clock.unixTime() - began;
    planningIkSolves = group.numericSolveCount() - before;
  }

  /** One owner survives the pass; each checked run releases at native idle,
   * then replans from the observed posture before another measured alignment. */
  function beginRun():Void {
    final plan = pendingRuns.shift();
    if (plan == null) throw "Tracked welding has no pending run";
    runIndex++;
    final began = std.time.Clock.unixTime();
    final before = group.numericSolveCount();
    final selection = checked.checked(plan, positions(), ORIENTATION_POLICY, viewRolls, configuration);
    original = selection.problem;
    problem = selection.problem;
    replaceSchedule(selection.problem, selection.curves);
    final program = WeldPathProgram(selection.problem, selection.curves, channels);
    distance = 0.0;
    lastCorrection = Vec3.zero();
    final parameters = selection.problem.plan.parameters;
    final travel = parameters.travelSpeed;
    final exit = WeldEngagementPolicy.crater(parameters, channels);
    exit.push(MotionOp.SetOutput(channels.arc, EventValue.Digital(false)));
    final recipe = ProcessRecipe({
      minSpeed: travel * 0.5,
      maxSpeed: travel * 2,
      nominalSpeed: travel,
      standoff: 0.0,
      orientationPolicy: OrientationPolicy.Interpolated,
      passSpacing: 0.001,
      quantityPerDistance: parameters.wireSpeed / travel,
      triggerLeadSeconds: 0.0,
      recoveryBackoff: WeldingPlanRunner.BACKOFF,
      feedChangePolicy: FeedChangePolicy.Reject,
      engagement: ProcessEngagement(WeldEngagementPolicy.ignition(parameters, channels), exit,
        WeldEngagementPolicy.ignition(parameters, channels, true)),
      approachSpeed: WeldingPlanRunner.APPROACH_SPEED,
      prepareTimeout: WeldingPlanRunner.PREPARE_TIMEOUT
    });
    final trackedState = tracking.processMotionState();
    final run = ProcessRun(recipe, selection.problem.seam,
      WelderProcessDevice(outputs, feedback, channels, {voltage: parameters.voltage}), channels.wireSpeed,
      ProcessMotionState(() -> !motion.running && trackedState.readyForRecovery()));
    current = run;
    run.start();
    phase = Preparing;
    waiting = 0.0;
    pendingApproach = program;
    planningSeconds += std.time.Clock.unixTime() - began;
    planningIkSolves += group.numericSolveCount() - before;
  }

  var pendingApproach:Null<WeldPathProgram> = null;

  public function update(dtSeconds:Float, reading:WeldReading):Void {
    if (!running()) return;
    feedback.value = reading;
    final process = current;
    final selected = problem;
    if (process == null || selected == null) throw "Tracked welding has no active run";
    try {
      if (!Math.isFinite(dtSeconds) || dtSeconds <= 0) throw "Tracked welding update needs a positive duration";
      switch phase {
        case Preparing:
          process.update(distance, dtSeconds);
          if (process.state == ProcessRunState.Failed) {
            final reason = process.failure;
            throw reason ?? "Tracked welding preparation failed";
          }
          if (process.state == ProcessRunState.Ready) launchApproach();
        case Approaching:
          motion.update(dtSeconds);
          if (motion.failure != null) throw motion.failure;
          process.update(distance);
          if (process.state == ProcessRunState.ControlledInterruption) {
            interrupt();
            return;
          }
          if (motion.completed && tracking.atRest()) {
            final batch = eventSource();
            if (batch.overflow) throw "Tracked welding output records were lost at handoff";
            tracking.start();
            waiting = 0.0;
            phase = Aligning;
          }
        case Aligning:
          process.update(distance);
          if (process.state == ProcessRunState.ControlledInterruption) {
            interrupt();
            return;
          }
          final aligned = track(distance, 0.0);
          waiting += dtSeconds;
          if (aligned != null && aligned.atTarget) {
            sequence.start(WeldEngagementPolicy.ignition(selected.plan.parameters, channels, recoveringEntry));
            phase = Igniting;
          } else if (waiting > ALIGNMENT_TIMEOUT) throw "Measured welding start did not align within its deadline";
        case Igniting:
          track(distance, 0.0);
          try sequence.update(eventSource()) catch (error:Exception) {
            if ('$error'.contains(WeldEngagementPolicy.ARC_ESTABLISHED)) {
              process.interruptNow(distance, "the arc did not establish");
              interrupt();
              return;
            }
            throw error;
          }
          process.update(distance);
          if (process.state == ProcessRunState.ControlledInterruption) {
            interrupt();
            return;
          }
          if (sequence.completed) {
            depositionEpoch = Int64.toFloat(tracking.servo.nowNs()) * 1e-9;
            phase = Depositing;
          }
        case Depositing:
          final timed = schedule;
          if (timed == null) throw "Tracked welding has no active schedule";
          final elapsed = Int64.toFloat(tracking.servo.nowNs()) * 1e-9 - depositionEpoch;
          distance = timed.distanceAt(elapsed);
          process.update(distance);
          if (process.state == ProcessRunState.ControlledInterruption) {
            interrupt();
            return;
          }
          final atEnd = elapsed >= timed.durationSeconds;
          final result = track(distance, atEnd ? 0.0 : selected.plan.parameters.travelSpeed);
          final batch = eventSource();
          if (batch.overflow) throw "Tracked welding output records were lost";
          if (atEnd) {
            if (result != null && result.atTarget) {
              sequence.start(WeldEngagementPolicy.crater(selected.plan.parameters, channels));
              phase = Crater;
            }
          }
        case Crater:
          // A supply fault after the deposited path does not travel the seam again.
          track(distance, 0.0);
          sequence.update(eventSource());
          if (sequence.completed) {
            tracking.beginRelease();
            waiting = 0.0;
            phase = Releasing;
          }
        case Releasing:
          waiting += dtSeconds;
          if (tracking.releaseUpdate()) launchExit();
          else if (waiting > WeldingPlanRunner.CLEAR_TIMEOUT)
            throw "Tracking motion did not release at native idle";
          final batch = eventSource();
          if (batch.overflow) throw "Tracked welding output records were lost during release";
        case Exiting:
          motion.update(dtSeconds);
          if (motion.failure != null) throw motion.failure;
          if (motion.completed && tracking.atRest()) {
            process.finish();
            outputs.drain();
            if (pendingRuns.length > 0) beginRun();
            else phase = Done;
          }
        case Recovering:
          if (motion.running) motion.update(dtSeconds);
          waiting += dtSeconds;
          process.update(process.interruptedAt);
          if (process.state == ProcessRunState.Recovery && tracking.atRest() && !motion.running) {
            final baseProblem = original;
            if (baseProblem == null) throw "Tracked welding lost its original problem";
            final resumed = baseProblem.recovery(process.preparedStart());
            final began = std.time.Clock.unixTime();
            final before = group.numericSolveCount();
            final choice = WeldingPlanRunner.selectProblem(checked.compiler, clearance, resumed, positions(),
              configuration);
            problem = resumed;
            distance = resumed.startDistance;
            overlapEnd = process.interruptedAt;
            replaceSchedule(resumed, choice.curves);
            pendingApproach = WeldPathProgram(resumed, choice.curves, channels, process.interruptedAt);
            planningSeconds += std.time.Clock.unixTime() - began;
            planningIkSolves += group.numericSolveCount() - before;
            launchApproach();
          } else if (waiting > WeldingPlanRunner.CLEAR_TIMEOUT)
            throw "the welder did not clear after tracked interruption";
        case Idle | Done | Failed:
      }
    } catch (error:Exception) {
      fail('$error');
    }
  }

  function launchApproach():Void {
    final source = pendingApproach;
    if (source == null) throw "Tracked welding has no pending approach";
    final compiled = source.compileApproach(checked.compiler, group, positions(), motion.compilationPlanId(),
      clearance, configuration);
    final process = current;
    if (process == null) throw "Tracked welding has no active process";
    recoveringEntry = process.state == ProcessRunState.Recovery;
    final currentProblem = problem;
    if (currentProblem == null) throw "Tracked welding has no active problem";
    process.activatePrepared(currentProblem.startDistance);
    outputs.drain();
    pendingApproach = null;
    motion.runCompiled(compiled);
    phase = Approaching;
  }

  function track(at:Float, feed:Float):Null<materia.process.WeldTrackingMotion.WeldTrackingTick> {
    final selected = problem;
    if (selected == null) throw "Tracked welding has no active problem";
    final local = Math.max(0.0, Math.min(selected.seam.length(), at - selected.startDistance));
    final reference = selected.seam.poseAt(local);
    var nearest:Null<WeldSegment> = null;
    var best = Math.POSITIVE_INFINITY;
    var fraction = 0.0;
    for (segment in selected.plan.segments) {
      final delta = segment.stop.translation().sub(segment.start.translation());
      final length2 = delta.dot(delta);
      final along = Math.max(0.0,
        Math.min(1.0, reference.translation().sub(segment.start.translation()).dot(delta) / length2));
      final error = reference.translation().sub(segment.start.translation().add(delta.scale(along))).norm();
      if (error < best) {
        nearest = segment;
        best = error;
        fraction = along;
      }
    }
    final nearestSegment = nearest;
    if (nearestSegment == null) throw "Tracked welding seam has no segments";
    final joint = nearestSegment.joint;
    if (joint == null) throw "Tracked welding segment has no joint geometry";
    final tangent = joint.stop.sub(joint.start).normalized();
    final root = joint.start.add(joint.stop.sub(joint.start).scale(fraction));
    var offset = 0.0;
    var linear = Vec3.zero();
    var angular = Vec3.zero();
    for (primitive in selected.seam.primitives) {
      if (local <= offset + primitive.length() + 1e-12) {
        final derivatives = primitive.derivativesAt(Math.max(0.0, Math.min(primitive.length(), local - offset)));
        linear = vector(derivatives.linear).scale(feed);
        angular = vector(derivatives.angular).scale(feed);
        break;
      }
      offset += primitive.length();
    }
    final timed = schedule;
    final following = phase == Depositing;
    final elapsed = Int64.toFloat(tracking.servo.nowNs()) * 1e-9 - depositionEpoch;
    var future:(Float) -> WeldTrackingReference;
    var events:Null<(Float, Float) -> Array<materia.robot.execution.ProcessTimedEvent>>;
    if (following && timed != null) {
      final activeSchedule = timed;
      final activeProblem = selected;
      future = advance -> activeSchedule.referenceAt(elapsed + advance);
      events = (advance, period) -> [
        materia.robot.execution.ProcessTimedEvent(Int64.ofInt(0), channels.wireSpeed,
          materia.robot.execution.ProcessEventValue.Analog(WeldWireRate.forProgress(activeProblem.plan.parameters,
          activeSchedule.distanceAt(elapsed + advance), activeSchedule.distanceAt(elapsed + advance + period), period,
          recoveringEntry ? overlapEnd : 0.0)))
      ];
    } else {
      future = advance -> (WeldTrackingReference(pose: reference, linear:, angular:));
      events = null;
    }
    final result = tracking.update(reference, tangent, joint.faceA, joint.faceB, linear, angular, {
      jointReference: root,
      plannedReference: future,
      queuedEvents: events
    });
    if (tracking.failure != null) throw tracking.failure;
    if (result != null) lastCorrection = result.correction;
    return result;
  }

  function launchExit():Void {
    final selected = problem;
    if (selected == null) throw "Tracked welding has no active problem";
    final start = checked.compiler.solver.forward(positions());
    final lifted = start.translation().sub(start.rotation().rotate(Vec3(0, 0, 1)).scale(WeldingPlanRunner.LIFT));
    final lift = Transform3(lifted.x, lifted.y, lifted.z, start.qx, start.qy, start.qz, start.qw);
    final burnbackLine = line(start, lift, Math.max(WeldingPlanRunner.LIFT / selected.plan.parameters.burnback, 0.01));
    final burnback = PosePath(WeldingPlanRunner.FRAME, [burnbackLine],
      [PathEvent(burnbackLine.length(), channels.arc, EventValue.Digital(false))]);
    final ops:Array<MotionOp> = [
      MotionOp.FollowPath(burnback, burnback.frameId, burnback.primitives[0].speedLimit(), burnback.events)
    ];
    final retreat = selected.retreat;
    final target = Transform3(retreat.x + lastCorrection.x, retreat.y + lastCorrection.y,
      retreat.z + lastCorrection.z, retreat.qx, retreat.qy, retreat.qz, retreat.qw);
    if (materia.motion.path.PoseMath.distance(lift, target) > 1e-10) {
      ops.push(MotionOp.FollowPath(PosePath(WeldingPlanRunner.FRAME,
        [line(lift, target, WeldingPlanRunner.APPROACH_SPEED)]), WeldingPlanRunner.FRAME,
        WeldingPlanRunner.APPROACH_SPEED, []));
    }
    final planner = StructuredJointPathPlanner(group, null, null, clearance,
      {contactPose: selected.contact, contactGuard: selected.contactNeighborhood});
    final compiler = checked.compiler.withJointPathPlanner(planner);
    final program = MotionProgram(ops, configuration);
    final compiled = compiler.compile(program, positions(), motion.compilationPlanId());
    motion.runCompiled(compiled);
    phase = Exiting;
  }

  function interrupt():Void {
    restartCount++;
    if (restartCount > maxRestarts) {
      fail('the arc could not be held in $maxRestarts restarts');
      return;
    }
    sequence.cancel();
    tracking.stop();
    if (motion.running) motion.abort();
    outputs.drain();
    waiting = 0.0;
    phase = Recovering;
  }

  public function abort():Void {
    if (!running()) return;
    sequence.cancel();
    tracking.stop();
    if (motion.running) motion.abort();
    phase = Idle;
  }

  function fail(message:String):Void {
    sequence.cancel();
    try tracking.abort(message) catch (_:Exception) {}
    try motion.abort() catch (_:Exception) {}
    failureMessage = message;
    phase = Failed;
  }

  function replaceSchedule(problem:WeldPathProblem, curves:Array<materia.motion.planner.JointPathSamples>):Void {
    final old = schedule;
    old?.dispose();
    schedule = null;
    schedule = WeldTrackingSchedule(problem, curves, checked.compiler, group);
  }

  public function dispose():Void {
    abort();
    tracking.servo.dispose();
    final old = schedule;
    old?.dispose();
    schedule = null;
  }

  function positions():Array<Float> {
    final values = motion.robot.snapshot().positions;
    return [for (index in group.jointIndices()) values.get(index)];
  }

  static function vector(values:ReadonlyArray<Float>):Vec3 return Vec3(values[0], values[1], values[2]);

  static function line(from:Transform3, to:Transform3, feed:Float):PoseLine
    return PoseLine(PoseWaypoint(from, 0.00005, 0.002), PoseWaypoint(to, 0.00005, 0.002),
      OrientationPolicy.Interpolated, 0.1, feed);
}
