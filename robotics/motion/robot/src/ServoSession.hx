package materia.motion.robot;

import RobotKitRuntime;
import materia.motion.kinematics.Twist6;
import materia.motion.robot.ManipulatorServo.ServoStep;
import materia.motion.robot.ServoPlan.ServoPlanOptions;
import materia.robot.core.JointTarget;
import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.manipulation.Manipulator;
import materia.robot.policy.VelocityReference.CommandRejection;
import materia.robot.runtime.RobotRuntimeError;
import std.Int64;
import std.collections.ReadonlyArray;

/** What one servo tick did. */
class ServoTick {
  /** The joint velocities commanded for the next period, in arm order. */
  public final velocity:Array<Float>;
  /** True while no live command is being followed and the arm is braking (or at rest). */
  public final braking:Bool;
  /** True once braking has brought every joint to rest. */
  public final atRest:Bool;

  public function new(velocity:Array<Float>, braking:Bool, atRest:Bool, public final step:Null<ServoStep>) {
    this.velocity = velocity;
    this.braking = braking;
    this.atRest = atRest;
  }
}

/**
 * Live Cartesian servoing of an arm (jogging, teleoperation) as a cyclic
 * reference (motion/plans/LANE_D_REDUNDANCY_SERVO.md, LD-D3), not a queue
 * of trajectories to replace:
 *
 * - an operator submits tool twists (base frame, at the TCP) with a sequence
 *   and a deadline on the robot's clock; older sequences, non-finite twists
 *   and already-passed deadlines are rejected;
 * - every robot tick, `update` reads the snapshot, takes one bounded,
 *   acceleration-limited `ManipulatorServo` step towards the live twist and
 *   submits the resulting joint velocities;
 * - when the deadline passes without a newer command (or on `stop`), the
 *   twist becomes zero and the arm brakes to rest within its acceleration
 *   limits, so a lost operator leaves the arm standing, not moving on.
 *
 * The clock is the snapshot's `sourceTimestampNs`. The joint targets carry
 * the deadline too (braking ones a two-period keepalive), so if the host
 * stalls, the runtime brakes each joint to zero within its own acceleration
 * limit. That brake is plain per joint, so the tool leaves its line and a
 * joint may reach its limit; while `update` runs, the session's brake keeps
 * the servo's limits. Joint targets are sticky in the runtime, so braking
 * ends with exact zeros, sent without a deadline.
 *
 * With `ServoPlanOptions` the session drives robots that execute plans
 * instead (the virtual device): `update` keeps a short stream of one-period
 * `ServoPlan` chunks queued ahead of execution, each stepping the servo from
 * the state at the end of the queue (so the servo acts `leadSeconds` ahead).
 * Braking ends the stream with a chunk at rest. A stalled host lets the
 * queue run dry within the lead, and the runtime or device then brakes
 * every joint at its acceleration limit (reporting an underflow).
 */
class ServoSession implements std.Disposable {
  public var planCheck:Null<PlanCheck>;
  public final planChecks:PlanCheckSummary = PlanCheckSummary();
  /** Optional cell clearance for plan streaming, including the abort braking envelope. */
  public var clearance:Null<materia.robot.manipulation.ClearanceWorld> = null;
  /** Whether the owner is inside the tool's allowed contact zone. */
  public var clearanceContact:Bool = false;
  /** Contact permission must cover the complete chunk and its braking envelope. */
  public var clearanceContactAt:Null<(Array<Float>, Float) -> Bool> = null;
  final servo:ManipulatorServo;
  final indices:ReadonlyArray<Int>;
  var twist:Array<Float> = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
  var live = false;
  var deadlineNs:Int64 = Int64.ofInt(0);
  var lastSequence = 0;
  var lastNs:Null<Int64> = null;
  var commanded:Array<Float>;
  var hasSubmittedTarget = false;
  var lastSubmittedAtRest = false;
  var velocityControlActive = false;
  var positionHoldSubmittedAt:Null<Int64> = null;
  final plan:Null<ServoPlan>;
  var pendingEvents:Array<ProcessTimedEvent> = [];
  var controller:Null<(Array<Float>, Float, Float) -> Twist6> = null;

  /**
   * `controlPeriod` is the interval `update` is meant to run at (the robot's
   * control period). The runtime applies a velocity target at once, so each
   * update may change a joint's velocity by at most a·controlPeriod even if
   * updates were missed: a stalled host ramps back up instead of jumping.
   * `restVelocity`: below this joint speed (rad/s or m/s) a braking arm counts
   * as at rest.
   */
  public function new(public final robot:Robot,
      public final manipulator:Manipulator,
      final controlPeriod:Float = 0.01,
      damping:Float = 1e-3,
      final restVelocity:Float = 1e-4,
      ?plans:ServoPlanOptions,
      angularLength:Float = 1.0) {
    if (robot == null || manipulator == null) throw "Servo session requires a robot and a manipulator";
    if (!(controlPeriod > 0.0) || !Math.isFinite(controlPeriod)) throw "Servo control period must be positive";
    planCheck = PlanCheck(manipulator.robot, [for (joint in manipulator.robot.joints) joint.id]);
    servo = ManipulatorServo(manipulator, damping, angularLength);
    indices = manipulator.jointIndices();
    commanded = [for (_ in indices) 0.0];
    if (plans != null && !robot.capabilities().execution.plans) throw "Servo plans need a robot that executes plans";
    plan = plans == null ? null : ServoPlan(plans, manipulator, robot.snapshot().positions.length);
  }

  /** The robot's clock now: the latest snapshot's source timestamp. */
  public function nowNs():Int64 return robot.snapshot().sourceTimestampNs;

  /**
   * Accepts a tool twist to follow until `deadlineNs` (robot clock), or names
   * why not. A newer command replaces the current one at once.
   */
  public function command(value:Twist6, sequence:Int, deadlineNs:Int64):Null<CommandRejection> {
    if (value == null) return NotFinite;
    final values = value.toArray();
    for (component in values) {
      if (!Math.isFinite(component)) return NotFinite;
    }
    if (sequence <= lastSequence) return Stale;
    if (deadlineNs <= nowNs()) return Expired;
    lastSequence = sequence;
    this.deadlineNs = deadlineNs;
    twist = values;
    controller = null;
    live = true;
    positionHoldSubmittedAt = null;
    return null;
  }

  /** Evaluate feedback at the state where its command will execute. The
   * callback receives arm positions, seconds ahead of the current snapshot,
   * and the control period. Streamed chunks each receive their own state. */
  public function follow(value:(Array<Float>, Float, Float) -> Twist6, sequence:Int,
      deadlineNs:Int64):Null<CommandRejection> {
    if (value == null) return NotFinite;
    final rejected = command(Twist6(0, 0, 0, 0, 0, 0), sequence, deadlineNs);
    if (rejected == null) controller = value;
    return rejected;
  }

  /** Drops the live command: the arm brakes to rest from the next tick. */
  public function stop():Void {
    live = false;
    controller = null;
    twist = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    pendingEvents = [];
  }

  /** Schedule generic outputs on the next accepted motion chunk. Times are
   * relative to that chunk. Stop/expiry discards outputs not yet submitted. */
  public function queueEvents(events:Array<ProcessTimedEvent>):Void {
    if (plan == null || !live || nowNs() >= deadlineNs) throw "Servo events require a live plan-stream command";
    if (events == null || pendingEvents.length + events.length > 256) throw "Invalid servo event batch";
    final periodNs = (controlPeriod * 1e9).round().toInt64();
    for (event in events) {
      if (event == null || event.timeNs < 0 || event.timeNs >= periodNs)
        throw "Servo events must lie within the next control period";
    }
    for (event in events) {
      var index = pendingEvents.length;
      while (index > 0 && pendingEvents[index - 1].timeNs > event.timeNs) index--;
      pendingEvents.insert(index, event);
    }
  }

  /** True while a command is being followed (not expired, not stopped). */
  public function following():Bool return live;

  /** One tick: read the robot, step towards the live twist (or brake) and submit joint velocities. */
  public function update():ServoTick {
    if (clearance != null && plan == null) throw "Servo clearance requires plan streaming";
    final snapshot = robot.snapshot();
    final now = snapshot.sourceTimestampNs;
    if (live && now >= deadlineNs) stop();
    if (plan != null) return updatePlan(snapshot);
    final elapsed = lastNs == null ? 0.0 : Int64.toInt(now - lastNs) * 1e-9;
    // Missed updates do not license a bigger velocity change: the runtime applies targets at once.
    final dt = Math.min(elapsed, controlPeriod);
    lastNs = now;
    final q = [for (index in indices) snapshot.positions.get(index)];
    if (!(dt > 0.0)) {
      // First tick (or no time passed): hold what was commanded.
      return ServoTick(commanded.copy(), !live, !live && !velocityControlActive && isAtRest(commanded), null);
    }
    var requested = Twist6(twist[0], twist[1], twist[2], twist[3], twist[4], twist[5]);
    final controlled = controller;
    if (live && controlled != null) requested = controlled(q.copy(), 0, dt);
    final step = servo.step(q, requested, dt, {previousVelocity: commanded});
    commanded = step.velocity.copy();
    // Joint targets are sticky in the runtime: when braking, a speed below the rest threshold becomes an
    // exact zero, or the last tiny command would keep the arm creeping.
    if (!live) {
      for (i in 0...commanded.length) {
        if (Math.abs(commanded[i]) <= restVelocity) commanded[i] = 0.0;
      }
    }
    final atRest = !live && isAtRest(commanded);
    if (atRest && velocityControlActive) {
      final holdSubmittedAt = positionHoldSubmittedAt;
      if (holdSubmittedAt != null) {
        if (now > holdSubmittedAt && measuredAtRest(snapshot)) {
          velocityControlActive = false;
          positionHoldSubmittedAt = null;
          return ServoTick(commanded.copy(), true, true, step);
        }
        return ServoTick(commanded.copy(), true, false, step);
      }
      if (!measuredAtRest(snapshot)) {
        if (hasSubmittedTarget && lastSubmittedAtRest) return ServoTick(commanded.copy(), true, false, step);
        final zeroTargets = [for (index in 0...indices.length) JointTarget.velocity(indices[index], 0.0)];
        robot.submit(RobotCommand.JointTargets(zeroTargets, null));
        hasSubmittedTarget = true;
        lastSubmittedAtRest = true;
        return ServoTick(commanded.copy(), true, false, step);
      }
      final positionTargets = [for (index in 0...indices.length) JointTarget.position(indices[index],
        snapshot.positions.get(indices[index]))];
      robot.submit(RobotCommand.JointTargets(positionTargets, null));
      positionHoldSubmittedAt = now;
      return ServoTick(commanded.copy(), true, false, step);
    }
    if (atRest) return ServoTick(commanded.copy(), true, true, step);
    final targets = [for (i in 0...indices.length) JointTarget.velocity(indices[i], commanded[i])];
    // The runtime enforces the deadline if this host stalls; a brake in progress gets a short keepalive.
    final expiry:Null<Int64> = if (live) deadlineNs else if (isAtRest(commanded)) null else now
      + Int64.fromFloat(2.0 * controlPeriod * 1e9);
    robot.submit(RobotCommand.JointTargets(targets, expiry));
    hasSubmittedTarget = true;
    lastSubmittedAtRest = isAtRest(commanded);
    velocityControlActive = true;
    return ServoTick(commanded.copy(), !live, false, step);
  }

  function updatePlan(snapshot:materia.robot.core.RobotSnapshot):ServoTick {
    final plan = this.plan;
    if (plan == null) throw "Servo session has no active plan";
    final active = snapshot.trajectoryActive;
    // The stream drained: it ended at rest, or ran dry and the robot braked it.
    if (plan.streaming && !active) plan.clear();
    if (!plan.streaming) {
      if (!live || active) {
        commanded = [for (_ in indices) 0.0];
        return ServoTick(commanded.copy(), !live, !live && !active, null);
      }
      // Start where the robot holds its joints, which is where it anchors a new plan.
      plan.begin([for (j in 0...snapshot.setpointPositions.length) snapshot.setpointPositions.get(j)]);
    }
    if (plan.endedAtRest) return ServoTick(commanded.copy(), !live, false, null);
    final periodNs = (controlPeriod * 1e9).round().toInt64();
    final leadNs = Int64.fromFloat(plan.options.leadSeconds * 1e9);
    final executed = active ? snapshot.trajectoryTimeNs : Int64.ofInt(0);
    var step:Null<ServoStep> = null;
    // One chunk per period; a few more catch up after a late update.
    var chunks = 0;
    while (chunks < 4 && !plan.endedAtRest && (!plan.streaming || plan.endNs - executed < leadNs)) {
      var requested = Twist6(twist[0], twist[1], twist[2], twist[3], twist[4], twist[5]);
      final controlled = controller;
      if (live && controlled != null) {
        requested = controlled(plan.armPosition(),
          Math.max(0.0, Int64.toFloat(plan.endNs - executed) * 1e-9), controlPeriod);
      }
      final armV = plan.armVelocity();
      step = servo.step(plan.armPosition(),
        requested,
        controlPeriod,
        {
          velocityLimits: plan.velocityLimits,
          previousVelocity: armV,
          accelerationLimits: plan.accelerationLimits,
          ramped: true
        });
      final velocity = step.velocity.copy();
      var endsAtRest = !live;
      if (!live) {
        for (i in 0...velocity.length) {
          // The rest threshold does not permit a larger acceleration jump. Keep
          // a tiny remainder for another chunk when zero is not yet reachable.
          if (Math.abs(velocity[i]) <= restVelocity
            && Math.abs(armV[i]) <= plan.accelerationLimits[i] * controlPeriod) {
            velocity[i] = 0.0;
          }
          if (velocity[i] != 0.0) endsAtRest = false;
        }
      }
      final submission = plan.chunk(velocity, periodNs, endsAtRest, pendingEvents);
      final clear = clearance;
      if (clear != null) {
        ServoChunkClearance.check(clear, submission, indices, controlPeriod, clearanceContact,
          plan.accelerationLimits, clearanceContactAt);
      }
      final check = planCheck;
      if (check != null && check.checks()) {
        final result =
          check.checkSegments(materia.motion
          .robot.TrajectoryStream.ArrayStreamSegments([for (segment in submission.segments)
          {
            timeFromStartNs: segment.timeFromStartNs, durationNs: segment.durationNs, coefficients: segment.coefficients
          }]));
        planChecks.add(result);
        if (check.options.rejects && result.diagnostics.length
          > 0) {
          throw 'plan check: ${[for (diagnostic in result.diagnostics) diagnostic.describe()].join("; ")}';
        }
      }
      try robot.submit(RobotCommand.ExecutionPlan(submission)) catch (error:RobotRuntimeError) {
        // The queue moved on underneath (it ran dry): start a new stream next update.
        if (error.status != RobotKitRuntimeConstants.RK_ERROR_INVALID_STATE) throw error;
        plan.clear();
        break;
      }
      plan.accept(submission);
      pendingEvents = [];
      commanded = velocity;
      chunks++;
    }
    return ServoTick(commanded.copy(), !live, false, step);
  }

  /** Measured rest uses this session's declared per-joint speed threshold. */
  public function isMeasuredAtRest():Bool return measuredAtRest(robot.snapshot());

  public function dispose():Void servo.dispose();

  function isAtRest(velocity:Array<Float>):Bool {
    for (value in velocity) {
      if (Math.abs(value) > restVelocity) return false;
    }
    return true;
  }

  function measuredAtRest(snapshot:materia.robot.core.RobotSnapshot):Bool {
    for (index in indices) {
      if (Math.abs(snapshot.velocities.get(index)) > restVelocity) return false;
    }
    return true;
  }
}
