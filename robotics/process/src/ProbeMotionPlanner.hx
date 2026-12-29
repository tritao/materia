package materia.process;

import materia.motion.MotionOptions;
import materia.motion.kinematics.Twist6;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.CompiledProgram;
import materia.motion.robot.ProgramCompiler;
import materia.process.ProbeMotionError;
import materia.process.ProbeMotionError.ProbeMotionErrors;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.ClearanceWorld;
import materia.robot.manipulation.JointRoute;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.JointType;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** A complete checked air move; its end state comes from the compiled trajectory. */
class CheckedProbeMove {
  public final endJoints:Array<Float>;
  public function new(public final program:MotionProgram, endJoints:Array<Float>) {
    this.endJoints = endJoints.copy();
  }
}

/** Contact probing's approach/refinement/retreat checks, without weld deposition semantics. */
class ProbeMotionPlanner {
  static inline final CORRIDOR_STEP = 0.001;
  static inline final MIN_CORRIDOR_STEP = 0.000125;
  public final clearance:Null<ClearanceWorld>;
  public final wire:Null<ProbeWire>;
  public final airPoseReserve:Float;
  public final inverse:materia.motion.kinematics.KinematicsSolver;
  final interval:Float;
  final jointStep:Float;

  public function new(public final arm:Manipulator, public final compiler:ProgramCompiler, ?clearance:ClearanceWorld,
      ?wire:ProbeWire) {
    if (arm == null
      || compiler == null || compiler.solver.jointCount() != arm.group.count() || (wire != null && (wire.arm != arm
      || clearance == null))) {
      throw "Probe motion planning needs matching arm kinematics and compiler";
    }
    this.clearance = clearance;
    // Sensor-corridor witnesses use the same compiled geometric backend as
    // Cartesian path candidates; unsupported chains retain explicit numeric IK.
    final family = materia.motion.robot.BranchIk.of(arm, compiler.ikTolerance);
    inverse = (family is materia.motion.robot.EaikAnalyticIk)
      ? materia.motion.robot.EaikKinematics(arm) : compiler.solver;
    this.wire = wire;
    final zero = [for (_ in 0...arm.group.count()) 0.0];
    airPoseReserve = compiler.ikTolerance.position + (wire == null ? 0.0 : wire.extentFrom(zero,
      arm.tcpPose(zero).translation()) * compiler.ikTolerance.orientation);
    var period = Math.POSITIVE_INFINITY;
    var smallest = Math.POSITIVE_INFINITY;
    for (joint in 0...arm.group.count()) {
      final step = arm.robot.joints[arm.jointIndices()[joint]].type == JointType.Prismatic ? 0.001 : 0.02;
      period = Math.min(period, step / compiler.maxVelocity[joint]);
      smallest = Math.min(smallest, step);
    }
    interval = period;
    jointStep = smallest;
  }

  public function violation(q:Array<Float>, contact:Bool = false):Null<ClearanceViolation> {
    return clearance?.violation(q, contact);
  }

  function sweep(from:Array<Float>, to:Array<Float>, contact:Bool):Null<ClearanceViolation> {
    return clearance?.sweep(from, to, contact, jointStep);
  }

  /** Check actual time-law samples and their short swept edges, not just the requested endpoints. */
  function inspect(program:MotionProgram, start:Array<Float>, contact:Bool):Array<Float> {
    final compiled:CompiledProgram = compiler.compile(program, start, Int64.ofInt(1));
    defer compiled.dispose();
    var last = start.copy();
    if (violation(last, contact) != null) throw "Probe motion starts in collision";
    for (block in compiled.blocks) {
      for (trajectory in block.plans) {
        final samples = Math.max(1.0, Math.ceil(trajectory.durationSeconds / interval)).toInt();
        for (sample in 0...samples + 1) {
          final q = trajectory.evaluate(trajectory.durationSeconds * sample / samples).positions;
          final hit = sweep(last, q, contact);
          if (hit
            != null) {
            throw 'Probe motion collision: ${hit.a} against ${hit.b}, ${hit.distance} m < ${hit.required} m';
          }
          last = q.copy();
        }
      }
    }
    return last;
  }

  function edge(from:Array<Float>, to:Array<Float>):Bool {
    var moving = false;
    for (joint in 0...from.length) {
      if (Math.abs(from[joint] - to[joint]) > 1e-12) moving = true;
    }
    if (!moving) return violation(from) == null;
    if (sweep(from, to, false) != null) return false;
    try {
      inspect(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(to), MotionOptions(), Blend.ExactStop)]),
        from,
        false);
      return true;
    } catch (_:Exception) return false;
  }

  /** Canonicalize only representation-sized joint-limit overshoots, for observed starts and IK goals. */
  function boundedConfiguration(q:Array<Float>, label:String):Array<Float> {
    if (q == null) throw '$label joint configuration is missing';
    if (q.length
      != arm.group.count()) {
      throw '$label joint configuration has ${q.length} values; expected ${arm.group.count()}';
    }
    final result = q.copy();
    for (joint in 0...result.length) {
      final limits = arm.group.limitsOf(joint);
      final name = arm.robot.joints[arm.jointIndices()[joint]].id;
      if (!Math.isFinite(limits.lower) || !Math.isFinite(limits.upper) || !(limits.upper
        > limits.lower)) {
        throw '$label joint $name has no finite route bounds [${limits.lower}, ${limits.upper}]';
      }
      if (!Math.isFinite(result[joint])) throw '$label joint $name=${result[joint]} is not finite';
      final roundoff = 1e-12 * Math.max(1.0, Math.max(Math.abs(limits.lower), Math.abs(limits.upper)));
      if (result[joint] < limits.lower) {
        if (limits.lower - result[joint]
          > roundoff) {
          throw '$label joint $name=${result[joint]} is outside [${limits.lower}, ${limits.upper}]';
        }
        result[joint] = limits.lower;
      } else if (result[joint] > limits.upper) {
        if (result[joint] - limits.upper
          > roundoff) {
          throw '$label joint $name=${result[joint]} is outside [${limits.lower}, ${limits.upper}]';
        }
        result[joint] = limits.upper;
      }
    }
    return result;
  }

  function boundedGoal(q:Array<Float>):Array<Float> return boundedConfiguration(q, "IK goal");

  /** Bounded joint-space detours reach the requested prepared search pose on a proved IK branch. */
  public function tryApproach(target:Transform3, start:Array<Float>,
      proposals:Int = 1024):Result<CheckedProbeMove, ProbeMotionError> {
    if (target == null || start == null || start.length != arm.group.count() || proposals < 1)
      return Err(InvalidInput("Probe approach needs a target, joint start and positive search budget"));
    try {
      return Ok(approachCandidates(goalsFor(target, start), start, proposals));
    } catch (error:Exception) {
      return Err(classify(error.message));
    }
  }

  public function approach(target:Transform3, start:Array<Float>,
      proposals:Int = 1024):CheckedProbeMove return switch tryApproach(target, start, proposals) {
        case Ok(move): move;
        case Err(error): throw ProbeMotionErrors.format(error);
      };

  /** Prove continuation from observed joints before requesting any globally discovered branch. */
  public function tryObservedApproach(target:Transform3,
      start:Array<Float>):Result<CheckedProbeMove, ProbeMotionError> {
    if (start == null || start.length != arm.group.count())
      return Err(InvalidInput("Observed probe approach needs a target and matching joint start"));
    final goal = inverse.solvePose(target, start, compiler.ikTolerance);
    if (goal == null) return Err(NoIkSolution("Probe approach has no checked observed IK configuration"));
    return tryObservedApproachJoints(goal, start);
  }

  public function observedApproach(target:Transform3,
      start:Array<Float>):CheckedProbeMove return switch tryObservedApproach(target, start) {
        case Ok(move): move;
        case Err(error): throw ProbeMotionErrors.format(error);
      };

  /** Prove an observed-branch solution without repeating IK or discovering a detour. */
  public function tryObservedApproachJoints(goal:Array<Float>,
      start:Array<Float>):Result<CheckedProbeMove, ProbeMotionError> {
    if (goal == null || start == null || goal.length != arm.group.count() || start.length != goal.length)
      return Err(InvalidInput("Observed probe joint approach needs matching configurations"));
    try {
      return Ok(observedApproachJoints(goal, start));
    } catch (error:Exception) {
      return Err(classify(error.message));
    }
  }

  public function observedApproachJoints(goal:Array<Float>, start:Array<Float>):CheckedProbeMove {
    if (goal == null || start == null || goal.length != arm.group.count()
      || start.length != goal.length) {
      throw "Observed probe joint approach needs matching configurations";
    }
    var boundedStart:Array<Float>;
    try boundedStart = boundedConfiguration(start, "start") catch (error:Exception) throw 'Probe approach $error';
    final bounded = boundedGoal(goal);
    final program = MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(bounded),
      MotionOptions(),
      Blend.ExactStop)]);
    final hit = sweep(boundedStart, bounded, false);
    if (hit
      != null) {
      throw 'Probe approach has no checked observed IK configuration: ${hit.a} against ${hit.b}, clearance ${hit.distance} m (required ${hit.required} m)';
    }
    try return CheckedProbeMove(program, inspect(program, boundedStart,
      false)) catch (error:Exception)
      throw 'Probe approach has no checked observed IK configuration: ${error}';
  }

  function goalsFor(target:Transform3, start:Array<Float>):Array<Array<Float>> {
    final goals = inverse.sampleCandidates(target, 12, compiler.ikTolerance);
    final continued = inverse.solvePose(target, start, compiler.ikTolerance);
    if (continued != null) goals.push(continued);
    function cost(q:Array<Float>):Float {
      var result = 0.0;
      for (i in 0...q.length) result += Math.pow((q[i] - start[i]) / compiler.maxVelocity[i], 2);
      return result;
    }
    goals.sort((a, b) -> std.Comparison.compare(cost(a), cost(b)));
    return goals;
  }

  static function classify(message:String):ProbeMotionError {
    if (message.contains("collision") || message.contains("blocked") || message.contains("clearance"))
      return Collision(message);
    if (message.contains("IK")) return NoIkSolution(message);
    return PlanningFailed(message);
  }

  /** Preserve the configuration whose bounded sensing corridor was checked during preparation. */
  public function tryApproachJoints(goal:Array<Float>, start:Array<Float>,
      proposals:Int = 1024):Result<CheckedProbeMove, ProbeMotionError> {
    if (goal == null || start == null || goal.length != arm.group.count() || start.length != goal.length
      || proposals < 1) {
      return Err(InvalidInput("Probe joint approach needs matching configurations and a positive search budget"));
    }
    try {
      return Ok(approachCandidates([goal.copy()], start, proposals));
    } catch (error:Exception) {
      return Err(classify(error.message));
    }
  }

  public function approachJoints(goal:Array<Float>, start:Array<Float>,
      proposals:Int = 1024):CheckedProbeMove return switch tryApproachJoints(goal, start, proposals) {
        case Ok(move): move;
        case Err(error): throw ProbeMotionErrors.format(error);
      };

  function approachCandidates(goals:Array<Array<Float>>, start:Array<Float>, proposals:Int):CheckedProbeMove {
    final lower = [for (i in 0...arm.group.count()) arm.group.limitsOf(i).lower];
    final upper = [for (i in 0...arm.group.count()) arm.group.limitsOf(i).upper];
    var boundedStart:Array<Float>;
    try boundedStart = boundedConfiguration(start, "start") catch (error:Exception) throw 'Probe approach $error';
    final initialHit = violation(boundedStart);
    if (initialHit
      != null) {
      throw 'Probe approach start is blocked: ${initialHit.a} against ${initialHit.b}, clearance ${initialHit.distance} m (required ${initialHit.required} m)';
    }
    final reasons:Array<String> = [];
    for (goal in goals) {
      try {
        final bounded = boundedGoal(goal);
        final goalHit = violation(bounded);
        if (goalHit
          != null) {
          throw 'Probe approach goal is blocked: ${goalHit.a} against ${goalHit.b}, clearance ${goalHit.distance} m (required ${goalHit.required} m)';
        }
        // Most touch probes have a clear exact-stop joint path. Prove that path
        // once before searching detours, and keep the full corridor/clearance
        // inspection as the acceptance check.
        final direct = MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(bounded),
          MotionOptions(),
          Blend.ExactStop)]);
        var directFailed = false;
        try return CheckedProbeMove(direct,
          inspect(direct, boundedStart, false)) catch (_:Exception) directFailed = true;
        final directStart = boundedStart.copy();
        final directGoal = bounded.copy();
        final skipDirectEdge = directFailed;
        function sameConfiguration(a:Array<Float>, b:Array<Float>):Bool {
          if (a.length != b.length) return false;
          for (index in 0...a.length) {
            if (Math.abs(a[index] - b[index]) > 1e-12) return false;
          }
          return true;
        }
        final route = JointRoute.plan(directStart,
          directGoal,
          lower,
          upper,
          (from, to) -> (skipDirectEdge && sameConfiguration(from,
          directStart) && sameConfiguration(to, directGoal)) ? false : edge(from,
          to),
          proposals);
        final ops:Array<MotionOp> = [for (i in 1...route.length) MotionOp.MoveJ(MoveTarget.JointTarget(route[i]),
          MotionOptions(),
          Blend.ExactStop)];
        final program = MotionProgram(ops);
        final end = inspect(program, boundedStart, false);
        return CheckedProbeMove(program, end);
      } catch (error:Exception) reasons.push('$error');
    }
    throw goals.length == 0 ? "Probe approach has no reachable IK configuration"
      : 'Probe approach exhausted its checked candidates: ${reasons.join("; ")}';
  }

  /** Continue from the actual checked joint goal through the whole bounded search ray. */
  public function corridorReachable(start:Array<Float>, direction:Vec3, distance:Float):Bool {
    if (start == null || start.length != arm.group.count()
      || direction == null || Math.abs(direction.norm() - 1) > 1e-8 || !Math.isFinite(distance)
      || !(distance > 0)) {
      throw "Probe corridor needs observed joints, a unit direction and finite distance";
    }
    return continuationCorridor(start, direction, distance) != null;
  }

  /** Prove the arm and unconsumed wire stay clear along a checked sensing ray to its contact plane. */
  public function sensingCorridorViolation(start:Array<Float>,
      direction:Vec3, distance:Float):Null<ClearanceViolation> {
    if (start == null || start.length != arm.group.count()
      || direction == null || Math.abs(direction.norm() - 1) > 1e-8 || !Math.isFinite(distance)
      || !(distance > 0)) {
      throw "Probe sensing clearance needs observed joints, a unit direction and finite travel";
    }
    final samples = continuationCorridor(start, direction, distance);
    if (samples == null) throw "Probe sensing clearance leaves the executed IK branch";
    var previous = samples[0];
    final initial = violation(previous, true);
    if (initial != null) return initial;
    for (index in 1...samples.length) {
      final next = samples[index];
      final hit = sweep(previous, next, true);
      if (hit != null) return hit;
      previous = next;
    }
    return null;
  }

  /** Continue locally along a bounded Cartesian ray, refining only where the current IK branch needs it. */
  function continuationCorridor(start:Array<Float>, direction:Vec3, distance:Float):Null<Array<Array<Float>>> {
    final from = arm.tcpPose(start);
    var q = start.copy();
    var traveled = 0.0;
    final analytic:Null<materia.motion.robot.EaikKinematics> = inverse as? materia.motion.robot.EaikKinematics;
    var configuration:Null<materia.motion.kinematics.SixAxisConfiguration> = null;
    function closest(target:Transform3, seed:Array<Float>):Null<Array<Float>> {
      final analyticSolver = analytic;
      if (analyticSolver == null) return inverse.solvePose(target, seed, compiler.ikTolerance);
      var best:Null<materia.motion.robot.AnalyticIk.AnalyticBranch> = null;
      var bestCost = Math.POSITIVE_INFINITY;
      final currentConfig = configuration;
      for (branch in analyticSolver.branches(target, seed)) {
        if (currentConfig != null && !currentConfig.accepts(branch.configuration)) continue;
        var cost = 0.0;
        for (joint in 0...seed.length) cost += Math.pow(branch.q[joint] - seed[joint], 2);
        if (cost < bestCost) {
          best = branch;
          bestCost = cost;
        }
      }
      if (best == null) return null;
      if (configuration == null) {
        final labelled = best.configuration;
        if (labelled == null) return null;
        configuration = materia.motion.kinematics.SixAxisConfiguration(labelled.shoulder,
          labelled.elbow, labelled.wrist);
      }
      return best.q.copy();
    }
    // A sensor corridor continues one geometric configuration. Reaching the
    // same pose on another branch is not evidence that the servo can get there.
    if (analytic != null && closest(from, start) == null) return null;
    var step = Math.min(CORRIDOR_STEP, distance);
    var attempts = 0;
    final maxAttempts = Math.ceil(distance / MIN_CORRIDOR_STEP) * 4 + 4;
    final samples:Array<Array<Float>> = [q.copy()];
    while (traveled < distance) {
      if (++attempts > maxAttempts) return null;
      final remaining = distance - traveled;
      final advance = Math.min(step, remaining);
      final nextDistance = advance >= remaining ? distance : traveled + advance;
      final at = from.translation().add(direction.scale(nextDistance));
      var next = closest(Transform3.from(at, from.rotation()), q);
      if (next != null) {
        final candidate = next;
        for (joint in 0...q.length) {
          if (Math.abs(candidate[joint] - q[joint]) > compiler.perJointMaxJump[joint]) {
            next = null;
            break;
          }
        }
      }
      if (next == null) {
        if (advance <= MIN_CORRIDOR_STEP) return null;
        step = advance * 0.5;
        continue;
      }
      traveled = nextDistance;
      q = next;
      samples.push(q.copy());
      step = Math.min(CORRIDOR_STEP, distance - traveled);
    }
    return samples;
  }

  /** Bound wire travel during sensor age, a missed command deadline and joint braking using CAD lever lengths. */
  public function sensingSpeed(start:Array<Float>,
      direction:Vec3,
      distance:Float,
      requested:Float,
      contactOffset:Float,
      reactionSeconds:Float = 0.04):Float {
    if (start == null || start.length != arm.group.count() || direction == null || Math.abs(direction.norm() - 1) > 1e-8
      || !Math.isFinite(distance) || !(distance > 0) || !Math.isFinite(requested)
      || !(requested > 0) || !Math.isFinite(contactOffset) || contactOffset < 0 || !Math.isFinite(reactionSeconds)
      || reactionSeconds < 0) {
      throw "Probe speed needs a bounded ray, requested speed, calibration and deadline";
    }
    if (contactOffset == 0) {
      if (wire != null) throw "Wire sensing needs a positive calibrated stopping stand-off";
      return requested;
    }
    // The cut wire is described exactly, so only the IK tolerance is reserved.
    final reserve = compiler.ikTolerance.position;
    final budget = contactOffset - reserve;
    if (!(budget > 0)) throw "Probe calibration leaves no wire stopping reserve";
    final indices = arm.jointIndices();
    final zero = [for (_ in indices) 0.0];
    final children = [for (index in indices) arm.robot.joints[index].child.id];
    final poses = arm.linkPoses(zero, children);
    final origins = [for (i in 0
      ...indices.length) poses[i].transformPointVec(Vec3.fromArray(arm.robot.joints[indices[i]].childFramePosition))];
    final last = origins.length - 1;
    var distal = wire?.extentFrom(zero,
      origins[last]) ?? arm.tcpPose(zero).translation().sub(origins[last]).norm();
    final levers = [for (_ in indices) 0.0];
    for (i in 0...indices.length) {
      final joint = indices.length - 1 - i;
      if (joint < last) distal += origins[joint + 1].sub(origins[joint]).norm();
      levers[joint] = arm.robot.joints[indices[joint]].type == JointType.Prismatic ? 1.0 : distal;
      if (arm.robot.joints[indices[joint]].type == JointType.Prismatic && joint > 0) {
        final travel = arm.group.limitsOf(joint);
        if (!Math.isFinite(travel.lower) || !Math.isFinite(travel.upper)
          || !(travel.lower < travel.upper)) {
          throw "Probe stopping reserve needs bounded distal prismatic travel";
        }
        distal += Math.max(Math.abs(travel.lower), Math.abs(travel.upper));
      }
    }
    final samples = continuationCorridor(start, direction, distance);
    if (samples
      == null) {
      throw 'Probe speed corridor leaves the executed IK branch at ${MIN_CORRIDOR_STEP * 1000} mm minimum continuation step';
    }
    var speed = requested;
    for (q in samples) {
      final rates = compiler.solver.solveDifferential(q, Twist6(direction.x, direction.y, direction.z, 0, 0, 0));
      if (rates == null) throw "Probe sensing ray has no finite differential motion";
      var hold = 0.0;
      var brake = 0.0;
      for (joint in 0...indices.length) {
        final rate = rates[joint];
        if (!Math.isFinite(rate)) throw "Probe sensing ray has no finite differential motion";
        var acceleration = compiler.maxAcceleration[joint];
        final bound = arm.group.limitsOf(joint).maxAcceleration;
        if (bound != null && Math.isFinite(bound) && bound > 0) acceleration = Math.min(acceleration, bound);
        hold += levers[joint] * Math.abs(rate) * reactionSeconds;
        brake += levers[joint] * rate * rate / (2 * acceleration);
      }
      // Rationalized positive quadratic root avoids cancellation at low braking distances.
      final allowed = if (brake
        > 0) 2 * budget / (hold + Math.sqrt(hold * hold + 4 * brake * budget)) else if (hold > 0) budget / hold
        else requested;
      speed = Math.min(speed, allowed);
    }
    if (!Math.isFinite(speed) || !(speed > 0)) throw "Probe sensing ray has no positive safe speed";
    return speed;
  }

  /** Reject an obstructed predicted per-joint deadline brake from the current measured motion. */
  public function stoppingClear(start:Array<Float>,
      velocity:Array<Float>, keepaliveSeconds:Float):Bool return stoppingViolation(start,
    velocity,
    keepaliveSeconds) == null;

  /** Preserve the named body or joint-bound finding when the deadline-brake proof fails. */
  public function stoppingViolation(start:Array<Float>,
      velocity:Array<Float>, keepaliveSeconds:Float):Null<ClearanceViolation> {
    if (start == null || velocity == null
      || start.length != arm.group.count() || velocity.length != start.length || !Math.isFinite(keepaliveSeconds)
      || keepaliveSeconds < 0) {
      throw "Probe stopping check needs joint observations and a finite nonnegative keepalive";
    }
    final accelerations:Array<Float> = [];
    var horizon = keepaliveSeconds;
    for (joint in 0...start.length) {
      if (!Math.isFinite(start[joint])
        || !Math.isFinite(velocity[joint])) {
        throw "Probe stopping observations must be finite";
      }
      var acceleration = compiler.maxAcceleration[joint];
      final bound = arm.group.limitsOf(joint).maxAcceleration;
      if (bound != null && Math.isFinite(bound) && bound > 0) acceleration = Math.min(acceleration, bound);
      accelerations.push(acceleration);
      horizon = Math.max(horizon, keepaliveSeconds + Math.abs(velocity[joint]) / acceleration);
    }
    var maximumRate = 0.0;
    for (rate in velocity) maximumRate = Math.max(maximumRate, Math.abs(rate));
    // The braking path is monotone in each joint. Pick time samples so no
    // observed joint can travel farther than the clearance sweep's spatial
    // step, including when a measured rate exceeds its nominal limit. Testing
    // each sample once is equivalent to sweeping every adjacent pair, whose
    // only samples would be those same endpoints.
    final samplePeriod = maximumRate > 0 ? Math.min(interval, jointStep / maximumRate) : interval;
    final samples = Math.max(1.0, Math.ceil(horizon / samplePeriod)).toInt();
    for (sample in 0...samples + 1) {
      final time = horizon * sample / samples;
      final hold = Math.min(time, keepaliveSeconds);
      final q:Array<Float> = [];
      for (joint in 0...start.length) {
        final v = velocity[joint];
        final acceleration = accelerations[joint];
        final braking = Math.min(Math.max(0.0, time - keepaliveSeconds), Math.abs(v) / acceleration);
        final direction = v < 0 ? -1.0 : 1.0;
        final end = start[joint] + v * (hold + braking) - direction * 0.5 * acceleration * braking * braking;
        final limits = arm.group.limitsOf(joint);
        final roundoff = 1e-12 * Math.max(1.0, Math.max(Math.abs(limits.lower), Math.abs(limits.upper)));
        if (limits.lower < limits.upper && (end < limits.lower - roundoff || end > limits.upper + roundoff)) {
          return {
            a: arm.robot.joints[arm.jointIndices()[joint]].id,
            b: "joint travel bound",
            distance: Math.min(end - limits.lower, limits.upper - end),
            required: 0.0
          };
        }
        q.push(end);
      }
      final hit = violation(q, true);
      if (hit != null) return hit;
    }
    return null;
  }

  /** Withdraw without rotating near contact, then restore the original proved air configuration. */
  public function tryRetreat(target:Transform3, start:Array<Float>, speed:Float,
      goal:Array<Float>):Result<CheckedProbeMove, ProbeMotionError> {
    if (target == null || goal == null || goal.length != arm.group.count())
      return Err(InvalidInput("Probe retreat needs its checked air goal"));
    try {
      return Ok(retreat(target, start, speed, goal));
    } catch (error:Exception) {
      return Err(classify(error.message));
    }
  }

  public function retreat(target:Transform3, start:Array<Float>, speed:Float, goal:Array<Float>):CheckedProbeMove {
    if (target == null
      || goal == null || goal.length != arm.group.count()) {
      throw "Probe retreat needs its checked air goal";
    }
    var withdrawn:CheckedProbeMove;
    try {
      withdrawn = line(Transform3.from(target.translation(), arm.tcpPose(start).rotation()), start, speed, true);
    } catch (axialError:Exception) {
      // Servo contact can leave a measured pose from which Cartesian IK is marginal even though
      // the proved air joint goal remains reachable. A direct joint return is accepted only after
      // the complete trajectory is compiled and swept with the calibrated contact allowance.
      final program = MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal.copy()),
        MotionOptions(),
        Blend.ExactStop)]);
      try {
        final checked = CheckedProbeMove(program, inspect(program, start, true));
        final hit = violation(checked.endJoints);
        if (hit
          != null) {
          throw 'Probe joint retreat ends blocked: ${hit.a} against ${hit.b}, ${hit.distance} m < ${hit.required} m';
        }
        return checked;
      } catch (jointError:Exception) {
        throw 'Probe retreat cannot compile its axial withdrawal (${axialError}) or checked joint return (${jointError})';
      }
    }
    var correction = false;
    for (joint in 0...goal.length) {
      if (Math.abs(withdrawn.endJoints[joint] - goal[joint]) > 1e-8) correction = true;
    }
    var checked = withdrawn;
    if (correction) {
      final program = MotionProgram(withdrawn.program.ops.concat([MotionOp.MoveJ(MoveTarget.JointTarget(goal.copy()),
        MotionOptions(),
        Blend.ExactStop)]));
      checked = CheckedProbeMove(program, inspect(program, start, true));
    }
    final hit = violation(checked.endJoints);
    if (hit
      != null) {
      throw 'Probe retreat cannot restore air clearance: ${hit.a} against ${hit.b}, clearance ${hit.distance} m (required ${hit.required} m)';
    }
    return checked;
  }

  /** Straight air motion leaves/refines an already measured contact, with the tool contact margin when requested. */
  public function tryLine(target:Transform3, start:Array<Float>, speed:Float,
      contact:Bool = false):Result<CheckedProbeMove, ProbeMotionError> {
    if (start == null || start.length != arm.group.count() || !Math.isFinite(speed) || !(speed > 0))
      return Err(InvalidInput("Probe line needs a target, joint start and positive finite speed"));
    try {
      final program = MotionProgram([MotionOp.MoveL(target, compiler.frameId, speed, Blend.ExactStop)]);
      return Ok(CheckedProbeMove(program, inspect(program, start, contact)));
    } catch (error:Exception) {
      return Err(classify(error.message));
    }
  }

  public function line(target:Transform3, start:Array<Float>, speed:Float,
      contact:Bool = false):CheckedProbeMove return switch tryLine(target, start, speed, contact) {
        case Ok(move): move;
        case Err(error): throw ProbeMotionErrors.format(error);
      };
}
