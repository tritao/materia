package materia.motion.robot;

import TrajectoryCore;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.RuledKinematics;
import materia.motion.path.GeometricPath;
import materia.motion.path.PoseMath;
import materia.motion.path.PosePath;
import materia.motion.path.RuledPathPrimitive;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingBackend;
import materia.motion.planner.StreamingPathTimingBackend;
import materia.motion.robot.ProgramCompiler.PendingMotion;
import materia.motion.robot.TimedMotionTransforms.TimedMotion;
import materia.motion.robot.TrajectoryClearanceProof.ClearanceEvent;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.spatial.Transform3;
import std.Int64;

/** Typed settings borrowed for synchronous certification; the stage owns none of these inputs. */
typedef PlanCertificationContext = {
  var solver:KinematicsSolver;
  var limits:ValidationLimits;
  var timing:PathTimingBackend;
  var projection:Null<CouplingProjection>;
  var motorSpace:Null<MotorSpaceConstraints>;
  var jointPathPlanner:Null<JointPathPlanner>;
  var configurationConstraint:Null<ConfigurationConstraint>;
  var controllerPeriodSeconds:Float;
  var startTolerances:StartTolerances;
  var positionTolerance:Float;
  var clearanceEvents:Array<ClearanceEvent>;
  var clearanceDepthLimit:Int;
  var planCheck:Null<PlanCheck>;
  var shapingDelay:Float;
  var shapingTail:Float;
  var shapingDeviation:Float;
  var retimingBudget:Null<RetimingErrorBudget>;
  /** Record a rejected merge even if a later certification check fails. */
  var mergeRefused:(String) -> Void;
}

private typedef ClearanceRecord = {
  status:Int,
  method:Int,
  pair:Null<materia.robot.manipulation.ClearanceViolation>,
  time:Float,
  start:Float,
  end:Float,
  ?resolutionNs:Int64
}

/** Certifies transformed motion and owns any execution plan until all checks succeed. */
class PlanCertification {
  final context:PlanCertificationContext;

  public function new(context:PlanCertificationContext) this.context = context;

  /** Borrows pending/transformed trajectories; returns the caller-owned certified plan. */
  public function certify(pending:PendingMotion,
      transforms:TimedMotion, id:Int64, mark:(String) -> Void, profiling:Bool):ExecutionPlan {
    final timedMotion = transforms.executed;
    final shaped = transforms.shaped;
    var plan:Null<ExecutionPlan> = null;
    try {
      final curve = pending.geometryCurve;
      if (curve != null
        && pending.geometryClearance
        && (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_VERIFY_CLEARANCE") #end)
        == "1") {
        final proof = curve.clearanceProof as? JointCurveClearance;
        if (proof != null) {
          proof.auditTrajectory(curve, pending.trajectory, pending.taskSampleDistances);
        }
      }
      // With changes to the cell in this op, the conservative check below replays them instead.
      final planner = context.jointPathPlanner;
      if (planner != null && (!pending.geometryClearance
        || (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_VERIFY_CLEARANCE") #end)
        == "1") && !hasClearanceEvents(pending.opIndex)) {
        // What is checked is what is executed: the shaped motion, when there is shaping.
        final failure = planner.checkMotion(timedMotion);
        if (failure
          != null) {
          throw 'compiled trajectory clearance (${failure.a}, ${failure.b}): ${failure.distance} < ${failure.required}';
        }
      }
      mark("trajectoryClearance");
      if (context.configurationConstraint != null) {
        context.configurationConstraint.checkTrajectory(timedMotion,
          context.controllerPeriodSeconds);
      }
      mark("configurationCheck");
      final planLimits = (pending.path == null
        || context.timing.boundsJerk()) ? context.limits : context.limits.withoutJerk();
      var mergedPlan:Null<ExecutionPlan> = null;
      // A merged path follows what it replaces closely but not exactly: should it break a limit anyway, it is a
      // refusal, and the path goes unmerged (`transforms.executed`: as lowered, or shaped from the pre-shape merge).
      if (transforms.merged != null) {
        try {
          mergedPlan = ExecutionPlan.create(transforms.merged,
            planLimits,
            id,
            {
              positions: pending.startQ,
              velocities: pending.startVelocity,
              accelerations: pending.startAcceleration
            },
            {
              position: context.startTolerances.position,
              velocity: context.startTolerances.velocity,
              acceleration: context.startTolerances.acceleration
            },
            pending.events);
        } catch (error:Exception) {
          context.mergeRefused('$error');
          transforms.dropMerged();
        }
      }
      final completedPlan:ExecutionPlan = mergedPlan ?? ExecutionPlan.create(timedMotion,
        planLimits,
        id,
        {
          positions: pending.startQ,
          velocities: pending.startVelocity,
          accelerations: pending.startAcceleration
        },
        {
          position: context.startTolerances.position,
          velocity: context.startTolerances.velocity,
          acceleration: context.startTolerances.acceleration
        },
        pending.events);
      if (pending.continues) completedPlan.markContinuing();
      plan = completedPlan;
      mark("executionPlanCreation");
      var taskProof:Null<JointCurveTask> = null;
      final geometryPath = pending.path;
      final geometryCurve = pending.geometryCurve;
      if (geometryPath != null
        && pending.geometryRefined && geometryCurve != null && pending.authoredPolyline == null
        && (context.timing is StreamingPathTimingBackend) && context.projection == null && context.motorSpace == null) {
        var arm:Null<materia.robot.manipulation.KinematicGroup> = null;
        if (context.solver is ManipulatorKinematics) arm = context.solver.manipulator;
        else if (context.solver is EaikKinematics) arm = context.solver.manipulator;
        if (arm != null) {
          final nativeTiming = context.timing;
          taskProof = JointCurveTask.prove(arm,
            geometryPath,
            geometryCurve,
            nativeTiming.loweringJointTolerances(geometryCurve.jointCount));
        }
      }
      mark("taskSpaceCertificate");
      final auditTask =
        (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_VERIFY_TASK") #end) == "1";
      if (geometryPath != null && (taskProof == null || auditTask)) {
        checkTaskSpace(completedPlan, geometryPath, pending, shaped, taskProof);
      }
      if (taskProof != null) {
        completedPlan.report.setTaskSpaceBound(taskProof.positionBound,
          taskProof.positionTolerance);
      }
      if (profiling && pending.path != null) {
        println("PROCESS_PATH_TASK_CERTIFICATE "
          + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
            std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(pending.opIndex))),
            std.json.JsonField("certified", std.json.JsonValue.Bool(taskProof != null)),
            std.json.JsonField("audited", std.json.JsonValue.Bool(auditTask && taskProof != null)),
            std.json.JsonField("queries",
              std.json.JsonValue.Integer(Int64.ofInt(taskProof?.queries ?? 0))),
            std.json.JsonField("positionBound",
              taskProof == null ? std.json.JsonValue.Null : std.json.JsonValue.Number(taskProof.positionBound)),
            std.json.JsonField("orientationBound",
              taskProof == null ? std.json.JsonValue.Null : std.json.JsonValue.Number(taskProof.orientationBound))
          ]))));
      }
      mark("taskSpaceCheck");
      recordClearance(completedPlan, pending, timedMotion);
      mark("clearanceReport");
      final check = context.planCheck;
      var history:Null<PlanCheckHistory> = null;
      if (check != null && check.checks()) {
        final captured = pending.retainContext == null && pending.path != null
          ? null : check.checkCaptured(completedPlan,
          pending.opIndex,
          pending.feed);
        final result = captured?.result ?? check.check(completedPlan, pending.opIndex, pending.feed);
        if (captured != null) history = captured.history;
        result.locate(pending.times, pending.opDistances());
        completedPlan.checked = result;
        if (check.options.rejects && result.diagnostics.length
          > 0) {
          throw 'plan check: ${[for (diagnostic in result.diagnostics) diagnostic.describe()].join("; ")}';
        }
      }
      mark("planCheck");
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MOTIONKIT_MEASURE_DERIVATIVES") #end)
        == "1") {
        final report = completedPlan.report;
        final velocity = report.checks[TrajectoryCoreConstants.MK_CHECK_VELOCITY];
        final acceleration = report.checks[TrajectoryCoreConstants.MK_CHECK_ACCELERATION];
        final jerk = report.checks[TrajectoryCoreConstants.MK_CHECK_JERK];
        final measureCase =
          (#if wasm (null:Null<String>) #else std.process.Environment.variable("MOTIONKIT_MEASURE_CASE") #end);
        println("MOTION_DERIVATIVE_REPORT " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("caseName",
            measureCase == null ? std.json.JsonValue.Null : std.json.JsonValue.Text(measureCase)),
          std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(pending.opIndex))),
          std.json.JsonField("planId", std.json.JsonValue.Text(Int64.toStr(id))),
          std.json.JsonField("durationSeconds", std.json.JsonValue.Number(completedPlan.durationSeconds)),
          std.json.JsonField("path", std.json.JsonValue.Bool(pending.path != null)),
          std.json.JsonField("velocity", std.json.JsonValue.Number(velocity.value)),
          std.json.JsonField("acceleration", std.json.JsonValue.Number(acceleration.value)),
          std.json.JsonField("axisJerk",
            Math.isFinite(jerk.value) ? std.json.JsonValue.Number(jerk.value) : std.json.JsonValue.Null),
          std.json.JsonField("unboundedJerk", std.json.JsonValue.Bool(!Math.isFinite(jerk.value))),
          std.json.JsonField("jerkStatus", std.json.JsonValue.Integer(Int64.ofInt(jerk.status))),
          std.json.JsonField("jerkJoint", std.json.JsonValue.Integer(Int64.ofInt(jerk.joint))),
          std.json.JsonField("jerkTimeSeconds", std.json.JsonValue.Number(jerk.timeSeconds)),
          std.json.JsonField("discontinuousDerivative",
            Math.isFinite(jerk.value)
            ? std.json.JsonValue.Null : std.json.JsonValue.Integer(Int64.ofInt(jerk.derivativeOrder)))
        ]))));
      }
      final capture = pending.retainContext;
      if (capture != null || pending.path == null) {
        final owned = capture != null
          ? capture(timedMotion) : PathExecutionContext.joint(timedMotion.durationNanoseconds(),
          pending.opIndex,
          shaped,
          context.retimingBudget);
        try {
          if (history != null && (owned is PathExecutionContext)) owned.attachCheckHistory(history);
          completedPlan.attachContext(owned);
        } catch (error:Exception) {
          owned.dispose();
          throw error;
        }
      }
      return completedPlan;
    } catch (error:Exception) {
      plan?.dispose();
      throw error;
    }
  }

  function hasClearanceEvents(op:Int):Bool {
    for (event in context.clearanceEvents) {
      if (event.op == op) return true;
    }
    return false;
  }

  /**
   * Records the clearance check in the plan's report (COLLISION.md CL4b). A refined process path
   * certified by `JointCurveClearance` is a bound. Any other motion (a joint move, a generated
   * entry, exit or hold) gets `TrajectoryClearanceProof`: a bound when it closes every interval,
   * else sampled (the sampled check above passed) with the first open interval named; a real
   * violation it finds between samples is recorded and throws. Without a clearance world the check
   * stays unchecked.
   */
  function recordClearance(plan:ExecutionPlan, pending:PendingMotion, motion:Trajectory):Void {
    final planner = context.jointPathPlanner;
    if (planner == null) return;
    final world = planner.clearanceWorld();
    if (world == null) return;
    final duration = motion.durationSeconds();
    if (pending.geometryClearance) {
      var closest:Null<materia.robot.manipulation.ClearanceViolation> = null;
      var when = 0.0;
      for (i in 0...8) {
        final t = duration * (i + 0.5) / 8;
        final q = motion.evaluatePositions(t);
        final found = world.closest(q, false);
        if (found != null
          && (closest == null || found.distance < closest.distance)) {
          closest = found;
          when = t;
        }
      }
      setClearance(plan, {
        status: TrajectoryCoreConstants.MK_CHECK_PASSED,
        method: TrajectoryCoreConstants.MK_CHECK_METHOD_BOUND,
        pair: closest,
        time: when,
        start: 0.0,
        end: duration
      });
      return;
    }
    final events = [for (event in context.clearanceEvents) if (event.op == pending.opIndex) event];
    final began = std.time.Clock.unixTime();
    final proof = planner.proveMotion(motion, velocityBounds(motion), events, context.clearanceDepthLimit);
    if (proof == null) return;
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1") {
      println("PROCESS_PATH_TRAJECTORY_CLEARANCE "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(pending.opIndex))),
          std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - began)),
          std.json.JsonField("duration", std.json.JsonValue.Number(duration)),
          std.json.JsonField("queries", std.json.JsonValue.Integer(Int64.ofInt(proof.queries))),
          std.json.JsonField("closed", std.json.JsonValue.Bool(proof.closed)),
          std.json.JsonField("openStart", std.json.JsonValue.Number(proof.openStart)),
          std.json.JsonField("openEnd", std.json.JsonValue.Number(proof.openEnd)),
          std.json.JsonField("closest",
            proof.closest == null ? std.json.JsonValue.Null : std.json.JsonValue.Number(proof.closest.distance))
        ]))));
    }
    final failure = proof.failure;
    if (failure != null) {
      setClearance(plan, {
        status: TrajectoryCoreConstants.MK_CHECK_FAILED,
        method: TrajectoryCoreConstants.MK_CHECK_METHOD_BOUND,
        pair: failure,
        time: proof.failureTime,
        start: proof.failureTime,
        end: proof.failureTime
      });
      throw 'trajectory clearance bound (${failure.a}, ${failure.b}): ${failure.distance} < ${failure.required} at ${proof.failureTime} s';
    }
    if (proof.closed) {
      setClearance(plan, {
        status: TrajectoryCoreConstants.MK_CHECK_PASSED,
        method: TrajectoryCoreConstants.MK_CHECK_METHOD_BOUND,
        pair: proof.closest,
        time: proof.closestTime,
        start: 0.0,
        end: duration
      });
    }
    else {
      setClearance(plan, {
        status: TrajectoryCoreConstants.MK_CHECK_PASSED,
        method: TrajectoryCoreConstants.MK_CHECK_METHOD_SAMPLED,
        pair: proof.closest,
        time: proof.closestTime,
        start: proof.openStart,
        end: proof.openEnd,
        resolutionNs: Int64.ofInt(10000000)
      });
    }
  }

  static function setClearance(plan:ExecutionPlan, record:ClearanceRecord):Void {
    final resolution = record.resolutionNs ?? Int64.ofInt(0);
    final pair = record.pair;
    if (pair == null) {
      plan.report.setCollision(record.status,
        record.method,
        {distance: 0.0, required: 0.0, timeSeconds: record.time, resolutionNs: resolution},
        {segmentStart: record.start, segmentEnd: record.end, nameA: "", nameB: ""});
    } else {
      plan.report.setCollision(record.status,
        record.method,
        {distance: pair.distance, required: pair.required, timeSeconds: record.time, resolutionNs: resolution},
        {segmentStart: record.start, segmentEnd: record.end, nameA: pair.a, nameB: pair.b});
    }
  }

  /**
   * Each joint's largest speed over the motion, bounded from its polynomials: on a segment of
   * duration d, |p'(t)| <= sum over k of k |c_k| d^(k-1).
   */
  static function velocityBounds(motion:Trajectory):Array<Float> {
    final bounds:Array<Float> = [];
    for (segment in motion.segments()) {
      final d = Int64.toFloat(segment.durationNs) / 1e9;
      for (joint in 0...segment.coefficients.length) {
        final c = segment.coefficients[joint];
        var speed = 0.0;
        var power = 1.0;
        for (k in 1...c.length) {
          speed += k * Math.abs(c[k]) * power;
          power *= d;
        }
        if (joint >= bounds.length) bounds.push(speed) else bounds[joint] = Math.max(bounds[joint], speed);
      }
    }
    return bounds;
  }

  /** `checkDistances` along the path, each at its exact `checkTimes`, then the trajectory clock at 1 ms. */
  function checkTaskSpace(plan:ExecutionPlan,
      path:PosePath,
      pending:PendingMotion,
      shaped:Bool,
      ?certificate:JointCurveTask):Void {
    final checkDistances = pending.checkDistances;
    final checkTimes = pending.checkTimes;
    final index = pending.opIndex;
    final authoredPolyline = pending.authoredPolyline;
    final blendTolerance = pending.blendTolerance;
    final taskSampleDistances = pending.taskSampleDistances;
    final lag = shaped && !pending.filtered ? context.shapingDelay : 0.0;
    final tail = shaped && !pending.filtered ? context.shapingTail : 0.0;
    final spread = shaped ? context.shapingDeviation : 0.0;
    var worst = 0.0;
    var worstTime = 0.0;
    var worstOrientation = 0.0;
    var tolerance = if (authoredPolyline == null && path.authoredGeometry
      == null) context.positionTolerance else if (authoredPolyline == null) path.blendTolerance else blendTolerance;
    var failure:Null<String> = null;
    final positions:Array<Float> = [];
    function inspect(distance:Float, time:Float):Void {
      final desired = path.waypointAt(distance);
      plan.evaluatePositionsInto(time, positions);
      final actual = context.solver.forward(positions);
      var authoredBound:Null<Float> = null;
      final deviation = path.geometryDeviationBound;
      if (authoredPolyline == null && path.authoredGeometry != null && deviation != null) {
        // Triangle inequality: the authored corner certificate plus the error
        // against this exact path point bounds distance to the authored path.
        // An inconclusive bound retains the original nearest-geometry query.
        final scale = Math.max(1.0, Math.max(Math.max(Math.abs(actual.x), Math.abs(actual.y)), Math.abs(actual.z)));
        final bound = PoseMath.distance(actual, desired.pose) + deviation + 64 * 2.220446049250313e-16 * scale;
        if (bound <= path.blendTolerance) authoredBound = bound;
      }
      var error = authoredBound
        ?? (if (authoredPolyline != null) Math.min(distanceToSegment(actual, authoredPolyline[0], authoredPolyline[1]),
        distanceToSegment(actual, authoredPolyline[1], authoredPolyline[2])) else if (path.authoredGeometry != null)
        distanceToGeometry(actual,
        path.authoredGeometry) else PoseMath.distance(actual,
        desired.pose));
      final primitiveIndex = path.indexAfter(distance);
      final primitive = path.primitives[primitiveIndex];
      if ((primitive is RuledPathPrimitive)) {
        if (!(context.solver is RuledKinematics)) throw "Wire certification needs both physical station points";
        final wire = primitive;
        final kinematics = context.solver;
        final problem = kinematics.ruledProblem(positions);
        if (problem != null) throw 'Motion program op $index wire state at $time seconds: $problem';
        final local = Math.max(0.0, Math.min(primitive.length(), distance - path.startOf(primitiveIndex)));
        final wanted = PathSampler.stationValues(wire.stationCoordinatesAt(local));
        final stations = PathSampler.stationValues(kinematics.stationPoints(positions));
        for (offset in [0, 3]) {
          var squared = 0.0;
          for (axis in offset...offset + 3) {
            squared += (stations[axis] - wanted[axis])
              * (stations[axis] - wanted[axis]);
          }
          error = Math.max(error, Math.sqrt(squared));
        }
      }
      final allowed = spread + (if (authoredPolyline
        != null) blendTolerance else if (path.authoredGeometry != null) path.blendTolerance
        else desired.positionTolerance);
      final angle = ToolFreedom.orientationError(actual, desired.pose, path.orientationPolicyAt(distance));
      worstOrientation = Math.max(worstOrientation, angle);
      final cert = certificate;
      if (cert != null && (error > cert.positionBound + 1e-9 || angle > cert.orientationBound
        + 1e-9)) {
        throw 'Task certificate audit exceeded its continuous bound at op $index: $error / ${cert.positionBound}, $angle / ${cert.orientationBound}';
      }
      if (error > worst) {
        worst = error;
        worstTime = time;
        tolerance = allowed;
      }
      if (error > allowed + 1e-9 || angle > desired.orientationTolerance + 1e-9) {
        failure =
          'Motion program op $index task-space tolerance exceeded at path distance $distance (position $error / $allowed, orientation $angle / ${desired.orientationTolerance})';
      }
    }
    for (sample in 0...checkDistances.length) inspect(checkDistances[sample], checkTimes[sample]);
    // Cover the trajectory clock as well as the authored path geometry.
    final timeSteps = taskSampleDistances.length - 1;
    for (sample in 0...(timeSteps + 1)) {
      // The lowered motion's clock: the shaped plan runs `lag` behind it and `tail` longer.
      final time = lag + (plan.durationSeconds - tail) * sample / timeSteps;
      inspect(taskSampleDistances[sample], time);
    }
    plan.report.setTaskSpace(failure == null
      ? TrajectoryCoreConstants.MK_CHECK_PASSED : TrajectoryCoreConstants.MK_CHECK_FAILED,
      worst,
      worstTime,
      tolerance,
      Trajectory.nanoseconds(plan.durationSeconds / timeSteps));
    if (certificate != null) {
      println("PROCESS_PATH_TASK_AUDIT "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(index))),
          std.json.JsonField("samples",
            std.json.JsonValue.Integer(Int64.ofInt(checkDistances.length + timeSteps + 1))),
          std.json.JsonField("positionError", std.json.JsonValue.Number(worst)),
          std.json.JsonField("positionBound", std.json.JsonValue.Number(certificate.positionBound)),
          std.json.JsonField("orientationError", std.json.JsonValue.Number(worstOrientation)),
          std.json.JsonField("orientationBound", std.json.JsonValue.Number(certificate.orientationBound))
        ]))));
    }
    if (failure != null) throw failure;
  }

  /** Distance uses coordinates directly; authored polylines are checked at every trajectory sample. */
  static function distanceToSegment(point:Transform3, start:Transform3, end:Transform3):Float {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final dz = end.z - start.z;
    final lengthSquared = dx * dx + dy * dy + dz * dz;
    final fraction = lengthSquared <= 0.0 ? 0.0 : Math.max(0.0,
      Math.min(1.0, ((point.x - start.x) * dx + (point.y - start.y) * dy + (point.z - start.z) * dz) / lengthSquared));
    final x = point.x - start.x - fraction * dx;
    final y = point.y - start.y - fraction * dy;
    final z = point.z - start.z - fraction * dz;
    return Math.sqrt(x * x + y * y + z * z);
  }

  static function distanceToGeometry(point:Transform3,
      geometry:GeometricPath):Float return geometry.distanceTo(materia.motion.path.PathPoint(point.x,
    point.y,
    point.z));
}
