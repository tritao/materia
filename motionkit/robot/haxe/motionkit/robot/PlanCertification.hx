package motionkit.robot;

import TrajectoryCore;
import motionkit.kinematics.KinematicsSolver;
import motionkit.kinematics.RuledKinematics;
import motionkit.path.GeometricPath;
import motionkit.path.PoseMath;
import motionkit.path.PosePath;
import motionkit.path.RuledPathPrimitive;
import motionkit.planner.JointPathSamples;
import motionkit.planner.PathTimingBackend;
import motionkit.planner.StreamingPathTimingBackend;
import motionkit.robot.ProgramCompiler.PendingMotion;
import motionkit.robot.TimedMotionTransforms.TimedMotion;
import motionkit.robot.TrajectoryClearanceProof.ClearanceEvent;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import spatialkit.Transform3;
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
  var mergeRefused:String->Void;
}

/** Certifies transformed motion and owns any execution plan until all checks succeed. */
class PlanCertification {
  final context:PlanCertificationContext;

  public function new(context:PlanCertificationContext) this.context = context;

  /** Borrows pending/transformed trajectories; returns the caller-owned certified plan. */
  public function certify(pending:PendingMotion,
      transforms:TimedMotion, id:Int64, mark:String->Void, profiling:Bool):ExecutionPlan {
    var timedMotion = transforms.executed, shaped = transforms.shaped;
    var plan:Null<ExecutionPlan> = null;
    try {
      if (pending.geometryCurve != null
        && pending.geometryClearance
        && (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_VERIFY_CLEARANCE") #end)
        == "1") {
        var curve:JointPathSamples = cast pending.geometryCurve;
        if ((curve.clearanceProof is JointCurveClearance)) {
          var proof:JointCurveClearance = cast curve.clearanceProof;
          proof.auditTrajectory(curve, pending.trajectory, pending.taskSampleDistances);
        }
      }
      // With changes to the cell in this op, the conservative check below replays them instead.
      var planner = context.jointPathPlanner;
      if (planner != null && (!pending.geometryClearance
        || (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_VERIFY_CLEARANCE") #end)
        == "1") && !hasClearanceEvents(pending.opIndex)) {
        // What is checked is what is executed: the shaped motion, when there is shaping.
        var failure = planner.checkMotion(timedMotion);
        if (failure
          != null)
          throw 'compiled trajectory clearance (${failure.a}, ${failure.b}): ${failure.distance} < ${failure.required}';
      }
      mark("trajectoryClearance");
      if (context.configurationConstraint != null) context.configurationConstraint.checkTrajectory(timedMotion,
        context.controllerPeriodSeconds);
      mark("configurationCheck");
      var planLimits = pending.path == null
        || context.timing.boundsJerk() ? context.limits : context.limits.withoutJerk();
      var mergedPlan:Null<ExecutionPlan> = null;
      // A merged path follows what it replaces closely but not exactly: should it break a limit anyway, it is a
      // refusal, and the path goes unmerged (`transforms.executed`: as lowered, or shaped from the pre-shape merge).
      if (transforms.merged != null) {
        try {
          mergedPlan = ExecutionPlan.create(transforms.merged,
            planLimits,
            id,
            pending.startQ,
            pending.startVelocity,
            pending.startAcceleration,
            context.startTolerances.position,
            context.startTolerances.velocity,
            context.startTolerances.acceleration,
            pending.events);
        } catch (error:Exception) {
          context.mergeRefused('$error');
          transforms.dropMerged();
        }
      }
      var completedPlan:ExecutionPlan = mergedPlan != null ? mergedPlan : ExecutionPlan.create(timedMotion,
        planLimits,
        id,
        pending.startQ,
        pending.startVelocity,
        pending.startAcceleration,
        context.startTolerances.position,
        context.startTolerances.velocity,
        context.startTolerances.acceleration,
        pending.events);
      if (pending.continues) completedPlan.markContinuing();
      plan = completedPlan;
      mark("executionPlanCreation");
      var taskProof:Null<JointCurveTask> = null;
      var geometryPath = pending.path, geometryCurve = pending.geometryCurve;
      if (geometryPath != null
        && pending.geometryRefined && geometryCurve != null && pending.authoredPolyline == null
        && (context.timing is StreamingPathTimingBackend) && context.projection == null && context.motorSpace == null) {
        var arm:Null<robotkit.manipulation.KinematicGroup> = null;
        if ((context.solver is ManipulatorKinematics)) arm = cast(context.solver, ManipulatorKinematics).manipulator;
        else if ((context.solver is EaikKinematics)) arm = cast(context.solver, EaikKinematics).manipulator;
        if (arm != null) {
          var nativeTiming:StreamingPathTimingBackend = cast context.timing;
          taskProof = JointCurveTask.prove(arm,
            geometryPath,
            geometryCurve,
            nativeTiming.loweringJointTolerances(geometryCurve.jointCount));
        }
      }
      mark("taskSpaceCertificate");
      var auditTask =
        (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_VERIFY_TASK") #end) == "1";
      if (pending.path != null && (taskProof == null || auditTask)) checkTaskSpace(completedPlan,
        pending.path,
        pending.checkDistances,
        pending.checkTimes,
        pending.opIndex,
        pending.authoredPolyline,
        pending.blendTolerance,
        pending.taskSampleDistances,
        taskProof,
        shaped && !pending.filtered ? context.shapingDelay : 0.0,
        shaped && !pending.filtered ? context.shapingTail : 0.0,
        shaped ? context.shapingDeviation : 0.0);
      if (taskProof != null) completedPlan.report.setTaskSpaceBound(taskProof.positionBound,
        taskProof.positionTolerance);
      if (profiling && pending.path != null) println("PROCESS_PATH_TASK_CERTIFICATE "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(pending.opIndex))),
          new std.json.JsonField("certified", std.json.JsonValue.Bool(taskProof != null)),
          new std.json.JsonField("audited", std.json.JsonValue.Bool(auditTask && taskProof != null)),
          new std.json.JsonField("queries",
            std.json.JsonValue.Integer(Int64.ofInt(taskProof == null ? 0 : taskProof.queries))),
          new std.json.JsonField("positionBound",
            taskProof == null ? std.json.JsonValue.Null : std.json.JsonValue.Number(taskProof.positionBound)),
          new std.json.JsonField("orientationBound",
            taskProof == null ? std.json.JsonValue.Null : std.json.JsonValue.Number(taskProof.orientationBound))
        ]))));
      mark("taskSpaceCheck");
      recordClearance(completedPlan, pending, timedMotion);
      mark("clearanceReport");
      var check = context.planCheck;
      var history:Null<PlanCheckHistory> = null;
      if (check != null && check.checks()) {
        var captured = pending.retainContext == null && pending.path != null ? null : check.checkCaptured(completedPlan,
          pending.opIndex,
          pending.feed);
        var result = captured == null ? check.check(completedPlan, pending.opIndex, pending.feed) : captured.result;
        if (captured != null) history = captured.history;
        result.locate(pending.times, pending.opDistances());
        completedPlan.checked = result;
        if (check.options.rejects && result.diagnostics.length
          > 0) throw 'plan check: ${[for (diagnostic in result.diagnostics) diagnostic.describe()].join("; ")}';
      }
      mark("planCheck");
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MOTIONKIT_MEASURE_DERIVATIVES") #end)
        == "1") {
        var report = completedPlan.report;
        var velocity = report.checks[TrajectoryCoreConstants.MK_CHECK_VELOCITY];
        var acceleration = report.checks[TrajectoryCoreConstants.MK_CHECK_ACCELERATION];
        var jerk = report.checks[TrajectoryCoreConstants.MK_CHECK_JERK];
        var measureCase =
          (#if wasm (null:Null<String>) #else std.process.Environment.variable("MOTIONKIT_MEASURE_CASE") #end);
        println("MOTION_DERIVATIVE_REPORT " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("caseName",
            measureCase == null ? std.json.JsonValue.Null : std.json.JsonValue.Text(measureCase)),
          new std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(pending.opIndex))),
          new std.json.JsonField("planId", std.json.JsonValue.Text(Int64.toStr(id))),
          new std.json.JsonField("durationSeconds", std.json.JsonValue.Number(completedPlan.durationSeconds)),
          new std.json.JsonField("path", std.json.JsonValue.Bool(pending.path != null)),
          new std.json.JsonField("velocity", std.json.JsonValue.Number(velocity.value)),
          new std.json.JsonField("acceleration", std.json.JsonValue.Number(acceleration.value)),
          new std.json.JsonField("axisJerk",
            Math.isFinite(jerk.value) ? std.json.JsonValue.Number(jerk.value) : std.json.JsonValue.Null),
          new std.json.JsonField("unboundedJerk", std.json.JsonValue.Bool(!Math.isFinite(jerk.value))),
          new std.json.JsonField("jerkStatus", std.json.JsonValue.Integer(Int64.ofInt(jerk.status))),
          new std.json.JsonField("jerkJoint", std.json.JsonValue.Integer(Int64.ofInt(jerk.joint))),
          new std.json.JsonField("jerkTimeSeconds", std.json.JsonValue.Number(jerk.timeSeconds)),
          new std.json.JsonField("discontinuousDerivative",
            Math.isFinite(jerk.value)
            ? std.json.JsonValue.Null : std.json.JsonValue.Integer(Int64.ofInt(jerk.derivativeOrder)))
        ]))));
      }
      var capture = pending.retainContext;
      if (capture != null || pending.path == null) {
        var owned = capture != null
          ? capture(timedMotion) : PathExecutionContext.joint(timedMotion.durationNanoseconds(),
          pending.opIndex,
          shaped,
          context.retimingBudget);
        try {
          if (history != null && (owned is PathExecutionContext)) cast(owned,
            PathExecutionContext).attachCheckHistory(history);
          completedPlan.attachContext(owned);
        } catch (error:Exception) {
          owned.dispose();
          throw error;
        }
      }
      return completedPlan;
    } catch (error:Exception) {
      if (plan != null) plan.dispose();
      throw error;
    }
  }

  function hasClearanceEvents(op:Int):Bool {
    for (event in context.clearanceEvents) if (event.op == op) return true;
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
    var planner = context.jointPathPlanner;
    if (planner == null) return;
    var world = planner.clearanceWorld();
    if (world == null) return;
    var duration = motion.durationSeconds();
    if (pending.geometryClearance) {
      var closest:Null<robotkit.manipulation.ClearanceViolation> = null, when = 0.0;
      for (i in 0...8) {
        var t = duration * (i + 0.5) / 8, q = motion.evaluatePositions(t);
        var found = world.closest(q, false);
        if (found != null
          && (closest == null || found.distance < (cast closest:robotkit.manipulation.ClearanceViolation).distance)) {
          closest = found;
          when = t;
        }
      }
      setClearance(plan,
        TrajectoryCoreConstants.MK_CHECK_PASSED,
        TrajectoryCoreConstants.MK_CHECK_METHOD_BOUND,
        closest,
        when,
        0.0,
        duration);
      return;
    }
    var events = [for (event in context.clearanceEvents) if (event.op == pending.opIndex) event];
    var began = std.time.Clock.unixTime();
    var proof = planner.proveMotion(motion, velocityBounds(motion), events, context.clearanceDepthLimit);
    if (proof == null) return;
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1")
      println("PROCESS_PATH_TRAJECTORY_CLEARANCE "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("op", std.json.JsonValue.Integer(std.Int64.ofInt(pending.opIndex))),
          new std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - began)),
          new std.json.JsonField("duration", std.json.JsonValue.Number(duration)),
          new std.json.JsonField("queries", std.json.JsonValue.Integer(std.Int64.ofInt(proof.queries))),
          new std.json.JsonField("closed", std.json.JsonValue.Bool(proof.closed)),
          new std.json.JsonField("openStart", std.json.JsonValue.Number(proof.openStart)),
          new std.json.JsonField("openEnd", std.json.JsonValue.Number(proof.openEnd)),
          new std.json.JsonField("closest",
            proof.closest == null ? std.json.JsonValue.Null : std.json.JsonValue.Number(proof.closest.distance))
        ]))));
    var failure = proof.failure;
    if (failure != null) {
      setClearance(plan,
        TrajectoryCoreConstants.MK_CHECK_FAILED,
        TrajectoryCoreConstants.MK_CHECK_METHOD_BOUND,
        failure,
        proof.failureTime,
        proof.failureTime,
        proof.failureTime);
      throw 'trajectory clearance bound (${failure.a}, ${failure.b}): ${failure.distance} < ${failure.required} at ${proof.failureTime} s';
    }
    if (proof.closed) setClearance(plan,
      TrajectoryCoreConstants.MK_CHECK_PASSED,
      TrajectoryCoreConstants.MK_CHECK_METHOD_BOUND,
      proof.closest,
      proof.closestTime,
      0.0,
      duration);
    else setClearance(plan,
      TrajectoryCoreConstants.MK_CHECK_PASSED,
      TrajectoryCoreConstants.MK_CHECK_METHOD_SAMPLED,
      proof.closest,
      proof.closestTime,
      proof.openStart,
      proof.openEnd,
      Int64.ofInt(10000000));
  }

  static function setClearance(plan:ExecutionPlan,
      status:Int,
      method:Int,
      pair:Null<robotkit.manipulation.ClearanceViolation>,
      time:Float,
      start:Float,
      end:Float,
      ?resolutionNs:Int64):Void {
    var resolution = resolutionNs == null ? Int64.ofInt(0) : resolutionNs;
    if (pair == null) plan.report.setCollision(status, method, 0.0, 0.0, time, start, end, resolution, "", "");
    else plan.report.setCollision(status,
      method,
      pair.distance,
      pair.required,
      time,
      start,
      end,
      resolution,
      pair.a,
      pair.b);
  }

  /**
   * Each joint's largest speed over the motion, bounded from its polynomials: on a segment of
   * duration d, |p'(t)| <= sum over k of k |c_k| d^(k-1).
   */
  static function velocityBounds(motion:Trajectory):Array<Float> {
    var bounds:Array<Float> = [];
    for (segment in motion.segments()) {
      var d = Int64.toFloat(segment.durationNs) / 1e9;
      for (joint in 0...segment.coefficients.length) {
        var c = segment.coefficients[joint], speed = 0.0, power = 1.0;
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
      checkDistances:Array<Float>,
      checkTimes:Array<Float>,
      index:Int,
      authoredPolyline:Null<Array<Transform3>>,
      blendTolerance:Float,
      taskSampleDistances:Array<Float>,
      ?certificate:JointCurveTask,
      ?lag:Float = 0.0,
      ?tail:Float = 0.0,
      ?spread:Float = 0.0):Void {
    var worst = 0.0, worstTime = 0.0, worstOrientation = 0.0;
    var tolerance = authoredPolyline == null && path.authoredGeometry
      == null ? context.positionTolerance : authoredPolyline == null ? path.blendTolerance : blendTolerance;
    var failure:Null<String> = null;
    var positions:Array<Float> = [];
    function inspect(distance:Float, time:Float):Void {
      var desired = path.waypointAt(distance);
      plan.evaluatePositionsInto(time, positions);
      var actual = context.solver.forward(positions);
      var authoredBound:Null<Float> = null;
      if (authoredPolyline == null && path.authoredGeometry != null && path.geometryDeviationBound != null) {
        // Triangle inequality: the authored corner certificate plus the error
        // against this exact path point bounds distance to the authored path.
        // An inconclusive bound retains the original nearest-geometry query.
        var scale = Math.max(1.0, Math.max(Math.max(Math.abs(actual.x), Math.abs(actual.y)), Math.abs(actual.z)));
        var deviation:Float = cast path.geometryDeviationBound;
        var bound = PoseMath.distance(actual, desired.pose) + deviation + 64 * 2.220446049250313e-16 * scale;
        if (bound <= path.blendTolerance) authoredBound = bound;
      }
      var error = authoredBound != null ? authoredBound : authoredPolyline != null
        ? Math.min(distanceToSegment(actual, authoredPolyline[0], authoredPolyline[1]),
        distanceToSegment(actual, authoredPolyline[1], authoredPolyline[2])) : path.authoredGeometry != null
        ? distanceToGeometry(actual,
        path.authoredGeometry) : PoseMath.distance(actual,
        desired.pose);
      var primitiveIndex = path.indexAfter(distance), primitive = path.primitives[primitiveIndex];
      if ((primitive is RuledPathPrimitive)) {
        if (!(context.solver is RuledKinematics)) throw "Wire certification needs both physical station points";
        var wire:RuledPathPrimitive = cast primitive, kinematics:RuledKinematics = cast context.solver;
        var problem = kinematics.ruledProblem(positions);
        if (problem != null) throw 'Motion program op $index wire state at $time seconds: $problem';
        var local = Math.max(0.0, Math.min(primitive.length(), distance - path.startOf(primitiveIndex)));
        var wanted = PathSampler.stationValues(wire.stationCoordinatesAt(local));
        var stations = PathSampler.stationValues(kinematics.stationPoints(positions));
        for (offset in [0, 3]) {
          var squared = 0.0;
          for (axis in offset...offset + 3) squared += (stations[axis] - wanted[axis])
            * (stations[axis] - wanted[axis]);
          error = Math.max(error, Math.sqrt(squared));
        }
      }
      var allowed = spread + (authoredPolyline
        != null ? blendTolerance : path.authoredGeometry != null ? path.blendTolerance : desired.positionTolerance);
      var angle = ToolFreedom.orientationError(actual, desired.pose, path.orientationPolicyAt(distance));
      worstOrientation = Math.max(worstOrientation, angle);
      var cert = certificate;
      if (cert != null && (error > cert.positionBound + 1e-9 || angle > cert.orientationBound
        + 1e-9))
        throw 'Task certificate audit exceeded its continuous bound at op $index: $error / ${cert.positionBound}, $angle / ${cert.orientationBound}';
      if (error > worst) {
        worst = error;
        worstTime = time;
        tolerance = allowed;
      }
      if (error > allowed + 1e-9 || angle > desired.orientationTolerance + 1e-9) failure =
        'Motion program op $index task-space tolerance exceeded at path distance $distance (position $error / $allowed, orientation $angle / ${desired.orientationTolerance})';
    }
    for (sample in 0...checkDistances.length) inspect(checkDistances[sample], checkTimes[sample]);
    // Cover the trajectory clock as well as the authored path geometry.
    var timeSteps = taskSampleDistances.length - 1;
    for (sample in 0...(timeSteps + 1)) {
      // The lowered motion's clock: the shaped plan runs `lag` behind it and `tail` longer.
      var time = lag + (plan.durationSeconds - tail) * sample / timeSteps;
      inspect(taskSampleDistances[sample], time);
    }
    plan.report.setTaskSpace(failure == null
      ? TrajectoryCoreConstants.MK_CHECK_PASSED : TrajectoryCoreConstants.MK_CHECK_FAILED,
      worst,
      worstTime,
      tolerance,
      Trajectory.nanoseconds(plan.durationSeconds / timeSteps));
    if (certificate != null) println("PROCESS_PATH_TASK_AUDIT "
      + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(index))),
        new std.json.JsonField("samples",
          std.json.JsonValue.Integer(Int64.ofInt(checkDistances.length + timeSteps + 1))),
        new std.json.JsonField("positionError", std.json.JsonValue.Number(worst)),
        new std.json.JsonField("positionBound", std.json.JsonValue.Number(certificate.positionBound)),
        new std.json.JsonField("orientationError", std.json.JsonValue.Number(worstOrientation)),
        new std.json.JsonField("orientationBound", std.json.JsonValue.Number(certificate.orientationBound))
      ]))));
    if (failure != null) throw failure;
  }

  static function distanceToSegment(point:Transform3, start:Transform3,
      end:Transform3):Float return pointToSegmentDistance(point.x,
    point.y,
    point.z,
    start.x,
    start.y,
    start.z,
    end.x,
    end.y,
    end.z);

  /** Distance uses coordinates directly; authored polylines are checked at every trajectory sample. */
  static function pointToSegmentDistance(px:Float,
      py:Float,
      pz:Float,
      sx:Float,
      sy:Float,
      sz:Float,
      ex:Float,
      ey:Float,
      ez:Float):Float {
    var dx = ex - sx, dy = ey - sy, dz = ez - sz;
    var lengthSquared = dx * dx + dy * dy + dz * dz;
    var fraction = lengthSquared <= 0.0 ? 0.0 : Math.max(0.0,
      Math.min(1.0, ((px - sx) * dx + (py - sy) * dy + (pz - sz) * dz) / lengthSquared));
    var x = px - sx - fraction * dx;
    var y = py - sy - fraction * dy;
    var z = pz - sz - fraction * dz;
    return Math.sqrt(x * x + y * y + z * z);
  }

  static function distanceToGeometry(point:Transform3,
      geometry:GeometricPath):Float return geometry.distanceTo(new motionkit.path.PathPoint(point.x,
    point.y,
    point.z));

  function zeros():Array<Float> return [for (_ in 0...context.solver.jointCount()) 0.0];
}
