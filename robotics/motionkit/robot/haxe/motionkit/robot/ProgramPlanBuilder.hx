package motionkit.robot;

import TrajectoryCore;
import motionkit.planner.StreamingPathTimingBackend;
import motionkit.robot.ProgramCompiler.PendingMotion;
import motionkit.robot.TimedMotionTransforms.TimedMotion;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.Trajectory;
import std.Int64;

/** Segment merging, retiming budget, restart assembly, and certification handoff for `ProgramCompiler`. */
class ProgramPlanBuilder {
  /**
    A copy of `trajectory` in which runs of segments are one quintic each within `share` of the merge tolerances (the
    followers not yet projected). Merges applied one after the other add their errors, so together they share one budget.
  **/
  public static function mergeRuns(compiler:ProgramCompiler,
      trajectory:Trajectory,
      share:Float,
      budget:MergeErrorBudget):Trajectory {
    var count = compiler.maxVelocity.length;
    return trajectory.mergePositionBudget([for (joint in 0...count) share * budget.position[joint]],
      compiler.maxVelocity.slice(0, count),
      compiler.maxAcceleration.slice(0, count),
      ProgramJointMoves.positionBounds(compiler, count, false),
      ProgramJointMoves.positionBounds(compiler, count, true),
      budget.seconds,
      compiler.timing.boundsJerk() ? compiler.maxJerk : null);
  }

  /**
    Reserve from the existing joint lowering claim, not from start mismatch,
    clearance or an invented Cartesian-to-joint conversion. Native path lowering
    spends the other half; positive shaping weights cannot amplify that error.
    Free joint moves start with exact materialized geometry and are rechecked
    for clearance on every restart under this same compiler accuracy policy.
  **/
  public static function retimingBudget(compiler:ProgramCompiler):Null<RetimingErrorBudget> {
    if (compiler.publicationClock == null || compiler.solver.affineMap() == null
      || !(compiler.timing is StreamingPathTimingBackend)
      || !compiler.timing.boundsJerk()) return null;
    return RetimingErrorBudget.reserve(cast(compiler.timing,
      StreamingPathTimingBackend).loweringJointTolerances(compiler.maxVelocity.length));
  }

  /**
    Normal-planner rest start of retained materialized publications. A null
    result asks the runner to retain another continuous source window; it does
    not alter the currently Held revision or its original program owner.
  **/
  public static function restartPublished(compiler:ProgramCompiler,
      sources:Array<ExecutionPlan>,
      sourceNs:Int64,
      settings:PublishedPathClockSettings,
      id:Int64):Null<ExecutionPlan> {
    if (sources == null || sources.length == 0 || compiler.solver.affineMap() == null
      || !compiler.timing.boundsJerk()) throw "Published restart requires certified affine source windows";
    for (source in sources) if (source == null || source.jointCount != compiler.maxVelocity.length
      || source.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status != TrajectoryCoreConstants.MK_CHECK_PASSED
      || Int64.compare(source.modelRevision,
      compiler.limits.modelRevision) != 0 || Int64.compare(source.calibrationRevision,
      compiler.limits.calibrationRevision) != 0)
      throw "Published restart source must match the compiler revisions and jerk claims";
    var owned = sources[0].retainContext();
    var sourceCheck:Null<PlanCheck> = null;
    try {
      if (owned == null || !(owned is PathExecutionContext)) throw "Published restart lost its check history";
      sourceCheck = cast(owned, PathExecutionContext).checkerAt(sources[0], sourceNs);
      if (compiler.planCheck != null
        && compiler.planCheck.checks() && sourceCheck == null)
        throw "Published restart source has no drive-check history";
      owned.dispose();
    } catch (error:Exception) {
      if (owned != null) owned.dispose();
      throw error;
    }
    // Uniform joint-unit accuracy request. The source's per-joint reserve
    // tightens it before lowering; Cartesian sampling resolution is not a
    // joint-angle allowance.
    var tolerance = 1e-10;
    var pending = PublishedPathRestart.prepare(sources, sourceNs, settings, tolerance);
    if (pending == null) return null;
    var result:Null<ExecutionPlan> = null;
    try {
      result = finish(compiler, pending, id, sourceCheck);
      var accepted = pending.accept;
      if (accepted != null) accepted(result);
      return result;
    } catch (error:Exception) {
      if (result != null) result.dispose();
      pending.trajectory.dispose();
      var abandoned = pending.abandon;
      if (abandoned != null) abandoned();
      throw error;
    }
  }

  public static function finish(compiler:ProgramCompiler,
      pending:PendingMotion,
      id:Int64,
      ?sourceCheck:PlanCheck):ExecutionPlan {
    pending.events.sort((a, b) -> Int64.compare(a.timeNs, b.timeNs));
    var profiling = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    var profileBegan = std.time.Clock.unixTime();
    var profileCpu = profiling ? std.time.Clock.processCpuTime() : 0.0;
    var profileRows:Array<std.json.JsonValue> = [];
    var mark = (stage:String) -> {
      var now = std.time.Clock.unixTime();
      if (profiling) {
        var cpu = std.time.Clock.processCpuTime();
        profileRows.push(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("stage", std.json.JsonValue.Text(stage)),
          new std.json.JsonField("seconds", std.json.JsonValue.Number(now - profileBegan)),
          new std.json.JsonField("cpuSeconds", std.json.JsonValue.Number(cpu - profileCpu))
        ])));
        profileCpu = cpu;
      }
      profileBegan = now;
    };
    var plan:Null<ExecutionPlan> = null;
    var motion:Null<TimedMotion> = null;
    try {
      var motors = compiler.motorSpace;
      if (motors != null) motors.validate(pending.trajectory);
      mark("motorValidation");
      var budget:Null<MergeErrorBudget> = null;
      if (compiler.mergeSegmentsSeconds > 0 && pending.path != null) {
        if (compiler.mergeBudgetForMotion != null) budget = compiler.mergeBudgetForMotion(pending);
        else if (pending.geometryMergeBudget != null) budget = pending.geometryMergeBudget.budget;
        else if ((compiler.solver is AxisKinematics)) budget = PathMergeBudget.derive(cast(compiler.solver,
          AxisKinematics),
          compiler.timing,
          pending,
          compiler.mergeSegmentsSeconds,
          compiler.projection);
        if (budget != null && (budget.position.length != compiler.maxVelocity.length || budget.seconds
          > compiler.mergeSegmentsSeconds)) throw "Merge budget does not match the compiler's joints or window";
        if (budget == null) compiler.mergeBudgetRefusals++;
      }
      mark("mergeBudgetProof");
      var filters = compiler.filterSettings(pending.filtered ? null : pending.geometryCurve);
      var filterTail = 0.0;
      if (filters.shaping != null) for (joint in filters.shaping) filterTail = Math.max(filterTail, joint.tail());
      final activeBudget = budget;
      var transforms = TimedMotionTransforms.apply({filters: filters,
        mergeSeconds: activeBudget == null ? 0.0 : activeBudget.seconds,
        mergeRuns: (trajectory, share) -> {
          var currentBudget = activeBudget;
          if (currentBudget == null) throw "Segment merge requires a merge budget";
          return mergeRuns(compiler, trajectory, share, currentBudget);
        }
      },
        compiler.projection,
        pending,
        mark);
      motion = transforms;
      var certification = new PlanCertification({solver: compiler.solver, limits: compiler.limits,
        timing: compiler.timing, projection: compiler.projection, motorSpace: compiler.motorSpace,
        jointPathPlanner: compiler.jointPathPlanner, configurationConstraint: compiler.configurationConstraint,
        controllerPeriodSeconds: compiler.controllerPeriodSeconds, startTolerances: compiler.startTolerances,
        positionTolerance: compiler.positionTolerance, clearanceEvents: compiler.clearanceEvents,
        clearanceDepthLimit: compiler.clearanceDepthLimit,
        planCheck: sourceCheck == null ? compiler.planCheck : sourceCheck,
        shapingDelay: filters.shapingDelay, shapingTail: filterTail, shapingDeviation: compiler.shapingDeviation,
        retimingBudget: retimingBudget(compiler), mergeRefused: function(reason: String): Void {
          compiler.mergeRefusals++;
          compiler.lastMergeRefusal = reason;
        }
      });
      var completedPlan = certification.certify(pending, transforms, id, mark, profiling);
      plan = completedPlan;
      if (profiling) println("PROCESS_PATH_COMPILE_CHECKS "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(pending.opIndex))),
          new std.json.JsonField("stages", std.json.JsonValue.List(profileRows))
        ]))));
      pending.trajectory.dispose();
      transforms.dispose();
      return completedPlan;
    } catch (error:Exception) {
      if (plan != null) plan.dispose();
      if (motion != null) motion.dispose();
      throw 'Motion program op ${pending.opIndex}: $error';
    }
  }
}
