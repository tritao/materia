import RobotKitRuntime;
import TrajectoryCore;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.HoldPolicy;
import materia.motion.event.PathEvent;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.ProgramPlanner;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.JointType;
import materia.spatial.Transform3;
import std.Int64;
import std.crypto.Sha256;
import std.fs.Files;

/** Certified path contexts and the error budget of retiming. */
class CertifiedPathTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testRetimingErrorBudget():Void {
    final original = [1e-9, 1e-6, 4e-12];
    var budget = materia.motion.robot.RetimingErrorBudget.reserve(original);
    final reserved = budget.allowances();
    for (joint in 0...original.length) {
      check(reserved[joint] == original[joint] * 0.5,
        "restart reserve is carved out of each original joint allowance");
    }
    near(budget.nextTolerance(1e-10), 1e-12, "the tightest joint controls the common retiming accuracy", 1e-27);
    for (_ in 0...24) {
      final previous = budget.spent;
      budget = budget.spend(budget.nextTolerance(1e-10));
      check(budget.spent > previous, "error accumulation is outward and strictly increasing");
      for (limit in reserved) check(budget.spent <= limit, "adaptive restart fitting stays inside every joint reserve");
    }
    final mixed = materia.motion.robot.RetimingErrorBudget.combine([
      materia.motion.robot.RetimingErrorBudget.reserve(original),
      budget
    ]);
    check(mixed.spent == budget.spent, "fresh successor windows cannot reset accumulated geometry error");
    var rejected = false;
    try materia.motion.robot.RetimingErrorBudget(reserved, reserved[2] * 2);
    catch (_:Exception) rejected = true;
    check(rejected, "exhausted joint geometry admission refuses");
    rejected = false;
    try materia.motion.planner.PathLoweringBudget.select(original, [1e-9, 1e-6, 5e-12]);
    catch (_:Exception) rejected = true;
    check(rejected, "publication cannot enlarge a backend's lowering allowance");
    final tiny = runtime.FloatBits.fromInt64(Int64.ofInt(5));
    final half = materia.motion.robot.RetimingErrorBudget.nativeAllowance(tiny);
    final residue = materia.motion.robot.RetimingErrorBudget.reserve([tiny]);
    check(half + residue.allowances()[0] == tiny, "subnormal allocation never creates geometry budget");
    final tinySpend = residue.spend(runtime.FloatBits.fromInt64(Int64.ofInt(1)));
    check(tinySpend.spent == runtime.FloatBits.fromInt64(Int64.ofInt(2)),
      "subnormal error accumulation rounds outward by an executed binary64 successor");
  }

  public function testCertifiedPathContext():Void {
    for (mode in 0...8) {
      final blueprint =
        MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(80, 80,
        80)),
        0.1,
        0.4);
      final solver = AxisKinematics(blueprint);
      final ids = [for (joint in blueprint.model.joints) joint.id];
      final scales = [for (_ in ids) 0.0];
      for (axis in blueprint.axes) {
        for (i in 0...axis.jointIds.length) {
          scales[ids.indexOf(axis.jointIds[i])] =
            Math.abs(axis.jointScales[i]);
        }
      }
      final v = [for (joint in blueprint.model.joints) joint.limits.requireVelocity()];
      final a = [for (joint in blueprint.model.joints) joint.limits.requireAcceleration()];
      final j = [for (scale in scales) 10.0 * scale];
      final limits = ValidationLimits(ids.length,
        Int64.ofInt(blueprint.runtime.revision),
        Int64.ofInt(blueprint.runtime.calibrationRevision));
      for (i in 0...ids.length) {
        limits.velocity(i, v[i]);
        limits.acceleration(i, a[i]);
        limits.jerk(i, j[i]);
      }
      final compiler = ProgramCompiler(solver,
        limits,
        "work",
        {
          maxVelocity: v,
          maxAcceleration: a,
          maxJerk: j,
          jerkProvenance: [for (_ in j) "Certified context fixture explicit jerk"],
          startTolerances: StartTolerances.uniform(ids.length, 1e-6, 1e-6, 1e-6)
        },
        {
          timing: materia.motion.planner.AffinePathTiming(1e-9),
          cartesianResolution: 0.01,
          maxJointJump: 0.5,
          positionTolerance: 0.005,
          orientationTolerance: 0.02,
          perJointMaxJump: [for (scale in scales) 0.5 * scale],
          jointIds: ids,
          couplings: blueprint.model.couplings
        }) {
          publicationClock = materia.motion.robot.PublishedPathClockSettings(0.001, 60, 0.001),
          maximumPathPlanSeconds = 0.25
        };
      if (mode >= 6) compiler.shapeJoints([for (_ in ids) materia.motion.trajectory.InputShaper.named("zv", 25, 0.01)]);
      compiler.planCheck = materia.motion.robot.PlanCheck(blueprint.model, ids);
      check(compiler.planCheck.checks(), "compiler stop fixture has active machine drive checks");
      final start = [for (_ in ids) 0.0];
      final pose = solver.forward(start);
      final goal = Transform3(pose.x + 0.04, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw);
      var scheduleCalls = 0;
      if (mode == 3) {
        compiler.pathEventSchedule = (op, offset, last, distances, times, authored) -> {
          scheduleCalls++;
          return [
            PathEvent(offset + 0.02, "sprayer.enabled", EventValue.Digital(true), 0.01),
            PathEvent(offset + 0.02001, "sprayer.enabled", EventValue.Digital(false), 0.0001,
              HoldPolicy.SafeWhileHeld),
            PathEvent(offset + 0.03, "sprayer.enabled", EventValue.Digital(true))
          ];
        };
      }
      final line = PosePath("work",
        [PoseLine(PoseWaypoint(pose, 0.005, 0.02),
        PoseWaypoint(goal, 0.005, 0.02),
        OrientationPolicy.Interpolated,
        0.1,
        0.002)]);
      var followed = line;
      if (mode == 4) {
        followed = PosePath("work",
          [
            line.primitives[0],
            PoseLine(PoseWaypoint(goal, 0.005, 0.02),
              PoseWaypoint(Transform3(goal.x, goal.y + 0.01, goal.z, goal.qx, goal.qy, goal.qz, goal.qw), 0.005,
              0.02),
              OrientationPolicy.Interpolated,
              0.1,
              0.002)
          ]);
      }
      final cornerEnd = Transform3(goal.x, goal.y + 0.01, goal.z, goal.qx, goal.qy, goal.qz, goal.qw);
      final op = if (mode == 5) MotionOp.MoveL(goal,
        "work", 0.002, Blend.ToleranceBlend(0.002)) else if (mode == 0 || mode == 7) MotionOp.MoveL(goal,
        "work",
        0.002,
        Blend.ExactStop) else if (mode == 1) MotionOp.MoveC(Transform3(pose.x + 0.02, pose.y + 0.01, pose.z, pose.qx,
        pose.qy, pose.qz, pose.qw),
        goal,
        "work",
        0.002,
        Blend.ExactStop) else MotionOp.FollowPath(followed,
        "work",
        0.002,
        []);
      final operations = [op];
      if (mode == 5) operations.push(MotionOp.MoveL(cornerEnd, "work", 0.002, Blend.ExactStop));
      operations.push(MotionOp.SetOutput("post.enabled", EventValue.Digital(false)));
      final compiled = compiler.compile(MotionProgram(operations), start, Int64.ofInt(1400));
      final plans = [for (block in compiled.blocks) for (plan in block.plans) plan];
      if (mode == 2 || mode == 4 || mode == 6) {
        check(plans.length > 2,
          "streaming context fixture uses bounded publications");
      }
      else {
        check(plans.length == 1, "whole-path context fixture preserves its publication contract");
      }
      if (mode == 3) check(scheduleCalls == 1, "whole-domain event scheduling retains its single timing call");
      final selected = if (mode == 6) plans.length - 1 else if (mode == 2 || mode == 4) 1 else 0;
      final sources = [for (i in selected...Math.min(plans.length,
        selected + (mode == 2 || mode == 4 ? 3 : 1)).toInt()) plans[i].retain()];
      final plan = sources[0];
      compiled.dispose();
      if (mode == 0) {
        check(plan.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
          == TrajectoryCoreConstants.MK_CHECK_PASSED,
          "J7 source carries a jerk certificate");
        final wire = [for (segment in plan.segments()) TrajectorySegment(segment.timeFromStartNs,
          segment.durationNs,
          segment.coefficients)];
        var refused = false;
        try {
          ExecutionPlanSubmission(plan.planId, plan.modelRevision, plan.calibrationRevision,
            RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
              position: plan.startPositions().copy(),
              velocity: plan.startVelocities().copy(),
              acceleration: plan.startAccelerations().copy()
            }, wire, {
              positionTolerances: plan.positionTolerances().copy(),
              velocityTolerances: plan.velocityTolerances().copy(),
              accelerationTolerances: plan.accelerationTolerances().copy(),
              endsAtRest: true,
              jerkUnchecked: true,
              purpose: materia.robot.execution.ExecutionPlanPurpose.Program,
              pathClock: materia.robot.execution.PathClockPolicy(60, Trajectory.nanoseconds(plan.durationSeconds),
                0.001)
            });
        } catch (error:Exception) refused = '$error'.contains("checked law");
        check(refused, "J7 publication refuses a forged jerkUnchecked flag");
      }
      final owned = plan.retainContext();
      check(owned != null && (owned is materia.motion.robot.PathExecutionContext),
        "certification retains flat path progress independently of producer retirement");
      if (owned == null) throw "Certification lost its path context";
      final source = cast(owned, materia.motion.robot.PathExecutionContext);
      final held = Trajectory.nanoseconds(plan.durationSeconds * 0.25);
      final originalDistance = source.distanceAt(held);
      final settings = materia.motion.robot.PublishedPathClockSettings(0.001, 60, 0.001);
      final restarted = compiler.forWorker().restartPublished(sources, held, settings, plan.planId);
      check(restarted != null, "a retained process suffix has a normal-planner rest start");
      if (restarted == null) throw "Certified context fixture needs a longer retained source";
      final afterOwned = restarted.retainContext() ?? throw Exception("Restart lost its path context");
      final after = cast(afterOwned, materia.motion.robot.PathExecutionContext);
      near(after.distanceAt(Int64.ofInt(0)), originalDistance, "Held restart preserves original path progress", 1e-10);
      final oracleParts:Array<Trajectory> = [];
      for (i in 0...sources.length) {
        final copy = sources[i].copyTrajectory();
        oracleParts.push(copy.sliceTicks(i == 0 ? held : Int64.ofInt(0), copy.durationNanoseconds()));
        copy.dispose();
      }
      final oracle = Trajectory.concatenate(oracleParts);
      for (piece in oracleParts) piece.dispose();
      final ramp = settings.restartBounds();
      final clock = Trajectory.generateStateToState({position: [0.0], velocity: [0.0], acceleration: [0.0]},
        [oracle.durationSeconds()],
        {velocity: [1.0], acceleration: [ramp.acceleration], jerk: [ramp.jerk]},
        {phase: false, targetVelocity: [sources[sources.length - 1].endsAtRest ? 0.0 : 1.0]});
      for (i in 0...101) {
        final time = restarted.durationSeconds * i / 100;
        final expected = oracle.evaluate(clock.evaluate(time).positions[0]);
        final actual = restarted.evaluate(time);
        for (joint in 0...ids.length) {
          near(actual.positions[joint],
            expected.positions[joint],
            "normal restart follows the actual materialized/shaped polynomial",
            2e-9);
        }
      }
      final future =
        [for (i in 0...sources.length) for (event in sources[i].events) if (i > 0 || Int64.compare(event.timeNs,
        held) > 0) event];
      check(restarted.events.length == future.length, "restart retires consumed events and retains future events once");
      for (i in 0...future.length) {
        check(restarted.events[i].holdPolicy == future[i].holdPolicy,
          "restart preserves each process event hold policy");
      }
      check(restarted.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
        == TrajectoryCoreConstants.MK_CHECK_PASSED,
        "normal restart retains the axis jerk certificate");
      final afterBudget = after.retimingBudget;
      final sourceBudget = source.retimingBudget;
      if (afterBudget == null || sourceBudget == null) throw "Certified source lost its geometry reserve";
      check(after.shaped == source.shaped && afterBudget.spent > sourceBudget.spent,
        "restart retains shaping ownership and accounts its new lowering allowance");
      for (item in sources) item.dispose();
      source.dispose();
      check(after.distanceAt(Trajectory.nanoseconds(restarted.durationSeconds)) >= originalDistance,
        "flat progress survives every original execution-plan owner");
      if (mode == 0) {
        var previous = restarted.retain();
        var spent = afterBudget.spent;
        for (_ in 0...6) {
          final next = compiler.forWorker().restartPublished([previous],
            Trajectory.nanoseconds(previous.durationSeconds * 0.25),
            settings,
            previous.planId);
          check(next != null, "repeated Held restart retains a finite normal-planner suffix");
          if (next == null) throw "Repeated restart lost its source suffix";
          final nextOwned = next.retainContext() ?? throw Exception("Repeated restart lost its path context");
          final nextContext = cast(nextOwned, materia.motion.robot.PathExecutionContext);
          final nextBudget = nextContext.retimingBudget;
          if (nextBudget == null) throw "Repeated restart lost its geometry reserve";
          check(nextBudget.spent > spent, "each materialized restart spends the inherited geometry reserve");
          spent = nextBudget.spent;
          for (limit in nextBudget.allowances()) {
            check(spent <= limit,
              "repeated resumes never exceed any joint's original reserve");
          }
          nextContext.dispose();
          previous.dispose();
          previous = next;
        }
        previous.dispose();
      }
      after.dispose();
      clock.dispose();
      oracle.dispose();
      restarted.dispose();
    }
  }
}
