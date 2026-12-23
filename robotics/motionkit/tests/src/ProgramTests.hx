import MotionKitTestSupport.FaultingArmRobot;
import MotionKitTestSupport.PlanarSolver;
import MotionKitTestSupport.SaggingArmRobot;
import MotionKitTestSupport.WristBranchSolver;
import RobotKitRuntime;
import TrajectoryCore;
import machinekit.motionbridge.MachineKitRobotCompiler;
import motionkit.MotionOptions;
import motionkit.event.ChannelKind;
import motionkit.event.EventValue;
import motionkit.event.HoldPolicy;
import motionkit.event.PathEvent;
import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.Twist6;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
import motionkit.path.PosePrimitive;
import motionkit.path.PoseWaypoint;
import motionkit.planner.JointPathSamples;
import motionkit.planner.PathTimingLimits;
import motionkit.planner.ToppraPathTiming;
import motionkit.program.Blend;
import motionkit.program.InputPredicate;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import motionkit.robot.AxisKinematics;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.ProgramBlocks;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.ProgramPlanner;
import motionkit.robot.SessionState;
import motionkit.robot.StartTolerances;
import motionkit.robot.StopDisposition;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import processkit.ChannelProcessDevice;
import processkit.FeedChangePolicy;
import processkit.ProcessRecipe;
import processkit.ProcessRun;
import processkit.ProcessRunState;
import robotkit.core.RobotCommand;
import robotkit.core.RobotStatus;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.TrajectorySegment;
import robotkit.model.JointType;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.RobotRuntimeError;
import robotkit.runtime.RuntimeRobotAdapter;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import robotkit.tool.ChannelToolAdapter;
import robotkit.tool.SimulatedSprayer;
import spatialkit.Transform3;
import std.Equality;
import std.Int64;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import trajectorykit.validation.ValidationGuarantee;

class ProgramTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testRetimingErrorBudget():Void {
    var original = [1e-9, 1e-6, 4e-12];
    var budget = motionkit.robot.RetimingErrorBudget.reserve(original);
    var reserved = budget.allowances();
    for (joint in 0...original.length) check(reserved[joint] == original[joint] * 0.5,
      "restart reserve is carved out of each original joint allowance");
    near(budget.nextTolerance(1e-10), 1e-12, "the tightest joint controls the common retiming accuracy", 1e-27);
    for (_ in 0...24) {
      var previous = budget.spent;
      budget = budget.spend(budget.nextTolerance(1e-10));
      check(budget.spent > previous, "error accumulation is outward and strictly increasing");
      for (limit in reserved) check(budget.spent <= limit, "adaptive restart fitting stays inside every joint reserve");
    }
    var mixed = motionkit.robot.RetimingErrorBudget.combine([
      motionkit.robot.RetimingErrorBudget.reserve(original),
      budget
    ]);
    check(mixed.spent == budget.spent, "fresh successor windows cannot reset accumulated geometry error");
    var rejected = false;
    try new motionkit.robot.RetimingErrorBudget(reserved, reserved[2] * 2);
    catch (_:Exception) rejected = true;
    check(rejected, "exhausted joint geometry admission refuses");
    rejected = false;
    try motionkit.planner.PathLoweringBudget.select(original, [1e-9, 1e-6, 5e-12]);
    catch (_:Exception) rejected = true;
    check(rejected, "publication cannot enlarge a backend's lowering allowance");
    var tiny = runtime.FloatBits.fromInt64(Int64.ofInt(5));
    var half = motionkit.robot.RetimingErrorBudget.nativeAllowance(tiny);
    var residue = motionkit.robot.RetimingErrorBudget.reserve([tiny]);
    check(half + residue.allowances()[0] == tiny, "subnormal allocation never creates geometry budget");
    var tinySpend = residue.spend(runtime.FloatBits.fromInt64(Int64.ofInt(1)));
    check(tinySpend.spent == runtime.FloatBits.fromInt64(Int64.ofInt(2)),
      "subnormal error accumulation rounds outward by an executed binary64 successor");
  }

  public function testCertifiedPathContext():Void {
    for (mode in 0...8) {
      var blueprint = MachineKitRobotCompiler.compileGantry(new machinekit.gantry
        .Gantry(new machinekit.gantry.GantrySpec(80, 80, 80)),
        0.1,
        0.4);
      var solver = new AxisKinematics(blueprint);
      var ids = [for (joint in blueprint.model.joints) joint.id];
      var scales = [for (_ in ids) 0.0];
      for (axis in blueprint.axes) for (i in 0...axis.jointIds.length) scales[ids.indexOf(axis.jointIds[i])] =
        Math.abs(axis.jointScales[i]);
      var v = [for (joint in blueprint.model.joints) joint.limits.requireVelocity()];
      var a = [for (joint in blueprint.model.joints) joint.limits.requireAcceleration()];
      var j = [for (scale in scales) 10.0 * scale];
      var limits = new ValidationLimits(ids.length,
        Int64.ofInt(blueprint.runtime.revision),
        Int64.ofInt(blueprint.runtime.calibrationRevision));
      for (i in 0...ids.length) {
        limits.velocity(i, v[i]);
        limits.acceleration(i, a[i]);
        limits.jerk(i, j[i]);
      }
      var compiler = new ProgramCompiler(solver,
        limits,
        "work",
        v,
        a,
        j,
        [for (_ in j) "Certified context fixture explicit jerk"],
        StartTolerances.uniform(ids.length, 1e-6, 1e-6, 1e-6),
        new motionkit.planner.AffinePathTiming(1e-9),
        0.01,
        0.5,
        0.005,
        0.02,
        null,
        null,
        [for (scale in scales) 0.5 * scale],
        ids,
        blueprint.model.couplings);
      compiler.publicationClock = new motionkit.robot.PublishedPathClockSettings(0.001, 60, 0.001);
      compiler.maximumPathPlanSeconds = 0.25;
      if (mode >= 6) compiler.shapeJoints([for (_ in ids) motionkit.trajectory.InputShaper.named("zv", 25, 0.01)]);
      compiler.planCheck = new motionkit.robot.PlanCheck(blueprint.model, ids);
      check(compiler.planCheck.checks(), "compiler stop fixture has active machine drive checks");
      var start = [for (_ in ids) 0.0];
      var pose = solver.forward(start);
      var goal = new Transform3(pose.x + 0.04, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw);
      var scheduleCalls = 0;
      if (mode == 3) compiler.pathEventSchedule = (op, offset, last, distances, times, authored) -> {
        scheduleCalls++;
        return [
          new PathEvent(offset + 0.02, "sprayer.enabled", EventValue.Digital(true), 0.01),
          new PathEvent(offset + 0.02001, "sprayer.enabled", EventValue.Digital(false), 0.0001,
            HoldPolicy.SafeWhileHeld),
          new PathEvent(offset + 0.03, "sprayer.enabled", EventValue.Digital(true))
        ];
      };
      var line = new PosePath("work",
        [new PoseLine(new PoseWaypoint(pose, 0.005, 0.02),
        new PoseWaypoint(goal, 0.005, 0.02),
        OrientationPolicy.Interpolated,
        0.1,
        0.002)]);
      var followed = line;
      if (mode == 4) followed = new PosePath("work",
        [
          line.primitives[0],
          new PoseLine(new PoseWaypoint(goal, 0.005, 0.02),
            new PoseWaypoint(new Transform3(goal.x, goal.y + 0.01, goal.z, goal.qx, goal.qy, goal.qz, goal.qw), 0.005,
            0.02),
            OrientationPolicy.Interpolated,
            0.1,
            0.002)
        ]);
      var cornerEnd = new Transform3(goal.x, goal.y + 0.01, goal.z, goal.qx, goal.qy, goal.qz, goal.qw);
      var op = mode == 5 ? MotionOp.MoveL(goal,
        "work", 0.002, Blend.ToleranceBlend(0.002)) : (mode == 0 || mode == 7) ? MotionOp.MoveL(goal,
        "work",
        0.002,
        Blend.ExactStop) : mode == 1
        ? MotionOp.MoveC(new Transform3(pose.x + 0.02, pose.y + 0.01, pose.z, pose.qx, pose.qy, pose.qz, pose.qw),
        goal,
        "work",
        0.002,
        Blend.ExactStop) : MotionOp.FollowPath(followed,
        "work",
        0.002,
        []);
      var operations = [op];
      if (mode == 5) operations.push(MotionOp.MoveL(cornerEnd, "work", 0.002, Blend.ExactStop));
      operations.push(MotionOp.SetOutput("post.enabled", EventValue.Digital(false)));
      var compiled = compiler.compile(new MotionProgram(operations), start, Int64.ofInt(1400));
      var plans = [for (block in compiled.blocks) for (plan in block.plans) plan];
      if (mode == 2 || mode == 4 || mode == 6) check(plans.length > 2,
        "streaming context fixture uses bounded publications");
      else check(plans.length == 1, "whole-path context fixture preserves its publication contract");
      if (mode == 3) check(scheduleCalls == 1, "whole-domain event scheduling retains its single timing call");
      var selected = mode == 6 ? plans.length - 1 : mode == 2 || mode == 4 ? 1 : 0;
      var sources = [for (i in selected...Math.min(plans.length,
        selected + (mode == 2 || mode == 4 ? 3 : 1)).toInt()) plans[i].retain()];
      var plan = sources[0];
      compiled.dispose();
      if (mode == 0) {
        check(plan.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
          == TrajectoryCoreConstants.MK_CHECK_PASSED,
          "J7 source carries a jerk certificate");
        var wire = [for (segment in plan.segments()) new TrajectorySegment(segment.timeFromStartNs,
          segment.durationNs,
          segment.coefficients)];
        var refused = false;
        try {
          new ExecutionPlanSubmission(plan.planId,
            plan.modelRevision,
            plan.calibrationRevision,
            RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
            plan.copyStartPositions(),
            plan.copyStartVelocities(),
            plan.copyStartAccelerations(),
            wire,
            null,
            null,
            plan.copyPositionTolerances(),
            plan.copyVelocityTolerances(),
            plan.copyAccelerationTolerances(),
            true,
            null,
            true,
            null,
            null,
            robotkit.execution.ExecutionPlanPurpose.Program,
            new robotkit.execution.PathClockPolicy(60, Trajectory.nanoseconds(plan.durationSeconds), 0.001));
        } catch (error:Exception) refused = '$error'.indexOf("checked law") >= 0;
        check(refused, "J7 publication refuses a forged jerkUnchecked flag");
      }
      var owned = plan.retainContext();
      check(owned != null && (owned is motionkit.robot.PathExecutionContext),
        "certification retains flat path progress independently of producer retirement");
      if (owned == null) throw "Certification lost its path context";
      var source = cast(owned, motionkit.robot.PathExecutionContext);
      var held = Trajectory.nanoseconds(plan.durationSeconds * 0.25);
      var originalDistance = source.distanceAt(held);
      var settings = new motionkit.robot.PublishedPathClockSettings(0.001, 60, 0.001);
      var restarted = compiler.forWorker().restartPublished(sources, held, settings, plan.planId);
      check(restarted != null, "a retained process suffix has a normal-planner rest start");
      if (restarted == null) throw "Certified context fixture needs a longer retained source";
      var afterOwned = restarted.retainContext() ?? throw new Exception("Restart lost its path context");
      var after = cast(afterOwned, motionkit.robot.PathExecutionContext);
      near(after.distanceAt(Int64.ofInt(0)), originalDistance, "Held restart preserves original path progress", 1e-10);
      var oracleParts:Array<Trajectory> = [];
      for (i in 0...sources.length) {
        var copy = sources[i].copyTrajectory();
        oracleParts.push(copy.sliceTicks(i == 0 ? held : Int64.ofInt(0), copy.durationNanoseconds()));
        copy.dispose();
      }
      var oracle = Trajectory.concatenate(oracleParts);
      for (piece in oracleParts) piece.dispose();
      var ramp = settings.restartBounds();
      var clock = Trajectory.generateStateToState([0.0],
        [0.0],
        [0.0],
        [oracle.durationSeconds()],
        [1.0],
        [ramp.acceleration],
        [ramp.jerk],
        false,
        [sources[sources.length - 1].endsAtRest ? 0.0 : 1.0]);
      for (i in 0...101) {
        var time = restarted.durationSeconds * i / 100;
        var expected = oracle.evaluate(clock.evaluate(time).positions[0]);
        var actual = restarted.evaluate(time);
        for (joint in 0...ids.length) near(actual.positions[joint],
          expected.positions[joint],
          "normal restart follows the actual materialized/shaped polynomial",
          2e-9);
      }
      var future =
        [for (i in 0...sources.length) for (event in sources[i].events) if (i > 0 || Int64.compare(event.timeNs,
        held) > 0) event];
      check(restarted.events.length == future.length, "restart retires consumed events and retains future events once");
      for (i in 0...future.length) check(restarted.events[i].holdPolicy == future[i].holdPolicy,
        "restart preserves each process event hold policy");
      check(restarted.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
        == TrajectoryCoreConstants.MK_CHECK_PASSED,
        "normal restart retains the axis jerk certificate");
      var afterBudget = after.retimingBudget, sourceBudget = source.retimingBudget;
      if (afterBudget == null || sourceBudget == null) throw "Certified source lost its geometry reserve";
      check(after.shaped == source.shaped && afterBudget.spent > sourceBudget.spent,
        "restart retains shaping ownership and accounts its new lowering allowance");
      for (item in sources) item.dispose();
      source.dispose();
      check(after.distanceAt(Trajectory.nanoseconds(restarted.durationSeconds)) >= originalDistance,
        "flat progress survives every original execution-plan owner");
      if (mode == 0) {
        var previous = restarted.retain(), spent = afterBudget.spent;
        for (_ in 0...6) {
          var next = compiler.forWorker().restartPublished([previous],
            Trajectory.nanoseconds(previous.durationSeconds * 0.25),
            settings,
            previous.planId);
          check(next != null, "repeated Held restart retains a finite normal-planner suffix");
          if (next == null) throw "Repeated restart lost its source suffix";
          var nextOwned = next.retainContext() ?? throw new Exception("Repeated restart lost its path context");
          var nextContext = cast(nextOwned, motionkit.robot.PathExecutionContext);
          var nextBudget = nextContext.retimingBudget;
          if (nextBudget == null) throw "Repeated restart lost its geometry reserve";
          check(nextBudget.spent > spent, "each materialized restart spends the inherited geometry reserve");
          spent = nextBudget.spent;
          for (limit in nextBudget.allowances()) check(spent <= limit,
            "repeated resumes never exceed any joint's original reserve");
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

  public function testProgramEndpointHoldResume():Void {
    testProgramPathControl(true);
  }

  public function testProgramPathControl(?endpoint:Bool = false):Void {
    var exportDirectory = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_EXPORT");
    var curveConfig = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_CURVED_CONFIG");
    var curve = curveConfig == null ? null : new RouterControlFixture(curveConfig);
    var requestOnArc = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_ARC_REQUEST") == "1";
    if (requestOnArc && curve == null) throw "Arc request needs the curved router fixture";
    var nativeShaper = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_NATIVE_SHAPER");
    if (curve != null) nativeShaper = curve.shapeKind == "none" ? null : curve.shapeKind;
    if (nativeShaper != null
      && nativeShaper != "zv" && nativeShaper != "zvd") throw "Native path-control shaper must be zv or zvd";
    var requestOffsetMs = curve == null ? 0 : 1500;
    var requestOffset = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_START_MS");
    if (requestOffset != null) {
      var parsed = (switch Int.parse(requestOffset.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (curve == null
        || parsed == null || parsed < 0 || parsed > 4000) throw "Curved request offset must be 0–4000 owner ticks";
      requestOffsetMs = parsed;
    }
    var resumeFeed = 0.75;
    var resumeFeedText = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_RESUME_FEED");
    if (resumeFeedText != null) {
      var parsed = Float.parse(resumeFeedText.trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(parsed) || parsed <= 0 || parsed > 1) throw "Path-control resume feed must be in (0,1]";
      resumeFeed = parsed;
    }
    var postOverrideTicks = 20;
    var postOverride = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_POST_OVERRIDE_MS");
    if (postOverride != null) {
      var parsed = (switch Int.parse(postOverride.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 0 || parsed > 100) throw "Post-override hold delay must be 0–100 owner ticks";
      postOverrideTicks = parsed;
    }
    var starvation = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_STARVATION") == "1";
    if (curve != null && starvation) throw "Curved history fixture does not select withheld-window starvation";
    var hostTicks = starvation ? 20 : 1;
    var phases = starvation ? [0] : [200];
    var frame = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_FRAME_MS");
    if (frame != null) {
      var parsed = (switch Int.parse(frame.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 1 || parsed > 50) throw "Path-control host update must be 1–50 owner ticks";
      hostTicks = parsed;
    }
    var stride = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_PHASE_STRIDE");
    if (stride != null) {
      var parsed = (switch Int.parse(stride.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 1 || parsed > 1000) throw "Path-control phase stride must be 1–1000 owner ticks";
      phases = [for (tick in 0...1001) if (tick % parsed == 0 || tick >= 995) tick];
    }
    var selectedPhase = std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_PHASE");
    if (selectedPhase != null) {
      var parsed = (switch Int.parse(selectedPhase.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 0 || parsed > 1000) throw "Path-control phase must be an owner tick in [0,1000]";
      phases = [parsed];
    }
    if (endpoint && (starvation || curve != null
      || nativeShaper != null)) throw "Endpoint runner regression uses its ordinary unconfigured fixture";
    for (shaped in (curve != null ? [curve.shapeKind != "none"] : nativeShaper == null ? [false, true]
      : [true])) for (rapidRequests in (exportDirectory != null || endpoint || curve != null || starvation ? [false] : [
        false,
        true
      ])) for (movingOverride in (exportDirectory != null || endpoint || starvation ? [false] : [
        false,
        true
      ])) for (requestPhase in (exportDirectory == null ? phases : [0])) {
      var blueprint = curve != null ? curve.blueprint() : MachineKitRobotCompiler.compileGantry(new machinekit.gantry
        .Gantry(new machinekit.gantry.GantrySpec(80, 80, 80)),
        0.1,
        0.4);
      if (curve == null) {
        var modelIds = [for (joint in blueprint.model.joints) joint.id];
        for (axis in blueprint.axes) for (i in 0...axis.jointIds.length) {
          var joint = blueprint.model.joints[modelIds.indexOf(axis.jointIds[i])];
          var maximum = 10 * Math.abs(axis.jointScales[i]);
          var source = "Synthetic published runner fixture, not a hardware rating";
          joint.limits.setJerk(maximum, source);
          // The binding recomputes effective caps from the mechanical snapshot.
          // State this synthetic drive claim there as well as in its current cap.
          if (joint.mechanicalLimits != null) joint.mechanicalLimits.setJerk(maximum, source);
        }
        var deployed = robotkit.runtime.RobotRuntimeCompiler.compile(blueprint.model,
          new robotkit.profile.RobotProfile(),
          blueprint.runtime.revision,
          blueprint.runtime.calibrationRevision);
        blueprint = new motionkit.robot.MotionSystemBlueprint(blueprint.model,
          deployed,
          blueprint.axes,
          blueprint.fixedTimestepSeconds);
      }
      blueprint.runtime.ownerPeriodNs = Int64.ofInt(1000000);
      blueprint.runtime.channels.push(new ProcessChannelDeclaration("flow.enabled", ProcessEventValue.Digital(false)));
      var harness = new SimulationHarness(0.001);
      var runtime = harness.simulation.addRobot(blueprint.runtime);
      if (curve != null && curve.placement.origin.any(value -> value != 0)) {
        harness.simulation.setJointPositions(0, curve.placement.origin);
        harness.step(Int64.ofInt(0));
      }
      var ids = [for (joint in blueprint.model.joints) joint.id];
      var robot = new PublicationObservingRobot("program-path-control",
        runtime,
        blueprint.model.name,
        [for (link in blueprint.model.links) link.name],
        ids);
      var tick = 0;
      // The Cartesian timing fixture starts at its declared fixed origin;
      // the physical gantry fixture still performs its normal switch homing.
      try tick = curve == null ? homeGantryFixture(blueprint, runtime, harness, robot) + 1 : 1;
      catch (error:Exception) {
        harness.dispose();
        throw error;
      }
      var solver = new AxisKinematics(blueprint);
      var scales = [for (_ in ids) 0.0];
      for (axis in blueprint.axes) for (i in 0...axis.jointIds.length) scales[ids.indexOf(axis.jointIds[i])] =
        Math.abs(axis.jointScales[i]);
      var v = [for (joint in blueprint.model.joints) joint.limits.requireVelocity()];
      var a = [for (joint in blueprint.model.joints) joint.limits.requireAcceleration()];
      var j = curve == null ? [for (scale in scales) 10.0 * scale] : curve.jerks.copy();
      var limits = new ValidationLimits(ids.length,
        Int64.ofInt(blueprint.runtime.revision),
        runtime.snapshot().calibrationRevision);
      for (i in 0...ids.length) {
        limits.velocity(i, v[i]);
        limits.acceleration(i, a[i]);
        limits.jerk(i, curve == null ? j[i] : curve.driveJerks[i]);
      }
      if (curve != null) {
        curve.claimContinuity(limits);
        for (i in 0...ids.length) limits.position(i, -0.5, 3.5);
      }
      var loweringTolerance = curve == null ? 1e-9 : 1e-6;
      var timing = new motionkit.planner.AffinePathTiming(loweringTolerance);
      if (shaped && nativeShaper != null) timing = new motionkit.planner.AffinePathTiming(loweringTolerance,
        curve == null ? null : solver.affineMap(),
        motionkit.trajectory.InputShaper.named(nativeShaper,
        curve == null ? 25 : curve.frequencyHz,
        curve == null ? 0.01 : curve.dampingRatio).impulses);
      var compiler = new ProgramCompiler(solver,
        limits,
        "work",
        v,
        a,
        j,
        [for (_ in ids) curve == null ? "Program path-control fixture explicit jerk" : curve.jerkSource],
        StartTolerances.uniform(ids.length, curve == null ? 1e-6 : 1e-8, 1e-6, 1e-6),
        timing,
        curve == null ? 0.01 : 0.005,
        0.5,
        curve == null ? 0.005 : 1e-6,
        curve == null ? 0.02 : 1e-6,
        null,
        null,
        [for (scale in scales) 0.5 * scale],
        ids,
        blueprint.model.couplings,
        0.001);
      compiler.maximumPathPlanSeconds = exportDirectory != null
        || curve != null || starvation || movingOverride ? 1.0 : 0.25;
      compiler.planCheck = new motionkit.robot.PlanCheck(blueprint.model, ids);
      if (shaped
        && nativeShaper == null) compiler.shapeJoints([for (_ in ids) motionkit.trajectory.InputShaper.named("zv",
        25,
        0.01)]);
      var motion = new ManipulatorMotion(robot,
        compiler,
        _ -> null,
        () -> runtime.pollEvents(),
        null,
        null,
        null,
        new motionkit.robot.PublishedPathClockSettings(blueprint.ownerPeriodSeconds(), 60, 0.001));
      try {
        var initial = [for (i in 0...ids.length) robot.snapshot().setpointPositions.get(i)];
        if (curve != null) for (i in 0...3) near(initial[i],
          curve.placement.origin[i],
          "router initial physical pose reaches the ordinary runtime snapshot",
          1e-12);
        var pose = solver.forward(initial);
        var goal = new Transform3(pose.x
          + (curve == null ? 0.04 : curve.placement.entry == "rapid-x" ? 0.3 * curve.placement.xSign : 0),
          pose.y,
          pose.z,
          pose.qx,
          pose.qy,
          pose.qz,
          pose.qw);
        var path:PosePath;
        var fixtureDescription:JsonValue = JsonValue.Null;
        if (curve == null) path = new PosePath("work",
          [new PoseLine(new PoseWaypoint(pose, 0.005, 0.02),
          new PoseWaypoint(goal, 0.005, 0.02),
          OrientationPolicy.Interpolated,
          0.1,
          0.01)]);
        else {
          var fixture = RouterContourFixture.build(curve.placement.entry,
            curve.placement.xOffset(),
            curve.placement.origin[1],
            curve.placement.xSign,
            curve.placement.ySign,
            curve.placement.origin[2]);
          path = fixture.path;
          fixtureDescription = PublishedSourceExport.obj([
            new JsonField("placement", curve.placement.describe()),
            new JsonField("geometry", PublishedSourceExport.describeGeometry(fixture.authored)),
            new JsonField("arcs", JsonValue.Integer(Int64.ofInt(fixture.arcs))),
            new JsonField("blends", JsonValue.Integer(Int64.ofInt(fixture.blends))),
            new JsonField("entryDistanceM", JsonValue.Number(curve.placement.entry == "rapid-x" ? 0.3 : 0.0)),
            new JsonField("planeZ", JsonValue.Number(curve.placement.origin[2]))
          ]);
        }
        var program = new MotionProgram([
          MotionOp.FollowPath(path,
            "work",
            curve == null ? 0.01 : 40 / 60,
            [new PathEvent(0, "flow.enabled", EventValue.Digital(true), 0, HoldPolicy.RestoreOnResume)]),
          MotionOp.SetOutput("flow.enabled", EventValue.Digital(false))
        ]);
        var exported:Array<JsonValue> = [];
        if (exportDirectory
          != null) robot.publicationObserver = value -> exported.push(PublishedSourceExport.capture(value));
        if (starvation) {
          // Publish only the real compiler's first checked moving window and
          // model a worker delivering nothing further. Retain the generating
          // program/geometry in its source context, without a test runtime or
          // an alternate stopping implementation.
          var complete = compiler.compile(program, initial, Int64.ofInt(1));
          var blocks = complete.takeBlocks(), block = blocks[0], first = block.plans[0];
          check(!first.endsAtRest, "starvation fixture starts on a continuous publication");
          var only = new motionkit.robot.ProgramBlock([first],
            [block.opIndices[0]],
            null,
            [block.pathLengths[0]],
            [block.pathDistances[0]],
            [block.pathTimes[0]]);
          for (owned in blocks) for (plan in owned.plans) if (plan != first) plan.dispose();
          motion.runCompiled(new motionkit.robot.CompiledProgram([only], []));
          var stalled = @:privateAccess motion.planner;
          if (stalled == null) throw "Starvation fixture lost its publication owner";
          @:privateAccess stalled.blocks.blocks[0].complete = false;
          @:privateAccess stalled.blocks.done = false;
          @:privateAccess motion.waitForPlanning = false;
        } else motion.run(program);
        check(motion.failure == null,
          'path-control program starts through ordinary bounded planning: ${motion.failure}');
        var programStartTick = tick;
        function stepOwner():Void {
          if (tick % hostTicks == 0) motion.update(hostTicks * 0.001);
          harness.step(Int64.ofInt(tick++));
        }
        if (exportDirectory != null) {
          for (_ in 0...(curve == null ? 15000 : 50000)) {
            stepOwner();
            check(motion.failure == null, 'source export preserves ordinary production execution: ${motion.failure}');
            if (motion.completed) break;
          }
          check(motion.completed && exported.length > 0, "source export completes actual admitted publications");
          // Use the same authored layout/binding as the app, rather than
          // inventing a step density or a motor-space map for serial replay.
          var referenced =
            robotkit.model.RobotModelCodec.decode(robotkit.model.RobotModelCodec.encode(blueprint.model));
          // Homing already completed on the ordinary fixture. This capture
          // qualifies referenced path execution, not switch-input deployment.
          referenced.switches.truncate(0);
          var binding = curve == null ? robotkit.device.DeviceBinding.bind(referenced,
            robotkit.device.DeviceLayout.forActuators(referenced),
            40000) : null;
          var bound = binding == null ? blueprint.runtime : robotkit.runtime.RobotRuntimeCompiler.compile(binding.model,
            new robotkit.profile.RobotProfile(),
            blueprint.runtime.revision,
            blueprint.runtime.calibrationRevision);
          var actuators = binding == null ? [] : binding.virtualActuators();
          var sourceCycleSeconds = (tick - programStartTick) * 0.001;
          var report = PublishedSourceExport.obj([
            new JsonField("schema", JsonValue.Text("motionkit-published-source-v2")),
            new JsonField("shaped", JsonValue.Bool(shaped)),
            new JsonField("fixture", fixtureDescription),
            new JsonField("linkCount", JsonValue.Integer(Int64.ofInt(bound.linkCount))),
            new JsonField("frameCount", JsonValue.Integer(Int64.ofInt(bound.frameCount))),
            new JsonField("collisionApproximation", JsonValue.Integer(Int64.ofInt(bound.collisionApproximation))),
            new JsonField("links", JsonValue.List([for (link in bound.links) PublishedSourceExport.obj([
              new JsonField("mass", JsonValue.Number(link.mass)),
              new JsonField("centerOfMass", PublishedSourceExport.floats(link.centerOfMass)),
              new JsonField("inertiaTensor", PublishedSourceExport.floats(link.inertiaTensor))
            ])])),
            new JsonField("ownerPeriodNs", JsonValue.Text(Int64.toStr(blueprint.runtime.ownerPeriodNs))),
            new JsonField("maximumPathPlanSeconds",
              compiler.maximumPathPlanSeconds == null
              ? JsonValue.Null : JsonValue.Number(compiler.maximumPathPlanSeconds)),
            new JsonField("sourceCycleSeconds", JsonValue.Number(sourceCycleSeconds)),
            new JsonField("binding", JsonValue.Text(binding == null
              ? "Native host Cartesian executor; no actuator/device binding claimed"
              : "DeviceBinding.bind(referenced model, DeviceLayout.forActuators(model), 40000)")),
            new JsonField("switchScope", JsonValue.Text("excluded after completed homing; referenced motion only")),
            new JsonField("joints", JsonValue.List([for (joint in bound.joints) PublishedSourceExport.obj([
              new JsonField("joint", JsonValue.Integer(Int64.ofInt(joint.joint))),
              new JsonField("type", JsonValue.Integer(Int64.ofInt(joint.type))),
              new JsonField("parentLink", JsonValue.Integer(Int64.ofInt(joint.parentLink))),
              new JsonField("childLink", JsonValue.Integer(Int64.ofInt(joint.childLink))),
              new JsonField("parentFramePosition", PublishedSourceExport.floats(joint.parentFramePosition)),
              new JsonField("parentFrameRotation", PublishedSourceExport.floats(joint.parentFrameRotation)),
              new JsonField("childFramePosition", PublishedSourceExport.floats(joint.childFramePosition)),
              new JsonField("childFrameRotation", PublishedSourceExport.floats(joint.childFrameRotation)),
              new JsonField("axis", PublishedSourceExport.floats(joint.axis)),
              new JsonField("servoStiffness", JsonValue.Number(joint.servoStiffness)),
              new JsonField("servoDamping", JsonValue.Number(joint.servoDamping)),
              new JsonField("reflectedInertia", JsonValue.Number(joint.reflectedInertia)),
              new JsonField("lower", JsonValue.Number(joint.lowerLimit)),
              new JsonField("upper", JsonValue.Number(joint.upperLimit)),
              new JsonField("velocity", PublishedSourceExport.nullableFloat(joint.maxRate)),
              new JsonField("acceleration", PublishedSourceExport.nullableFloat(joint.maxAcceleration)),
              new JsonField("jerk", PublishedSourceExport.nullableFloat(joint.maxJerk))
            ])])),
            new JsonField("couplings", JsonValue.List([for (coupling in bound.couplings) PublishedSourceExport.obj([
              new JsonField("leader", JsonValue.Integer(Int64.ofInt(coupling.leader))),
              new JsonField("follower", JsonValue.Integer(Int64.ofInt(coupling.follower))),
              new JsonField("ratio", JsonValue.Number(coupling.ratio)),
              new JsonField("offset", JsonValue.Number(coupling.offset))
            ])])),
            new JsonField("actuators", JsonValue.List([for (actuator in actuators) PublishedSourceExport.obj([
              new JsonField("id", JsonValue.Text(actuator.id)),
              new JsonField("joint", JsonValue.Integer(Int64.ofInt(actuator.jointIndex))),
              new JsonField("ratio", JsonValue.Number(actuator.ratio)),
              new JsonField("offset", JsonValue.Number(actuator.offset)),
              new JsonField("stepsPerUnit", JsonValue.Number(actuator.stepsPerUnit)),
              new JsonField("minStepTicks", JsonValue.Integer(Int64.ofInt(actuator.minStepTicks))),
              new JsonField("directionSetupTicks", JsonValue.Integer(Int64.ofInt(actuator.directionSetupTicks))),
              new JsonField("skewBound", JsonValue.Number(actuator.skewBound)),
              new JsonField("feedbackJoint", JsonValue.Integer(Int64.ofInt(actuator.feedbackJointIndex))),
              new JsonField("feedbackRatio", JsonValue.Number(actuator.feedbackRatio)),
              new JsonField("feedbackOffset", JsonValue.Number(actuator.feedbackOffset))
            ])])),
            new JsonField("channels", JsonValue.List([PublishedSourceExport.obj([
              new JsonField("id", JsonValue.Text("flow.enabled")),
              new JsonField("kind", JsonValue.Integer(Int64.ofInt(1))),
              new JsonField("safeDigital", JsonValue.Integer(Int64.ofInt(0)))
            ])])),
            new JsonField("plans", JsonValue.List(exported))
          ]);
          Files.createDirectory(exportDirectory).unwrap();
          var destination = exportDirectory + "/source-" + (shaped ? "shaped" : "unshaped") + ".json";
          var payload = Json.print(report, "  ") + "\n";
          Files.writeText(destination, payload).unwrap();
          println("PUBLISHED_SOURCE_EXPORT " + Json.print(PublishedSourceExport.obj([
            new JsonField("path", JsonValue.Text(destination)),
            new JsonField("sha256", JsonValue.Text(Sha256.digest(Bytes.ofString(payload)).toHex())),
            new JsonField("plans", JsonValue.Integer(Int64.ofInt(exported.length))),
            new JsonField("cycleSeconds", JsonValue.Number(sourceCycleSeconds))
          ])));
          check(motion.shutdownPlanning() == 0, "exported source retires its planning worker");
          harness.dispose();
          continue;
        }
        if (endpoint) {
          var reached = false;
          for (_ in 0...10000) {
            stepOwner();
            check(motion.failure == null && !motion.completed, "endpoint hold reaches its final moving publication");
            var active = @:privateAccess motion.executor.plan;
            var elapsed = @:privateAccess motion.executor.elapsedSeconds;
            if (active != null && active.endsAtRest
              && active.durationSeconds - elapsed <= 0.012 && active.durationSeconds - elapsed > 0.010) {
              reached = true;
              break;
            }
          }
          check(reached, "endpoint request leaves a valid anchor inside the final publication");
        } else if (requestOnArc && curve != null) {
          var reached = false;
          for (_ in 0...30000) {
            stepOwner();
            check(motion.failure == null && !motion.completed, "arc request reaches the curved cutting section");
            var position = robot.snapshot().setpointPositions;
            if (curve.placement.onFirstArc(position.toArray())) {
              reached = true;
              break;
            }
          }
          check(reached, "operator request is anchored inside the first authored arc");
          for (_ in 0...requestPhase) stepOwner();
        } else for (_ in 0...(requestOffsetMs + requestPhase)) {
          stepOwner();
        }
        var requestAnchorMs = tick - programStartTick;
        var requestAnchorPosition = robot.snapshot().setpointPositions.toArray();
        var overrideRequestWallSeconds = 0.0;
        if (movingOverride) {
          var overrideBegan = std.time.Clock.unixTime();
          motion.setSpeedOverride(0.5);
          overrideRequestWallSeconds = std.time.Clock.unixTime() - overrideBegan;
          motion.update(0.001);
          harness.step(Int64.ofInt(tick++));
          for (_ in 0...postOverrideTicks) {
            stepOwner();
            check(motion.failure == null, 'moving override preserves certified execution: ${motion.failure}');
            check(motion.session.state == Running, "moving override never enters Holding or Held");
          }
          motion.update(0.001);
          check(motion.progress().pathDistance >= 0 && motion.progress().pathDistance <= path.length() + 1e-10,
            "executor override keeps progress in the original materialized path domain");
          check(switch runtime.channelValue("flow.enabled") {
            case Digital(enabled):
              enabled;
            case _:
              false;
          }, "moving override preserves the running process latch");
          if (rapidRequests) {
            motion.setSpeedOverride(0.75);
            motion.setSpeedOverride(1.25);
            for (_ in 0...20) {
              stepOwner();
              check(motion.failure == null, 'superseding moving override stays healthy: ${motion.failure}');
              check(motion.session.state == Running, "superseding moving override keeps the path running");
            }
          }
        }
        var requestTick = tick, began = std.time.Clock.unixTime();
        if (!starvation) motion.hold();
        var holdRequestWallSeconds = std.time.Clock.unixTime() - began;
        for (_ in 0...2000) {
          stepOwner();
          check(motion.failure == null, 'certified program hold stays healthy: ${motion.failure}');
          if (motion.session.state == Held) break;
        }
        check(motion.session.state == Held, "program reaches Held after its certified brake and process handover");
        if (starvation) check(motion.planningStarved && motion.failure == null,
          "missing successor triggers a certified path hold before runtime underflow");
        check(motion.progress().op == 0
          && motion.progress().pathDistance > 0 && motion.progress().pathDistance <= path.length() + 1e-10,
          "held program retains original operation and path progress after old look-ahead retirement");
        if (endpoint) near(motion.progress().pathDistance,
          path.length(),
          "endpoint brake consumes the final path distance before empty-suffix resume",
          1e-8);
        else check(motion.progress().pathDistance < path.length(), "ordinary hold retains a nonempty path suffix");
        check(switch runtime.channelValue("flow.enabled") {
          case Digital(enabled):
            !enabled;
          case _:
            false;
        }, "certified rest applies the process hold policy");
        var emptyEndpointSuffix = false;
        if (endpoint) {
          var heldSource = @:privateAccess motion.executor.heldSource();
          check(heldSource != null, "near-end runner HOLD retains its physical source owner");
          if (heldSource == null) throw "Endpoint fixture lost its physical Held source";
          emptyEndpointSuffix = heldSource.plan.endsAtRest && Int64.compare(heldSource.timeNs,
            Trajectory.nanoseconds(heldSource.plan.durationSeconds)) == 0;
          println("PROGRAM_ENDPOINT_HELD " + Json.print(PublishedSourceExport.obj([
            new JsonField("shaped", JsonValue.Bool(shaped)),
            new JsonField("emptySuffix", JsonValue.Bool(emptyEndpointSuffix)),
            new JsonField("distance", JsonValue.Number(motion.progress().pathDistance)),
            new JsonField("length", JsonValue.Number(path.length()))
          ])));
        }
        var heldTick = tick;
        var heldPositions = robot.snapshot().setpointPositions.toArray();
        for (_ in 0...20) {
          stepOwner();
        }
        for (i in 0...ids.length) near(robot.snapshot().setpointPositions.get(i),
          heldPositions[i],
          "held program does not advance its path",
          1e-10);
        if (rapidRequests) {
          // Start preparing a resume revision while the executor remains Held,
          // then supersede it before its first publication can be admitted.
          motion.resume();
          motion.update(0.001);
          motion.hold();
          motion.setSpeedOverride(0.5);
          motion.resume();
          motion.update(0.001);
          motion.setSpeedOverride(0.75);
          motion.hold();
          for (_ in 0...5) {
            stepOwner();
          }
          check(motion.session.state == Held,
            "rapid requests retire unpublished resume revisions without releasing Held");
          for (i in 0...ids.length) near(robot.snapshot().setpointPositions.get(i),
            heldPositions[i],
            "cancelled resume revisions preserve certified rest",
            1e-10);
        }
        motion.setSpeedOverride(resumeFeed);
        motion.resume();
        for (_ in 0...(curve == null ? 10000 : 50000)) {
          stepOwner();
          check(motion.failure == null, 'original-path program resume stays healthy: ${motion.failure}');
          if (emptyEndpointSuffix) check(switch runtime.channelValue("flow.enabled") {
            case Digital(enabled):
              !enabled;
            case _:
              false;
          }, "endpoint resume never re-enables the completed process output");
          if (motion.completed) break;
        }
        check(motion.completed, "resumed worker completes the original program");
        var finalPose = solver.forward(robot.snapshot().setpointPositions.toArray());
        near(finalPose.x, goal.x, "program resume reaches its original geometric endpoint", 1e-7);
        near(finalPose.y, goal.y, "program resume reaches its original geometric endpoint in Y", 1e-7);
        var terminalEvents = 0, restores = 0;
        for (event in motion.firedEvents()) {
          if (event.cause == RobotKitRuntimeConstants.RK_EVENT_RESUME_RESTORE) restores++;
          if (event.cause == RobotKitRuntimeConstants.RK_EVENT_SCHEDULED) switch event.value {
            case Digital(enabled):
              if (!enabled) terminalEvents++;
            case _:
          }
        }
        // The terminal SetOutput(Keep) already owns the channel at an
        // endpoint hold. It must not restore the earlier active-path latch.
        check(terminalEvents == 1 && restores == (emptyEndpointSuffix ? 0 : 1),
          'resumed program retains terminal/process ownership: endpoint=$endpoint scheduled=$terminalEvents restores=$restores');
        println("PROGRAM_PATH_CONTROL " + Json.print(PublishedSourceExport.obj([
          new JsonField("shaped", JsonValue.Bool(shaped)),
          new JsonField("endpoint", JsonValue.Bool(endpoint)),
          new JsonField("rapidRequests", JsonValue.Bool(rapidRequests)),
          new JsonField("movingOverride", JsonValue.Bool(movingOverride)),
          new JsonField("shapingOwner",
            JsonValue.Text(shaped ? (nativeShaper == null ? "joint-zv" : "scalar-" + nativeShaper) : "none")),
          new JsonField("curved", JsonValue.Bool(curve != null)),
          new JsonField("curveConfigSha256",
            curve == null ? JsonValue.Null : JsonValue.Text(curve.configSha256)),
          new JsonField("requestOffsetMs", JsonValue.Integer(Int64.ofInt(requestOffsetMs))),
          new JsonField("requestOnArc", JsonValue.Bool(requestOnArc)),
          new JsonField("requestAnchorMs", JsonValue.Integer(Int64.ofInt(requestAnchorMs))),
          new JsonField("requestAnchorPosition", PublishedSourceExport.floats(requestAnchorPosition)),
          new JsonField("postOverrideMs", JsonValue.Integer(Int64.ofInt(postOverrideTicks))),
          new JsonField("terminalPosition", PublishedSourceExport.floats([goal.x, goal.y, goal.z])),
          new JsonField("fixture", fixtureDescription),
          new JsonField("requestPhase", JsonValue.Integer(Int64.ofInt(requestPhase))),
          new JsonField("resumeFeedOverride", JsonValue.Number(resumeFeed)),
          new JsonField("starvation", JsonValue.Bool(starvation)),
          new JsonField("hostUpdateSeconds", JsonValue.Number(hostTicks * 0.001)),
          new JsonField("publicationSeconds",
            compiler.maximumPathPlanSeconds == null
            ? JsonValue.Null : JsonValue.Number(compiler.maximumPathPlanSeconds)),
          new JsonField("overrideRequestWallSeconds", JsonValue.Number(overrideRequestWallSeconds)),
          new JsonField("holdRequestWallSeconds", JsonValue.Number(holdRequestWallSeconds)),
          new JsonField("timeToHeldSeconds",
            starvation ? JsonValue.Null : JsonValue.Number((heldTick - requestTick) * 0.001)),
          new JsonField("starvationProgramToHeldSeconds",
            starvation ? JsonValue.Number((heldTick - programStartTick) * 0.001) : JsonValue.Null),
          new JsonField("completionChecked", JsonValue.Bool(true)),
          new JsonField("cycleSeconds", JsonValue.Number((tick - programStartTick) * 0.001)),
          new JsonField("ownerPeriodSeconds", JsonValue.Number(0.001))
        ])));
        check(motion.shutdownPlanning() == 0, "path-control worker retires before simulation teardown");
      } catch (error:Exception) {
        motion.shutdownPlanning();
        harness.dispose();
        throw error;
      }
      harness.dispose();
    }
  }

  public function testProgramStartTolerances():Void {
    var blueprint =
      MachineKitRobotCompiler.compileGantry(new machinekit.gantry.Gantry(new machinekit.gantry.GantrySpec(80, 80, 80)),
      0.1,
      0.4);
    var solver = new AxisKinematics(blueprint);
    var model = blueprint.model;
    var ids = [for (joint in model.joints) joint.id];
    var simulationHarness = new SimulationHarness(0.01);
    var runtime = simulationHarness.simulation.addRobot(blueprint.runtime);
    var fixtureRobot = new robotkit.simulation.SimulatedRobot("start-tolerances",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    homeGantryFixture(blueprint, runtime, simulationHarness, fixtureRobot);
    var count = ids.length;
    var scales = [for (_ in ids) 0.0];
    for (axis in blueprint.axes) for (slot in 0...axis.jointIds.length) scales[ids.indexOf(axis.jointIds[slot])] =
      Math.abs(axis.jointScales[slot]);
    var speeds = [for (joint in model.joints) joint.limits.requireVelocity()];
    var accelerations = [for (joint in model.joints) joint.limits.requireAcceleration()];
    var jerks = [for (scale in scales) 10.0 * scale];
    var limits = new ValidationLimits(count,
      Int64.ofInt(blueprint.runtime.revision),
      runtime.snapshot().calibrationRevision);
    for (joint in 0...count) {
      var bound = model.joints[joint].limits;
      limits.position(joint, bound.lower, bound.upper);
      limits.velocity(joint, speeds[joint]);
      limits.acceleration(joint, accelerations[joint]);
      limits.jerk(joint, jerks[joint]);
    }
    var rejectedLength = false;
    try new ProgramCompiler(solver,
      limits,
      "work",
      speeds,
      accelerations,
      jerks,
      [for (_ in jerks) "ProgramTests explicit scenario jerk input"],
      new StartTolerances([0.00001], [for (_ in ids) 0.02], [for (_ in ids) 0.02])) catch (_:Exception) rejectedLength =
      true;
    check(rejectedLength, "program compiler rejects incomplete start tolerances");
    var rejectedNegative = false;
    try new StartTolerances([0.00001,
      -1.0, 0.00001], [0.02, 0.02, 0.02], [0.02, 0.02, 0.02]) catch (_:Exception) rejectedNegative = true;
    check(rejectedNegative, "program compiler rejects negative start tolerances");
    var rejectedNonfinite = false;
    try new StartTolerances([0.00001,
      Math.NaN, 0.00001], [0.02, 0.02, 0.02], [0.02, 0.02, 0.02]) catch (_:Exception) rejectedNonfinite = true;
    check(rejectedNonfinite, "program compiler rejects non-finite start tolerances");

    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      speeds,
      accelerations,
      jerks,
      [for (_ in jerks) "ProgramTests explicit scenario jerk input"],
      new StartTolerances([for (scale in scales) 0.00001 * scale],
      [for (scale in scales) 0.02 * scale],
      [for (scale in scales) 0.02 * scale]),
      null,
      0.01,
      0.5,
      0.005,
      0.02,
      null,
      null,
      [for (scale in scales) 0.5 * scale],
      ids,
      model.couplings);
    var start = [for (_ in ids) 0.0], goal = start.copy();
    for (slot in 0...blueprint.axes[0].jointIds.length) {
      var joint = ids.indexOf(blueprint.axes[0].jointIds[slot]);
      start[joint] = blueprint.axes[0].jointScales[slot] * 0.001;
      goal[joint] = blueprint.axes[0].jointScales[slot] * 0.01;
    }
    var compiled = compiler.compile(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal), new MotionOptions(),
      Blend.ExactStop)]),
      start,
      Int64.ofInt(812));
    var plan = compiled.blocks[0].plans[0];
    near(plan.copyPositionTolerances()[0], 0.00001, "program compiler preserves tight start position tolerance", 1e-12);
    var segments = [for (segment in plan.segments()) new TrajectorySegment(segment.timeFromStartNs,
      segment.durationNs,
      segment.coefficients)];
    var submission = new ExecutionPlanSubmission(plan.planId,
      plan.modelRevision,
      plan.calibrationRevision,
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
      plan.copyStartPositions(),
      plan.copyStartVelocities(),
      plan.copyStartAccelerations(),
      segments,
      null,
      null,
      plan.copyPositionTolerances(),
      plan.copyVelocityTolerances(),
      plan.copyAccelerationTolerances());
    var rejectedAtRuntime = false;
    try fixtureRobot.submit(robotkit.core.RobotCommand.ExecutionPlan(submission)) catch (error:Exception) {
      if ((error is RobotRuntimeError)) {
        var nativeError = cast(error, RobotRuntimeError);
        rejectedAtRuntime = nativeError.status == RobotKitRuntimeConstants.RK_ERROR_INVALID_STATE;
        if (!rejectedAtRuntime) throw error;
      }
    }
    check(rejectedAtRuntime, "runtime rejects compiled program whose start exceeds tight tolerance");
    simulationHarness.dispose();
    compiled.dispose();

  }

  /** D3: a 7-axis arm keeps its swivel point by point, and a path picks and smooths it as a whole. */
  public function testRedundantArmPaths():Void {
    var fixture = buildSevenAxisArmFixture();
    var arm = fixture.arm;
    check(arm.redundant(), "a 7-axis arm has a swivel by default");
    var start = [0.3, 0.6, 0.5, -1.2, 0.3, 0.8, 0.2];
    var swivel = arm.swivelAngle(start);
    check(Math.isFinite(swivel), 'the swivel is defined at the start ($swivel)');
    var pose = arm.tcpPose(start);
    var turned = arm.solve(pose, start, new robotkit.manipulation.IkOptions().atSwivel(swivel + 0.5));
    check(turned.converged, "the same tool pose solves at another swivel");
    near(arm.swivelAngle(turned.q), swivel + 0.5, "the arm turns to the asked swivel", 1e-3);
    var reached = arm.tcpPose(turned.q).translation();
    near(reached.x, pose.translation().x, "the tool stays put while the elbow turns (x)", 1e-4);
    near(reached.z, pose.translation().z, "the tool stays put while the elbow turns (z)", 1e-4);

    // Point by point, the elbow no longer drifts with each solve.
    var solver = new ManipulatorKinematics(arm, 1e-8);

    // A joint rate for a tool twist moves the swivel exactly at the asked rate.
    var askedSwivelRate = 0.7;
    var twist = new motionkit.kinematics.Twist6(0.05, 0.0, -0.02, 0.0, 0.1, 0.0);
    var rate = solver.solveDifferential(start, twist, [askedSwivelRate], null);
    check(rate != null, "a 7-axis arm has a joint rate for a tool twist");
    if (rate == null) throw "expected joint rate for tool twist";
    var tool = arm.tcpJacobian(start), wanted = twist.toArray();
    for (row in 0...6) {
      var made = 0.0;
      for (j in 0...7) made += tool[row * 7 + j] * rate[j];
      near(made, wanted[row], 'the rate makes the twist (row $row)', 1e-9);
    }
    var gradient = arm.swivelJacobian(start);
    if (gradient == null) throw "expected swivel Jacobian";
    var swivelRate = 0.0;
    for (j in 0...7) swivelRate += gradient[j] * rate[j];
    near(swivelRate, askedSwivelRate, "the swivel moves at the asked rate", 1e-9);
    var step = 1e-6;
    near(gradient[3],
      (arm.swivelAngle([for (j in 0...7) j == 3 ? start[j] + step
      : start[j]]) - arm.swivelAngle([for (j in 0...7) j == 3 ? start[j] - step : start[j]])) / (2 * step),
      "the swivel Jacobian is the angle's derivative",
      1e-5);
    var tolerance = new IkTolerance();
    var startPose = solver.forward(start);
    var q = start, drift = 0.0;
    for (i in 1...21) {
      var target = new Transform3(startPose.x,
        startPose.y + 0.01 * i,
        startPose.z,
        startPose.qx,
        startPose.qy,
        startPose.qz,
        startPose.qw);
      var solved = solver.solvePose(target, q, tolerance, null);
      check(solved != null, 'point IK reaches step $i');
      if (solved == null) throw 'point IK returned null at step $i';
      q = solved;
      drift = Math.max(drift, Math.abs(arm.swivelAngle(q) - swivel));
    }
    check(drift < 1e-3, 'point IK keeps the swivel along a 20 cm move ($drift rad)');

    // The same line solved point by point, each solve seeded by the last: the baseline.
    var endPose = new Transform3(startPose.x - 0.1,
      startPose.y + 0.3,
      startPose.z - 0.15,
      startPose.qx,
      startPose.qy,
      startPose.qz,
      startPose.qw);
    var pointTravel = 0.0;
    {
      var chain = start;
      for (i in 1...36) {
        var f = i / 35.0;
        var target = new Transform3(startPose.x - 0.1 * f,
          startPose.y + 0.3 * f,
          startPose.z - 0.15 * f,
          startPose.qx,
          startPose.qy,
          startPose.qz,
          startPose.qw);
        var solved = solver.solvePose(target, chain, tolerance, null);
        check(solved != null, 'the line solves point by point at $f');
        if (solved == null) throw 'point-by-point IK returned null at $f';
        for (j in 0...7) pointTravel += Math.abs(solved[j] - chain[j]);
        chain = solved;
      }
    }

    // The resolver's rate of its smoothed swivel along the line is the curve's own derivative: it matches the
    // centred difference of the solved swivels (which sit exactly on that curve) to the difference's own accuracy.
    {
      var distances = [for (i in 0...36) 0.5 * i / 35.0], poses:Array<Transform3> = [];
      for (i in 0...36) {
        var f = i / 35.0;
        poses.push(new Transform3(startPose.x - 0.1 * f,
          startPose.y + 0.3 * f,
          startPose.z - 0.15 * f,
          startPose.qx,
          startPose.qy,
          startPose.qz,
          startPose.qw));
      }
      var solved = solver.solvePathWithRates(new motionkit.kinematics.PathRequest(distances,
        poses,
        start,
        tolerance,
        [for (_ in 0...7) 0.5],
        [for (_ in 0...7) 2.0],
        48));
      var exact = solved.redundancyRates;
      check(exact != null && exact.length == 36 && exact[0].length == 1, "a redundant path reports its swivel rates");
      if (exact != null) {
        var worstRate = 0.0, scale = 0.0;
        // Away from the ends: the first sample is pinned to the start, which the smoothed curve is not.
        for (i in 4...32) {
          var nextConfig = solved.configurations[i + 1], prevConfig = solved.configurations[i - 1];
          if (nextConfig == null || prevConfig == null) throw 'missing solved configuration around $i';
          var turn = arm.swivelAngle(nextConfig) - arm.swivelAngle(prevConfig);
          while (turn > Math.PI) turn -= 2.0 * Math.PI;
          while (turn < -Math.PI) turn += 2.0 * Math.PI;
          worstRate = Math.max(worstRate, Math.abs(exact[i][0] - turn / (distances[i + 1] - distances[i - 1])));
          scale = Math.max(scale, Math.abs(exact[i][0]));
        }
        check(worstRate <= 0.05 * Math.max(scale, 1e-3) + 1e-4,
          'the swivel rates are the smoothed curve\'s derivative (worst ${worstRate} against a scale of ${scale})');
      }
    }

    // A compiled line: the swivel is chosen for the whole path and changes smoothly.
    var limits = new ValidationLimits(7, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...7) limits.jerk(joint, 20.0);
    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      [for (_ in 0...7) 2.0],
      [for (_ in 0...7) 4.0],
      [for (_ in 0...7) 20.0],
      [for (_ in 0...7) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(7, 0.02, 0.02, 0.02));
    var line = compiler.compile(new MotionProgram([MotionOp.MoveL(endPose, "work", 0.1, Blend.ExactStop)]),
      start,
      Int64.ofInt(400));
    var plan = line.blocks[0].plans[0];
    check(plan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "the 7-axis line meets the Cartesian tolerance");
    var samples = 200;
    var angles:Array<Float> = [];
    var worstJump = 0.0, planTravel = 0.0;
    var previous:Null<Array<Float>> = null;
    for (k in 0...(samples + 1)) {
      var joints = plan.evaluate(plan.durationSeconds * k / samples).positions;
      angles.push(arm.swivelAngle(joints));
      if (previous != null) for (j in 0...7) {
        worstJump = Math.max(worstJump, Math.abs(joints[j] - previous[j]));
        planTravel += Math.abs(joints[j] - previous[j]);
      }
      previous = joints;
    }
    var worstBend = 0.0;
    for (k in 1...samples) worstBend = Math.max(worstBend, Math.abs(angles[k + 1] - 2.0 * angles[k] + angles[k - 1]));
    check(worstJump < 0.05, 'the 7-axis line moves its joints smoothly ($worstJump rad per sample)');
    check(worstBend < 5e-3, 'the swivel changes smoothly along the line ($worstBend)');
    // Choosing the swivel for the whole path moves the joints less than solving point by point.
    check(planTravel < 0.8 * pointTravel,
      'the path moves the joints less than point-by-point IK ($planTravel vs $pointTravel rad)');
    line.dispose();
  }

  /** D6: a path on a turning workpiece, planned over the arm, its rail and the positioner as one plan. */
  public function testExternalPathPosture():Void {
    var fixture = buildWorkcellFixture();
    var flange = [for (frame in fixture.model.frames) if (frame.name == "flange") frame][0];
    // The last wrist axis is local +Y; make it the tool's free wire axis.
    flange.rotation = [-Math.sqrt(0.5), 0.0, 0.0, Math.sqrt(0.5)];
    var work = [for (frame in fixture.model.frames) if (frame.name == "work") frame][0];
    var group = new robotkit.manipulation.KinematicGroup(fixture.model,
      fixture.model.links[0].id,
      flange.id,
      work.id,
      null,
      null,
      null);
    var solver = new ManipulatorKinematics(group, 1e-8);
    var preferred = [0.75, 1.57, -1.2, 1.6, -1.97, -1.57, 0.0, 0.0];
    var start = preferred.copy();
    start[6] = 0.5;
    solver.preferredPosture = preferred;
    var target = solver.forward(preferred);
    // Posture preference is a cost per metre of path against time-like
    // motion: held over half a metre, it outweighs the motion of unwinding
    // the free spin, which a short path would keep.
    var count = 11;
    var route = solver.solvePath(new motionkit.kinematics.PathRequest([for (i in 0...count) 0.05 * i],
      [for (i in 0...count) i == 0 ? solver.forward(start) : target],
      start,
      new IkTolerance(),
      [for (_ in 0...8) 1.0],
      [for (_ in 0...8) 1.0],
      4,
      [for (_ in 0...count) OrientationPolicy.FreeAboutTool]));
    var end = route[count - 1];
    check(end != null && Math.abs(end[6]) < 0.01,
      "whole-path external redundancy retains the requested arm posture instead of the seed's wrist winding");
    if (end != null) {
      var reached = solver.forward(end);
      check(Math.sqrt(Math.pow(reached.x - target.x, 2) + Math.pow(reached.y - target.y,
        2) + Math.pow(reached.z - target.z,
        2)) < 1e-4,
        "posture preference preserves the hard TCP target");
      check(motionkit.robot.ToolFreedom.orientationError(reached, target, OrientationPolicy.FreeAboutTool) < 0.001,
        "posture preference preserves the hard wire direction");
    }
  }

  public function testCoordinatedExternalAxes():Void {
    var fixture = buildWorkcellFixture();
    var cell = fixture.group;
    check(cell.dofCount() == 8, 'the group holds the rail, the arm and the turntable (${cell.dofCount()})');
    check(cell.external[0] && !cell.external[1] && cell.external[7], "the rail and the turntable are external axes");
    check(cell.swivel == null, "six arm joints plus external axes do not create a seven-joint swivel");
    var solver = new ManipulatorKinematics(cell, 1e-8);
    check(solver.redundancy() == null, "derived external axes are ladder coordinates, not a swivel parameterization");
    var tolerance = new IkTolerance();
    // Rail in front of the table, arm reaching forward with the tool pointing down.
    var start = [0.75, 1.57, -1.2, 1.6, -1.97, -1.57, 0.0, 0.0];
    var preferred = cell.solve(cell.tcpPose(start), start, new robotkit.manipulation.IkOptions().preferring(start));
    check(preferred.converged && preferred.q.length == 8, "posture preference retains the external coordinates");

    // The relative Jacobian is the derivative of the tool pose in the work frame.
    var jacobian = cell.tcpJacobian(start);
    var eps = 1e-6;
    for (column in [0, 2, 7]) {
      var plus = start.copy();
      plus[column] += eps;
      var minus = start.copy();
      minus[column] -= eps;
      var a = solver.forward(plus), b = solver.forward(minus);
      near(jacobian[column], (a.x - b.x) / (2 * eps), 'relative Jacobian x column $column', 1e-6);
      near(jacobian[8 + column], (a.y - b.y) / (2 * eps), 'relative Jacobian y column $column', 1e-6);
    }

    // A 0.3 m circle round the workpiece, starting on the side facing the arm, the tool pointing down and
    // turning with the circle's tangent (as a torch or cutter follows a seam). The far side is out of the
    // arm's reach, so the turntable must bring it round, and in the world the tool then barely turns.
    var radius = 0.3, lines:Array<PosePrimitive> = [];
    function onCircle(turn:Float):Transform3 {
      var angle = -0.5 * Math.PI + turn, half = 0.5 * turn;
      // Rz(turn) · (pointing down: half a turn about X).
      return new Transform3(radius * Math.cos(angle), radius * Math.sin(angle), 0.15, Math.cos(half), Math.sin(half), 0,
        0);
    }
    var points = [for (k in 0...33) onCircle(2.0 * Math.PI * k / 32)];
    // Enter the circle in the configuration that leaves the turntable nearest home.
    var options = solver.sampleCandidates(points[0], 8, tolerance, null);
    check(options.length > 0, "the circle's first point is reachable");
    var entry = options[0];
    for (option in options) if (Math.abs(option[7]) < Math.abs(entry[7])) entry = option;
    solver.preferredPosture = entry;
    var moved = entry.copy();
    moved[0] += 0.5;
    moved[7] += 1.0;
    var preferences = new motionkit.robot.JointPathPreferences(solver);
    near(preferences.cost(cell, points[0], moved),
      preferences.cost(cell, points[0], entry),
      "the preferred posture is the arm's: moving the rail and turntable costs nothing",
      1e-12);
    for (k in 0...32) lines.push(new PoseLine(new PoseWaypoint(points[k], 0.0005, 0.005),
      new PoseWaypoint(points[k + 1], 0.0005, 0.005),
      OrientationPolicy.Interpolated,
      0.1,
      0.1));
    var path = new PosePath("work", lines);
    var blueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    var limits = new ValidationLimits(8, Int64.ofInt(blueprint.revision), Int64.ofInt(blueprint.calibrationRevision));
    for (joint in 0...8) limits.jerk(joint, 20.0);
    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      [for (_ in 0...8) 1.0],
      [for (_ in 0...8) 2.0],
      [for (_ in 0...8) 20.0],
      [for (_ in 0...8) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(8, 0.02, 0.02, 0.02),
      null,
      0.0025);
    var compiled = compiler.compile(new MotionProgram([MotionOp.FollowPath(path, "work", 0.05, [])]),
      entry,
      Int64.ofInt(500));
    // The polygon's corners are sharp, so the circle is one plan per side, each stopping at its corner.
    var plans = [for (block in compiled.blocks) for (plan in block.plans) plan];
    check(plans.length == 32, 'the circle is planned side by side (${plans.length} plans)');
    for (plan in plans) check(plan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "the tool follows the circle on the turning workpiece");
    var plan = plans[plans.length - 1];
    var turned = 0.0, railMoved = 0.0, armMoved = 0.0;
    var first = plans[0].evaluate(0.0).positions;
    for (each in plans) for (k in 0...11) {
      var q = each.evaluate(each.durationSeconds * k / 10).positions;
      turned = Math.max(turned, Math.abs(q[7] - first[7]));
      railMoved = Math.max(railMoved, Math.abs(q[0] - first[0]));
      for (j in 1...7) armMoved = Math.max(armMoved, Math.abs(q[j] - first[j]));
    }
    check(turned > Math.PI, 'the positioner turns the workpiece round ($turned rad)');
    // The search weighs external-axis motion at a tenth of the arm's: the work turns, the arm barely moves.
    check(armMoved < 0.1 * turned, 'the arm moves far less than the turntable ($armMoved rad against $turned)');

    // One plan drives every joint of the cell on one clock.
    var harness = new SimulationHarness(0.01);
    var runtime = harness.simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("workcell",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    robot.submit(RobotCommand.JointTargets([for (j in 0...8) robotkit.core.JointTarget.position(j, entry[j])], null));
    var tick = 0;
    for (_ in 0...300) harness.step(Int64.ofInt(++tick));
    // Executed through the program runner, which streams the long plan to the runtime in chunks.
    var motion = new ManipulatorMotion(robot,
      compiler,
      _ -> null,
      function() return {events: [], overflow: false},
      cell.jointIndices());
    motion.run(new MotionProgram([MotionOp.FollowPath(path, "work", 0.05, [])]));
    function offPath(tool:Transform3):Float {
      var best = Math.POSITIVE_INFINITY;
      for (k in 0...32) {
        var a = points[k], b = points[k + 1];
        var dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z;
        var f = Math.max(0.0,
          Math.min(1.0,
          ((tool.x - a.x) * dx + (tool.y - a.y) * dy + (tool.z - a.z) * dz) / (dx * dx + dy * dy + dz * dz)));
        var ex = tool.x - a.x - f * dx, ey = tool.y - a.y - f * dy, ez = tool.z - a.z - f * dz;
        best = Math.min(best, Math.sqrt(ex * ex + ey * ey + ez * ez));
      }
      return best;
    }
    var worst = 0.0, guard = 0;
    while (!motion.completed && motion.failure == null && guard++ < 10000) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      var q = [for (j in 0...8) robot.snapshot().positions.get(j)];
      worst = Math.max(worst, offPath(solver.forward(q)));
    }
    check(motion.completed, 'the coordinated program completes (${motion.failure})');
    check(worst < 1e-3, 'executed, the tool stays on the path in the work frame ($worst m)');
    near(robot.snapshot().positions.get(7),
      plan.evaluate(plan.durationSeconds).positions[7],
      "the turntable ends where the plan does",
      1e-4);
    harness.dispose();
    compiled.dispose();
  }

  public function testProgramCompiler():Void {
    var fixture = buildContractArmFixture();
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var limits = new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...6) limits.jerk(joint, 20.0);
    var velocity = [for (_ in 0...6) 2.0];
    var acceleration = [for (_ in 0...6) 4.0];
    var jerk = [for (_ in 0...6) 20.0];
    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      velocity,
      acceleration,
      jerk,
      [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var start = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    var goal = start.copy();
    goal[0] += 0.05;
    var program = new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
      new MotionOptions(), Blend.ExactStop)]);
    var compiled = compiler.compile(program, start, Int64.ofInt(100));
    check(compiled.blocks.length == 1 && compiled.blocks[0].plans.length == 1,
      "program compiler lowers a joint move to one plan");
    check(compiled.blocks[0].plans[0].report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "Ruckig MoveJ reports jerk checked");
    near(compiled.blocks[0].plans[0].evaluate(compiled.blocks[0].plans[0].durationSeconds).positions[0],
      goal[0],
      "program compiler reaches the MoveJ target",
      1e-6);
    compiled.dispose();

    // Single-coordinate moves are valid without a coupling projection.
    for (target in [MoveTarget.JointPosition(0, goal[0]), MoveTarget.JointOffset(0, 0.05)]) {
      var single = compiler.compile(new MotionProgram([MotionOp.MoveJ(target, new MotionOptions(), Blend.ExactStop)]),
        start,
        Int64.ofInt(100));
      defer single.dispose();
      var plan = single.blocks[0].plans[0];
      var end = plan.evaluate(plan.durationSeconds).positions;
      for (joint in 0...6) near(end[joint],
        goal[joint],
        "uncoupled single-coordinate move preserves the other joints",
        1e-6);
    }

    var outputBeforeWait = compiler.compile(new MotionProgram([
      MotionOp.SetOutput("spindle.speed", EventValue.Analog(8000.0)),
      MotionOp.WaitInput("spindle.at_speed", InputPredicate.Equals(EventValue.Digital(true)), 3.0)
    ]),
      start,
      Int64.ofInt(150));
    check(outputBeforeWait.blocks.length == 1 && outputBeforeWait.blocks[0].plans.length == 1,
      "output before a wait gets a plan in the preceding block");
    var startup = outputBeforeWait.blocks[0].plans[0];
    check(startup.events.length == 1 && Int64.compare(startup.events[0].timeNs, Int64.ofInt(0)) == 0,
      "spindle output fires at the start of the wait's preceding plan");
    near(startup.durationSeconds, 0.01, "stationary output plan lasts one controller cycle", 1e-9);
    near(startup.evaluate(startup.durationSeconds).positions[0],
      start[0],
      "output plan holds the starting position",
      1e-9);
    outputBeforeWait.dispose();

    var startPose = solver.forward(start);
    var endQ = start.copy();
    endQ[0] += 0.025;
    var endPose = solver.forward(endQ);
    var path = new PosePath("work",
      [new PoseLine(new PoseWaypoint(startPose, 0.005, 0.02),
      new PoseWaypoint(endPose, 0.005, 0.02),
      OrientationPolicy.Interpolated,
      0.1,
      0.1)]);
    var pathProgram = new MotionProgram([
      MotionOp.FollowPath(path,
        "work",
        0.1,
        [new PathEvent(path.length() * 0.5, "sprayer.enabled", EventValue.Digital(true))]),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(false)),
      MotionOp.WaitInput("sprayer.ready", InputPredicate.Equals(EventValue.Digital(true)), 2.0),
      MotionOp.MoveJ(MoveTarget.JointTarget(start), new MotionOptions(), Blend.ExactStop),
      MotionOp.Dwell(0.1)
    ]);
    var lowered = compiler.compile(pathProgram, start, Int64.ofInt(200));
    check(lowered.blocks.length == 2 && lowered.blocks[0].plans.length == 1 && lowered.blocks[1].plans.length == 1,
      "WaitInput splits a path and a return move into separate blocks");
    var pathPlan = lowered.blocks[0].plans[0];
    check(pathPlan.events.length == 2, "path event and SetOutput reach the plan");
    check(Int64.compare(pathPlan.events[0].timeNs,
      Int64.ofInt(0)) > 0 && Int64.toFloat(pathPlan.events[0].timeNs) < pathPlan.durationSeconds * 1e9,
      "path event is placed inside the timed path");
    near(Int64.toFloat(pathPlan.events[1].timeNs) * 1e-9,
      pathPlan.durationSeconds,
      "SetOutput fires at the prior move end",
      1e-9);
    check(pathPlan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "task-space validation is recorded in the plan");
    check(switch pathPlan.guarantees().taskSpace {
      case Sampled(resolutionNs):
        Int64.compare(resolutionNs, Int64.ofInt(1000000)) <= 0;
      case Proven:
        pathPlan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].method
          == TrajectoryCoreConstants.MK_CHECK_METHOD_BOUND
          && pathPlan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].value
          <= pathPlan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].limit;
      case _:
        false;
    }, "plan telemetry reports a continuous task bound or sampling at most 1 ms apart");
    lowered.dispose();

    var line = compiler.compile(new MotionProgram([MotionOp.MoveL(endPose, "work", 0.1, Blend.ExactStop)]),
      start,
      Int64.ofInt(300));
    check(line.blocks[0].plans[0].report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "MoveL meets the sampled Cartesian tolerance");
    line.dispose();
    var poseMove =
      compiler.compile(new MotionProgram([MotionOp.MoveJ(MoveTarget.PoseTarget(solver.forward([for (_ in 0...6) 0.0]),
      "work", null),
      new MotionOptions(),
      Blend.ExactStop)]),
      start,
      Int64.ofInt(301));
    check(poseMove.blocks[0].plans.length == 1, "MoveJ resolves a reachable 6R pose through candidate IK");
    poseMove.dispose();

    var seededPoseSolver = new SeededPoseProbeSolver();
    var seededPoseCompiler = new ProgramCompiler(seededPoseSolver,
      limits,
      "work",
      velocity,
      acceleration,
      jerk,
      [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var poseTarget = new Transform3(0.25);
    var seededPoseMove =
      seededPoseCompiler.compile(new MotionProgram([MotionOp.MoveJ(MoveTarget.PoseTarget(poseTarget, "work", null),
      new MotionOptions(),
      Blend.ExactStop)]),
      start,
      Int64.ofInt(302));
    check(seededPoseSolver.solveCalls == 1 && seededPoseSolver.sampleCalls == 0,
      "a pose move uses the current posture's IK branch before multistart sampling");
    seededPoseMove.dispose();

    var fallbackPoseSolver = new SeededPoseProbeSolver(true);
    var fallbackPoseCompiler = new ProgramCompiler(fallbackPoseSolver,
      limits,
      "work",
      velocity,
      acceleration,
      jerk,
      [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var fallbackPoseMove =
      fallbackPoseCompiler.compile(new MotionProgram([MotionOp.MoveJ(MoveTarget.PoseTarget(poseTarget, "work", null),
      new MotionOptions(),
      Blend.ExactStop)]),
      start,
      Int64.ofInt(303));
    check(fallbackPoseSolver.solveCalls == 1 && fallbackPoseSolver.sampleCalls == 1,
      "an unreachable seeded pose move falls back to the alternate IK branches");
    fallbackPoseMove.dispose();

    var branchSolver = new WristBranchSolver();
    var branchCompiler = new ProgramCompiler(branchSolver,
      limits,
      "work",
      velocity,
      acceleration,
      jerk,
      [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02),
      null,
      0.05,
      0.5);
    var branchPath = new PosePath("work",
      [new PoseLine(new PoseWaypoint(new Transform3(0.0), 0.005, 0.02),
      new PoseWaypoint(new Transform3(1.0), 0.005, 0.02),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    var branchError = "";
    try branchCompiler.compile(new MotionProgram([MotionOp.FollowPath(branchPath, "work", 0.1, [])]),
      [0.0, 0.0, 0.0, 0.0, 0.1, 0.0],
      Int64.ofInt(400)) catch (error:Exception) branchError = '$error';
    check(branchError.indexOf("op 0 IK discontinuity at path distance") >= 0,
      "a wrist-branch jump is rejected with its op and path distance");

    var linearSolver = new WristBranchSolver(false);
    var linearCompiler = new ProgramCompiler(linearSolver,
      limits,
      "work",
      velocity,
      acceleration,
      jerk,
      [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02),
      null,
      0.05);
    var linearPath = new PosePath("work",
      [new PoseLine(new PoseWaypoint(new Transform3(0.0), 0.005, 0.02),
      new PoseWaypoint(new Transform3(0.1), 0.005, 0.02),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    var linearProgram = new MotionProgram([MotionOp.FollowPath(linearPath,
      "work",
      0.1,
      [new PathEvent(0.05, "sprayer.enabled", EventValue.Digital(true), 0.02)])]);
    var linearPlan = linearCompiler.compile(linearProgram, [0.0, 0.0, 0.0, 0.0, 0.1, 0.0], Int64.ofInt(500));
    var reference = new ToppraPathTiming().time(new JointPathSamples([0.0, 0.05, 0.1],
      [[0.0, 0.0, 0.0, 0.0, 0.1, 0.0], [0.05, 0.0, 0.0, 0.0, 0.1, 0.0], [0.1, 0.0, 0.0, 0.0, 0.1, 0.0]],
      [for (_ in 0...3)[1.0, 0.0, 0.0, 0.0, 0.0, 0.0]],
      [for (_ in 0...3)[for (_ in 0...6) 0.0]]),
      new PathTimingLimits(velocity, acceleration, [0.1, 0.1]));
    check(Int64.compare(linearPlan.blocks[0].plans[0].events[0].timeNs,
      Trajectory.nanoseconds(reference.distanceToTime(0.05) - 0.02)) == 0,
      "FollowPath event follows the lowered distance-to-time law and lead");
    reference.releaseDistanceMap();
    reference.trajectory.dispose();
    linearPlan.dispose();
    // A path that turns back keeps its authored stop. Bounded worker steps
    // publish the first stretch before completing the second.
    var cornerPath = new PosePath("work",
      [
        new PoseLine(new PoseWaypoint(new Transform3(0.0), 0.005, 0.02),
          new PoseWaypoint(new Transform3(0.1), 0.005, 0.02),
          OrientationPolicy.Fixed,
          0.1,
          0.1),
        new PoseLine(new PoseWaypoint(new Transform3(0.1), 0.005, 0.02),
          new PoseWaypoint(new Transform3(0.05), 0.005, 0.02),
          OrientationPolicy.Fixed,
          0.1,
          0.1)
      ]);
    var cornerBlocks = new ProgramBlocks();
    var stepping = linearCompiler.begin(new MotionProgram([MotionOp.FollowPath(cornerPath, "work", 0.1, [])]),
      [0.0, 0.0, 0.0, 0.0, 0.1, 0.0],
      Int64.ofInt(503),
      0,
      cornerBlocks);
    var delivered:Array<Int> = [];
    while (stepping.step()) delivered.push(cornerBlocks.blocks[0].plans.length);
    check(delivered.indexOf(0) >= 0 && delivered.indexOf(1) >= 0 && cornerBlocks.done
      && cornerBlocks.blocks[0].plans.length
      == 2 && cornerBlocks.blocks[0].plans[0].endsAtRest && cornerBlocks.blocks[0].plans[1].endsAtRest,
      'bounded planning publishes each authored stopped stretch in order, got $delivered');
    for (i in 1...delivered.length) check(delivered[i] >= delivered[i - 1] && delivered[i] - delivered[i - 1] <= 1,
      "a bounded planning step preserves ordered incremental publication");
    stepping.dispose();
    cornerBlocks.dispose();
    var bounded = new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(1));
    bounded.position(0, -0.1, 0.05);
    var boundedCompiler = new ProgramCompiler(linearSolver,
      bounded,
      "work",
      velocity,
      acceleration,
      jerk,
      [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02),
      null,
      0.05);
    var limitError = "";
    try boundedCompiler.compile(linearProgram,
      [0.0, 0.0, 0.0, 0.0, 0.1, 0.0], Int64.ofInt(501)) catch (error:Exception) limitError = '$error';
    check(limitError.indexOf("op 0 joint limit 0 at path distance") >= 0,
      "path joint-limit diagnostics identify the op, joint, and distance");
    var yaw = new Transform3(0.0, 0.0, 0.0, 0.0, 0.0, Math.sin(Math.PI / 4.0), Math.cos(Math.PI / 4.0));
    var freePath = new PosePath("work",
      [new PoseLine(new PoseWaypoint(new Transform3(), 0.005, 0.02),
      new PoseWaypoint(yaw, 0.005, 0.02),
      OrientationPolicy.FreeAboutTool,
      0.1,
      0.1)]);
    var freePlan = linearCompiler.compile(new MotionProgram([MotionOp.FollowPath(freePath, "work", 0.1, [])]),
      [0.0, 0.0, 0.0, 0.0, 0.1, 0.0],
      Int64.ofInt(502));
    check(freePlan.blocks[0].plans[0].report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "FreeAboutTool accepts a free twist about the tool axis");
    freePlan.dispose();

    var planarCompiler = new ProgramCompiler(new PlanarSolver(),
      limits,
      "work",
      velocity,
      acceleration,
      jerk,
      [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02),
      null,
      0.005);
    var blended = planarCompiler.compile(new MotionProgram([
      MotionOp.MoveL(new Transform3(0.05, 0.0), "work", 0.1, Blend.ToleranceBlend(0.005)),
      MotionOp.MoveL(new Transform3(0.05, 0.05), "work", 0.1, Blend.ExactStop)
    ]),
      [for (_ in 0...6) 0.0],
      Int64.ofInt(503));
    check(blended.blocks.length == 1 && blended.blocks[0].plans.length == 1
      && blended.notes.length == 1 && blended.notes[0].indexOf("tolerance blended") >= 0,
      "planar MoveL corner uses C3 tolerance blending in one timed plan");
    var blendedPlan = blended.blocks[0].plans[0];
    check(blendedPlan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "blended Cartesian plan passes authored-corner task-space validation");
    check(blendedPlan.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
      == TrajectoryCoreConstants.MK_CHECK_UNCHECKED,
      "TOPP-RA Cartesian plan reports jerk unchecked");
    near(blendedPlan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].limit,
      0.005,
      "blended task-space report uses the authored tolerance");
    blended.dispose();
    // A 150 degree authored corner stresses the fillet setback formula.
    var turn = Math.PI / 6.0;
    var shallow = planarCompiler.compile(new MotionProgram([
      MotionOp.MoveL(new Transform3(0.05, 0.0), "work", 0.1, Blend.ToleranceBlend(0.001)),
      MotionOp.MoveL(new Transform3(0.05 + 0.05 * Math.cos(turn), 0.05 * Math.sin(turn)), "work", 0.1, Blend.ExactStop)
    ]),
      [for (_ in 0...6) 0.0],
      Int64.ofInt(504));
    var shallowCheck = shallow.blocks[0].plans[0].report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE];
    check(shallowCheck.status == TrajectoryCoreConstants.MK_CHECK_PASSED
      && shallowCheck.value <= 0.001 + 1e-9 && shallowCheck.limit == 0.001,
      "150 degree authored corner is checked against its tolerance");
    shallow.dispose();
  }

  /**
    A ProgramPlanner plans on a worker thread what a synchronous compile
    plans, stays its lookahead ahead of the plans started, and cancels
    cleanly while it waits.
  **/
  public function testProgramPlanner():Void {
    var fixture = buildContractArmFixture();
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var limits = new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...6) limits.jerk(joint, 20.0);
    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var start = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    var ops:Array<MotionOp> = [];
    for (index in 0...6) {
      var goal = start.copy();
      goal[0] += index % 2 == 0 ? 0.05 : 0.0;
      ops.push(MotionOp.MoveJ(MoveTarget.JointTarget(goal), new MotionOptions(), Blend.ExactStop));
      if (index == 2) ops.push(MotionOp.Dwell(0.1));
    }
    var program = new MotionProgram(ops);
    var compiled = compiler.compile(program, start, Int64.ofInt(300));
    var planner = new ProgramPlanner(compiler, program, start, Int64.ofInt(300), 0, 1e9);
    while (!planner.blocks.done && planner.failure == null) planner.waitForMore();
    var planned = planner.blocks.finishedBlocks();
    var same = planner.failure == null && planned.length == compiled.blocks.length;
    if (same) for (index in 0...planned.length) {
      var expected = compiled.blocks[index].plans, actual = planned[index].plans;
      same = same && actual.length == expected.length
        && '${planned[index].barrier}' == '${compiled.blocks[index].barrier}';
      if (same) for (plan in 0...actual.length) same = same
        && Math.abs(actual[plan].durationSeconds - expected[plan].durationSeconds) < 1e-12
        && Int64.compare(actual[plan].planId,
        expected[plan].planId) == 0;
    }
    check(same && Int64.compare(planner.nextPlanId, Int64.ofInt(306)) == 0,
      "the planner's worker plans the blocks a synchronous compile plans");
    planner.dispose();
    compiled.dispose();

    // With almost no lookahead, the worker delivers one plan beyond those started, then waits.
    var paced = new ProgramPlanner(compiler, program, start, Int64.ofInt(400), 0, 1e-6);
    paced.waitForMore();
    std.time.Clock.sleep(0.2);
    paced.poll();
    check(paced.blocks.blocks[0].plans.length == 1 && !paced.isStopped(),
      "the planner waits once its lookahead is planned");
    paced.started(1);
    while (paced.blocks.blocks[0].plans.length < 2) paced.waitForMore();
    check(paced.blocks.blocks[0].plans.length == 2, "starting a plan lets the planner plan the next");
    var delivered = paced.blocks.blocks[0].plans.copy();
    paced.dispose();
    var waited = 0;
    while (!paced.isStopped() && waited++ < 200) std.time.Clock.sleep(0.01);
    check(paced.isStopped() && delivered[0].isClosed() && delivered[1].isClosed(),
      "disposing a waiting planner stops its worker and disposes its plans");

    // Keep both workers waiting on bounded lookahead before checking their registration.
    // An unbounded worker may finish before active() is observed.
    var running = new ProgramPlanner(compiler, program, start, Int64.ofInt(500), 0, 1e-6);
    var waiting = new ProgramPlanner(compiler, program, start, Int64.ofInt(600), 0, 1e-6);
    running.waitForMore();
    waiting.waitForMore();
    check(ProgramPlanner.active() >= 2, "planners with a worker still going are counted");
    check(ProgramPlanner.shutdown() == 0 && ProgramPlanner.active() == 0 && running.isStopped() && waiting.isStopped(),
      "a shutdown stops every worker and waits for them");
    running.dispose();
    waiting.dispose();
  }

  public function testCompiledManipulatorMotion():Void {
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    var harness = new SimulationHarness(0.01);
    var blueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    blueprint.channels.push(new ProcessChannelDeclaration("compiled.enabled", ProcessEventValue.Digital(false)));
    var runtime = harness.simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("compiled-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var compiler = new ProgramCompiler(solver,
      new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var ready = false,
      motion = new ManipulatorMotion(robot,
        compiler,
        _ -> EventValue.Digital(ready),
        () -> runtime.pollEvents());
    var origin = [for (_ in 0...6) 0.0], goal = origin.copy();
    goal[0] = 0.02;
    var program = new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(goal), new MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("compiled.enabled", EventValue.Digital(true)),
      MotionOp.WaitInput("ready", InputPredicate.Equals(EventValue.Digital(true)), 3.0),
      MotionOp.Dwell(0.1),
      MotionOp.MoveJ(MoveTarget.JointTarget(origin), new MotionOptions(), Blend.ExactStop),
      MotionOp.Dwell(0.1),
      MotionOp.SetOutput("compiled.enabled", EventValue.Digital(false))
    ]);
    var compiled = compiler.compile(program, origin, Int64.ofInt(700));
    var workers = ProgramPlanner.active();
    throws(() -> motion.setSpeedOverride(0.5),
      "an executor without a published clock rejects feed override before submission");
    near(motion.speedOverride, 1.0, "rejected idle override preserves the validated execution clock", 0);
    motion.runCompiled(compiled);
    compiled.dispose(); // Ownership moved; this must not destroy queued plans.
    throws(() -> ProgramPlanner.fromCompiled(compiled,
      Int64.ofInt(700)), "compiled plan ownership transfers only once");
    check(ProgramPlanner.active() == workers, "precompiled submission starts no planning worker");
    throws(() -> motion.setSpeedOverride(0.5), "running compiled plans retain their validated process clock");
    near(motion.speedOverride, 1.0, "rejected compiled override does not change motion state", 0);
    var tick = 0, sawWait = false, sawDwell = false;
    for (i in 0...400) {
      switch motion.progress().barrier {
        case WaitInput(_, _, _):
          sawWait = true;
        case Dwell(_):
          sawDwell = true;
        case null:
      }
      if (i == 100) ready = true;
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null,
      'precompiled motion completes through wait/dwell barriers: ${motion.failure}');
    near(robot.snapshot().positions.get(0), 0.0, "precompiled program reaches its selected endpoint", 1e-4);
    check(sawWait && sawDwell, "runtime progress identifies the actual wait and dwell barriers");
    var fired = motion.firedEvents();
    check(fired.any(event -> event.channel == "compiled.enabled" && switch event.value {
      case ProcessEventValue.Digital(true):
        true;
      default:
        false;
    }), "precompiled runtime retains engagement on events");
    check(fired.any(event -> event.channel == "compiled.enabled" && switch event.value {
      case ProcessEventValue.Digital(false):
        true;
      default:
        false;
    }), "precompiled runtime retains engagement off events");
    var metrics = motion.planningMetrics();
    check(metrics.seconds == 0 && metrics.numericIkSolves == 0,
      "precompiled execution performs no additional compilation");
    var stale = compiler.compile(program, origin, Int64.ofInt(700));
    throws(() -> motion.runCompiled(stale), "precompiled execution rejects previously used plan ids");
    stale.dispose();
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal), new MotionOptions(), Blend.ExactStop)]));
    for (_ in 0...300) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null,
      "normal worker planning continues with unused ids after compiled execution");
    // A program started without waiting returns at once, runs while its first plan is made, and then goes like any other.
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin), new MotionOptions(),
      Blend.ExactStop)]),
      false);
    check(motion.running && !motion.completed && motion.failure == null,
      "a program started without waiting is running at once");
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, 'a program started without waiting completes: ${motion.failure}');
    // Adjacent plans shorter than an owner update must share the clock too:
    // submitting one plan per tick would introduce a dwell at every seam.
    var shortOps:Array<MotionOp> = [];
    for (i in 0...30) {
      var target = origin.copy();
      target[0] = i % 2 == 0 ? 1e-8 : 0.0;
      shortOps.push(MotionOp.MoveJ(MoveTarget.JointTarget(target), new MotionOptions(), Blend.ExactStop));
    }
    var shortPlans = compiler.compile(new MotionProgram(shortOps), origin, motion.compilationPlanId());
    var expectedSeconds = 0.0, shortCount = 0;
    for (block in shortPlans.blocks) for (plan in block.plans) {
      expectedSeconds += plan.durationSeconds;
      shortCount++;
    }
    check(shortCount == 30 && expectedSeconds < shortCount * 0.01,
      "the short-plan fixture retains thirty real plans shorter than an owner update");
    var began = tick;
    motion.runCompiled(shortPlans);
    for (_ in 0...200) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, 'sub-tick compiled plans complete: ${motion.failure}');
    var shortElapsed = (tick - began) * 0.01;
    println('Sub-tick compiled clock: $shortElapsed executed, $expectedSeconds planned');
    // Round completion to the owner cadence before allowing the initial and
    // final observations. Repeated seam dwells would still cost thirty ticks.
    var observedEnd = Math.ceil(expectedSeconds / 0.01) * 0.01;
    check(shortElapsed <= observedEnd + 2 * 0.01,
      'sub-tick plans add at most two owner observations: $shortElapsed vs $expectedSeconds');
    // Hold arrives deterministically before update can consume the first asynchronous plan.
    var heldStart = robot.snapshot().setpointPositions.toArray();
    var startupMove = new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
      new MotionOptions(),
      Blend.ExactStop)]);
    motion.run(startupMove, false);
    motion.hold();
    motion.hold();
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if ((switch (motion.sessionState()) {
        case Held: true;
        default: false;
      }) || motion.failure != null) break;
    }
    check((switch (motion.sessionState()) {
      case Held: true;
      default: false;
    }) && motion.failure == null && !motion.completed,
      "a hold during asynchronous startup reaches Held before executing the first plan");
    for (_ in 0...10) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
    }
    var heldPosition = robot.snapshot().setpointPositions;
    for (joint in 0...heldStart.length) near(heldPosition.get(joint),
      heldStart[joint],
      "startup hold preserves the commanded pose",
      1e-9);
    check(!robot.snapshot().trajectoryActive, "startup hold submits no trajectory to the owner");
    motion.resume();
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, "resuming a startup hold executes the program");
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin), new MotionOptions(),
      Blend.ExactStop)]),
      false);
    motion.hold();
    motion.resume();
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, "resume before planning finishes cancels the startup hold");
    motion.run(startupMove, false);
    motion.hold();
    motion.abort();
    check(!motion.running && motion.failure != null, "abort cancels a held asynchronous startup");
    motion.run(startupMove, false);
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, "aborted startup hold does not leak into a later program");
    // One that cannot be planned fails when its plan is not made, not at the call, and leaves the motion idle.
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget([for (_ in origin) 1.0e6]),
      new MotionOptions(),
      Blend.ExactStop)]),
      false);
    check(motion.running && motion.failure == null,
      "an impossible program started without waiting does not fail at the call");
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (!motion.running) break;
    }
    check(!motion.running && motion.failure != null,
      "an impossible program started without waiting fails once planned");
    harness.dispose();
  }

  public function testManipulatorMotion():Void {
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    var simulationHarness = new SimulationHarness(0.01);
    var simulation = simulationHarness.simulation;
    var blueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    blueprint.channels.push(new ProcessChannelDeclaration("sprayer.enabled", ProcessEventValue.Digital(false)));
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("program-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var limits = new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0));
    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var unsupported = new RuntimeRobotAdapter("unsupported-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name],
      false,
      false,
      "simulated runtime fault",
      robotkit.core.ExecutionCapabilities.unavailable());
    throws(() -> new ManipulatorMotion(unsupported,
      compiler,
      _ -> null,
      () -> runtime.pollEvents()),
      "manipulator requires plan support at construction");
    var ready = false;
    var motion = new ManipulatorMotion(robot,
      compiler,
      _ -> EventValue.Digital(ready),
      () -> runtime.pollEvents());
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget([0.1]),
      new MotionOptions(), Blend.ExactStop)]));
    check(!motion.running && motion.failure != null && motion.failure.indexOf("Motion program op 0") >= 0,
      "manipulator reports compiler diagnostics");
    var first = [0.02, 0.0, 0.0, 0.0, 0.0, 0.0];
    var second = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    motion.run(new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(first), new MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(true)),
      MotionOp.WaitInput("ready", InputPredicate.Equals(EventValue.Digital(true)), 3.0),
      MotionOp.MoveJ(MoveTarget.JointTarget(second), new MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(false))
    ]));
    check(motion.progress().guarantees != null, "manipulator progress includes the active plan guarantees");
    for (tick in 0...400) {
      if (tick == 100) ready = true;
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick));
      if (!motion.running) break;
    }
    check(motion.completed && motion.failure == null,
      'manipulator executes two blocks across WaitInput: ${motion.failure}, running=${motion.running}, block=${motion.progress().block}');
    near(robot.snapshot().positions.get(0), 0.0, "manipulator returns to initial joint position", 1e-3);
    check(motion.firedEvents().length >= 2, "manipulator reports process events from both blocks");
    ready = false;
    motion.run(new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(first), new MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(true)),
      MotionOp.WaitInput("ready", InputPredicate.Equals(EventValue.Digital(true)), 0.2)
    ]));
    for (tick in 0...400) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(500 + tick));
      if (!motion.running) break;
    }
    check(!motion.completed && motion.failure != null && motion.failure.indexOf("timed out") >= 0,
      "barrier timeout fails the manipulator program with a diagnostic");
    simulationHarness.step(Int64.ofInt(1000));
    check(motion.firedEvents().any(event -> switch event.value {
      case ProcessEventValue.Digital(enabled):
        !enabled;
      case _:
        false;
    }), "timeout abort produces a safe output transition");
    simulationHarness.dispose();

    var pathSimulationHarness = new SimulationHarness(0.01);
    var pathSimulation = pathSimulationHarness.simulation;
    var pathBlueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    pathBlueprint.channels.push(new ProcessChannelDeclaration("sprayer.enabled", ProcessEventValue.Digital(false)));
    var pathRuntime = pathSimulation.addRobot(pathBlueprint);
    var pathRobot = new SimulatedRobot("path-arm",
      pathRuntime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var pathMotion = new ManipulatorMotion(pathRobot,
      compiler,
      _ -> null,
      () -> pathRuntime.pollEvents());
    var origin = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    var destination = origin.copy();
    destination[0] = 0.2;
    destination[0] += 0.2;
    var pathTick = 0;
    pathMotion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin),
      new MotionOptions(),
      Blend.ExactStop)]));
    for (_ in 0...500) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
      if (!pathMotion.running) break;
    }
    check(pathMotion.completed, 'arm reaches FollowPath start: ${pathMotion.failure}');
    var path = new PosePath("work",
      [new PoseLine(new PoseWaypoint(solver.forward(origin), 0.01, 0.04),
      new PoseWaypoint(solver.forward(destination), 0.01, 0.04),
      OrientationPolicy.Interpolated,
      0.1,
      0.05)]);
    pathMotion.run(new MotionProgram([MotionOp.FollowPath(path,
      "work",
      0.05,
      [new PathEvent(path.length() * 0.95, "sprayer.enabled", EventValue.Digital(true), 0.0,
      HoldPolicy.SafeWhileHeld)])]));
    check(pathMotion.running, 'FollowPath starts: ${pathMotion.failure}');
    for (_ in 0...10) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
    }
    pathMotion.hold();
    for (_ in 10...50) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
    }
    var heldDistance = pathMotion.progress().pathDistance;
    var heldPose = solver.forward(pathRobot.snapshot().positions.toArray());
    check(motionkit.path.PoseMath.distance(heldPose, path.waypointAt(heldDistance).pose) < 0.02,
      "held FollowPath remains on the authored path");
    check(pathMotion.firedEvents().length == 0, "hold delays the later process event");
    pathMotion.resume();
    for (_ in 50...500) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
      if (!pathMotion.running) break;
    }
    check(pathMotion.completed && pathMotion.firedEvents().length > 0,
      'held FollowPath completes and fires its event after resume: ${pathMotion.failure}');
    pathMotion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin),
      new MotionOptions(),
      Blend.ExactStop)]));
    for (_ in 0...5) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
    }
    pathMotion.abort();
    var independent = new ProgramPlanner(compiler,
      new MotionProgram([
        MotionOp.MoveJ(MoveTarget.JointTarget(destination), new MotionOptions(), Blend.ExactStop),
        MotionOp.MoveJ(MoveTarget.JointTarget(origin), new MotionOptions(), Blend.ExactStop)
      ]),
      origin,
      Int64.ofInt(900),
      0,
      1e-6);
    independent.waitForMore();
    check(pathMotion.shutdownPlanning() == 0, "scoped shutdown joins the motion's already-aborted planning workers");
    check(!independent.isStopped(), "scoped shutdown leaves another motion's planner running");
    independent.dispose();
    check(ProgramPlanner.shutdown() == 0, "the independent worker is drained before fixture teardown");
    pathSimulationHarness.step(Int64.ofInt(pathTick++));
    check(pathMotion.firedEvents().any(event -> switch event.value {
      case ProcessEventValue.Digital(enabled):
        !enabled;
      case _:
        false;
    }), "manipulator abort restores the safe process value");
    pathSimulationHarness.dispose();
  }

  /** An exact stop that a joint cannot reach inside its completion band faults after the in-position timeout. */
  public function testSettleTimeout():Void {
    for (sag in [0.0, 1e-3]) {
      var fixture = buildContractArmFixture();
      var harness = new SimulationHarness(0.01);
      var runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model,
        new robotkit.profile.RobotProfile()));
      var robot = new SaggingArmRobot("sagging-arm",
        runtime,
        fixture.model.name,
        [for (link in fixture.model.links) link.name],
        [for (joint in fixture.model.joints) joint.name]);
      robot.sag = sag;
      var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
      var compiler = new ProgramCompiler(solver,
        new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
        "work",
        [for (_ in 0...6) 2.0],
        [for (_ in 0...6) 4.0],
        [for (_ in 0...6) 20.0],
        [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
        StartTolerances.uniform(6, 0.02, 0.02, 0.02));
      var motion = new ManipulatorMotion(robot,
        compiler,
        _ -> null,
        () -> runtime.pollEvents(),
        null,
        [for (_ in 0...6) 1e-4]);
      var goal = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
      goal[0] += 0.05;
      var tick = 0;
      for (_ in 0...300) harness.step(Int64.ofInt(++tick));
      motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
        new MotionOptions(), Blend.ExactStop)]));
      while (motion.running && tick < 3000) {
        motion.update(0.01);
        harness.step(Int64.ofInt(++tick));
      }
      if (sag == 0.0) check(motion.completed, 'a joint inside its band completes the stop: ${motion.failure}');
      else {
        var failure = motion.failure == null ? "" : motion.failure;
        check(!motion.completed && failure.indexOf("in-position band") >= 0,
          'a joint held ${sag} off its end faults after the in-position timeout: $failure');
      }
      harness.dispose();
    }
  }

  public function testProcessRunVirtualArmRecovery():Void {
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    var simulationHarness = new SimulationHarness(0.01);
    var simulation = simulationHarness.simulation;
    var blueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    blueprint.channels.push(new ProcessChannelDeclaration("paint.flow", ProcessEventValue.Analog(0.0)));
    var runtime = simulation.addRobot(blueprint);
    var robot = new FaultingArmRobot("process-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var compiler = new ProgramCompiler(solver,
      new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var motion = new ManipulatorMotion(robot, compiler, (_) -> null, () -> runtime.pollEvents());
    var origin = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    var destination = origin.copy();
    destination[0] += 0.2;
    var path = new PosePath("work",
      [new PoseLine(new PoseWaypoint(solver.forward(origin), 0.01, 0.04),
      new PoseWaypoint(solver.forward(destination), 0.01, 0.04),
      OrientationPolicy.Interpolated,
      0.1,
      0.05)]);
    var sprayer = new SimulatedSprayer();
    var adapter = new ChannelToolAdapter();
    adapter.bindSprayerFlow("paint.flow", sprayer, 1.0);
    var tick = 0;
    var device = new ChannelProcessDevice(adapter, "paint.flow", () -> Int64.ofInt(tick * 10000000));
    var recipe = new ProcessRecipe(0.05,
      0.2,
      0.05,
      0.03,
      OrientationPolicy.Interpolated,
      0.05,
      2.0,
      0.0,
      0.03,
      FeedChangePolicy.Adapt);
    var run = new ProcessRun(recipe, path, device, "paint.flow",
      processkit.ProcessMotionState.planned(motion.session));
    var approach = origin.copy();
    approach[0] -= 0.05;
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(approach),
      new MotionOptions(), Blend.ExactStop)]));
    for (_ in 0...600) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (!motion.running) break;
    }
    check(motion.completed, 'arm reaches process start: ${motion.failure}');
    run.start();
    run.update(0.0);
    check(run.state == Ready, "process device becomes ready on the virtual arm");
    motion.run(run.takeProgram());
    check(motion.running, 'initial process program starts: ${motion.failure}');
    var applied = 0;
    var distance = 0.0;
    for (_ in 0...1200) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      var records = motion.firedEvents();
      run.applyRecords([for (i in applied...records.length) records[i]]);
      applied = records.length;
      distance = Math.max(distance, motion.progress().pathDistance);
      run.update(Math.min(distance, path.length()));
      if (sprayer.flow() > 0.0 && distance > path.length() * 0.4) break;
    }
    check(motion.running && sprayer.flow() > 0.0 && distance > path.length() * 0.4,
      'process flow is active midpass at $distance: ${motion.failure}');
    device.setFault("blocked nozzle");
    run.update(distance);
    check(run.state == ControlledInterruption && sprayer.flow() == 0.0,
      "process fault interrupts the pass and makes the tool safe");
    motion.abort();
    check(Equality.equals(motion.sessionState(), Stopping(Discard)), "arm stops before process recovery");
    robot.faultOverride = 42;
    motion.update(0.01);
    check((switch (motion.sessionState()) {
      case Faulted: true;
      default: false;
    }), "runtime fault while stopping latches the shared session");
    device.setFault(null);
    run.update(distance);
    check(run.state == ControlledInterruption, "process recovery waits while the arm session is faulted");
    var settled = false;
    for (_ in 0...500) {
      simulationHarness.step(Int64.ofInt(tick++));
      var snapshot = runtime.snapshot();
      if (snapshot.sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE
        && !snapshot.trajectoryActive && snapshot.trajectoryQueueDepth == 0) {
        settled = true;
        break;
      }
    }
    check(settled, "virtual arm settles before reset");
    robot.faultOverride = 0;
    motion.reset();
    check((switch (motion.sessionState()) {
      case Idle: true;
      default: false;
    }), "explicit arm reset permits recovery");
    simulationHarness.step(Int64.ofInt(tick++));
    run.update(distance);
    check(run.state == Recovery, "process run enters recovery after arm reset");
    var continuation = run.takeProgram();
    var restart = Math.max(0.0, distance - recipe.recoveryBackoff);
    near(run.lastProgramStart, restart, "recovery backs up along the authored path", 1e-6);
    check(run.lastProgramStart < run.interruptedAt, "recovery overlaps the interrupted pass");
    var approachMatches = switch continuation.ops[0] {
      case MoveL(pose, _, _, _, _):
        motionkit.path.PoseMath.distance(pose, path.waypointAt(restart).pose) < 1e-6;
      case _:
        false;
    };
    check(approachMatches, "recovery approaches the backed-off path pose");
    motion.run(continuation);
    check(motion.running, 'recovery program starts from settled arm: ${motion.failure}');
    applied = 0;
    var flowRestored = false;
    var finalOffEvent = false;
    for (_ in 0...1200) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      var records = motion.firedEvents();
      for (i in applied...records.length) {
        var record = records[i];
        if (record.channel == "paint.flow") switch record.value {
          case ProcessEventValue.Analog(value):
            if (value > 0.0) flowRestored = true;
            else if (flowRestored) finalOffEvent = true;
          case _:
        }
        run.applyRecords([record]);
      }
      applied = records.length;
      if (!motion.running) break;
    }
    check(motion.completed && motion.failure == null, 'recovery program completes: ${motion.failure}');
    check(flowRestored, "runtime restores process output on the resumed pass");
    check(finalOffEvent && sprayer.flow() == 0.0, "runtime fires the final safe output event");
    run.update(path.length());
    check(run.state == Completion, "process run completes after resumed pass");
    simulationHarness.dispose();
  }

  public function testManipulatorSessionTransitions():Void {
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    var simulationHarness = new SimulationHarness(0.01);
    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile()));
    var robot = new FaultingArmRobot("session-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var compiler = new ProgramCompiler(solver,
      new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var motion = new ManipulatorMotion(robot, compiler, (_) -> null, () -> runtime.pollEvents());
    var target = [0.08, 0.0, 0.0, 0.0, 0.0, 0.0];
    var home = [for (_ in 0...6) 0.0];
    var longMove = new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(target),
      new MotionOptions(),
      Blend.ExactStop)]);
    var homeMove = new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(home),
      new MotionOptions(), Blend.ExactStop)]);
    var tick = 0;
    motion.run(longMove);
    for (_ in 0...5) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
    }
    motion.abort();
    check(Equality.equals(motion.sessionState(), Stopping(Discard)) && motion.running
      && robot.commandCount("abort") == 1,
      "arm abort keeps the program in Stopping while runtime slows");
    var commandsAtStop = robot.commands.length;
    motion.run(homeMove);
    check(Equality.equals(motion.sessionState(), Stopping(Discard)) && motion.running
      && robot.commands.length == commandsAtStop,
      "arm accepts a replacement program during Stopping without submitting it");
    motion.hold();
    motion.resume();
    check(Equality.equals(motion.sessionState(), Stopping(Discard)) && robot.commands.length == commandsAtStop,
      "arm hold and resume during Stopping do not change state");
    for (_ in 0...800) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (!motion.running) break;
    }
    check(motion.completed && motion.failure == null,
      'arm replacement starts after rest and completes: ${motion.failure}');
    near(robot.snapshot().positions.get(0), 0.0, "arm replacement reaches home from settled stop", 1e-3);

    motion.run(longMove);
    for (_ in 0...5) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
    }
    motion.hold();
    check((switch (motion.sessionState()) {
      case Holding: true;
      default: false;
    }) && robot.commandCount("hold") == 1, "arm running plus hold enters Holding");
    var resumesBefore = robot.commandCount("resume");
    motion.resume();
    check((switch (motion.sessionState()) {
      case Holding: true;
      default: false;
    }) && robot.commandCount("resume") == resumesBefore,
      "arm resume during Holding waits for rest");
    for (_ in 0...800) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (!motion.running) break;
    }
    check(motion.completed && robot.commandCount("resume") == resumesBefore + 1,
      'arm deferred resume sends one runtime command and completes: ${motion.failure}');

    motion.run(homeMove);
    for (_ in 0...5) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
    }
    // Let the owner finish while the host still has its last active plan.
    for (_ in 0...800) {
      simulationHarness.step(Int64.ofInt(tick++));
      if (!robot.snapshot().trajectoryActive) break;
    }
    check(!robot.snapshot().trajectoryActive, "the owner finishes before the host observes completion");
    var holdsBefore = robot.commandCount("hold");
    resumesBefore = robot.commandCount("resume");
    motion.hold();
    motion.update(0.01);
    simulationHarness.step(Int64.ofInt(tick++));
    check((switch (motion.sessionState()) {
      case Held: true;
      default: false;
    }) && robot.commandCount("hold") == holdsBefore && robot.snapshot().faultCode == 0,
      "holding a finished owner plan stays local and preserves the program");
    motion.resume();
    for (_ in 0...800) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (!motion.running) break;
    }
    check(motion.completed && motion.failure == null && robot.commandCount("resume") == resumesBefore,
      "resuming a hold at the finished plan advances without an empty runtime resume");

    motion.run(longMove);
    for (_ in 0...5) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
    }
    motion.abort();
    var commandsBeforeFault = robot.commands.length;
    robot.faultOverride = 42;
    motion.update(0.01);
    check((switch (motion.sessionState()) {
      case Faulted: true;
      default: false;
    }) && robot.commands.length == commandsBeforeFault,
      "arm snapshot fault during Stopping latches Faulted");
    throws(() -> motion.run(longMove), "arm fault blocks new programs until reset");
    robot.faultOverride = 0;
    motion.reset();
    check((switch (motion.sessionState()) {
      case Idle: true;
      default: false;
    }), "arm explicit reset returns Faulted to Idle");
    simulationHarness.dispose();
  }

  public function testMotionProgramContracts():Void {
    var pose = new Transform3(0.2, 0.1, 0.3);
    var path = new PosePath("work",
      [new PoseLine(new PoseWaypoint(new Transform3(0.0, 0.0, 0.0), 0.005, 0.02),
      new PoseWaypoint(new Transform3(0.1, 0.0, 0.0), 0.005, 0.02),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    var events = [
      new PathEvent(0.02, "sprayer.enabled", EventValue.Digital(true)),
      new PathEvent(0.08, "sprayer.enabled", EventValue.Digital(false))
    ];
    var program = new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget([0.1, -0.2]), new MotionOptions(1.0, 2.0), Blend.ExactStop),
      MotionOp.MoveL(pose, "work", 0.2, Blend.ToleranceBlend(0.002)),
      MotionOp.MoveC(new Transform3(0.25, 0.15, 0.3), new Transform3(0.3, 0.1, 0.3), "work", 0.15, Blend.ExactStop),
      MotionOp.FollowPath(path, "work", 0.1, events),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(false)),
      MotionOp.WaitInput("sprayer.ready", InputPredicate.Equals(EventValue.Digital(true)), 2.0)
    ]);
    check(program.ops.length == 6, "motion program retains its ordered operations");
    check(MotionProgram.validate(program.ops) == null, "a structurally valid motion program has no validation error");

    var emptyError = MotionProgram.validate([]);
    check(emptyError != null && emptyError.indexOf("at least one operation") >= 0,
      "empty program validation explains the missing operation");
    var frameError = MotionProgram.validate([MotionOp.MoveL(pose, " ", 0.1, Blend.ExactStop)]);
    check(frameError != null && frameError.indexOf("op 0") >= 0 && frameError.indexOf("frame") >= 0,
      "program validation identifies an operation with a missing frame");
    var feedError = MotionProgram.validate([MotionOp.MoveL(pose, "work", Math.NaN, Blend.ExactStop)]);
    check(feedError != null && feedError.indexOf("feed") >= 0, "program validation rejects a non-finite feed");
    var blendError = MotionProgram.validate([
      MotionOp.MoveL(pose, "work", 0.1, Blend.ToleranceBlend(0.01)),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(false))
    ]);
    check(blendError != null && blendError.indexOf("consecutive moves") >= 0,
      "program validation keeps tolerance blends between moves");
    var timeoutError = MotionProgram.validate([MotionOp.WaitInput("sprayer.ready",
      InputPredicate.Equals(EventValue.Digital(true)),
      0.0)]);
    check(timeoutError != null && timeoutError.indexOf("timeout") >= 0,
      "program validation rejects a non-positive wait timeout");
    var eventOrderError = MotionProgram.validate([MotionOp.FollowPath(path, "work", 0.1, [events[1], events[0]])]);
    check(eventOrderError != null && eventOrderError.indexOf("sorted") >= 0,
      "program validation rejects unsorted path events");
    throws(() -> new MotionProgram([]), "motion program construction rejects invalid structure");
  }

}

private class SeededPoseProbeSolver extends WristBranchSolver {
  public final rejectSeed:Bool;
  public var solveCalls:Int = 0;
  public var sampleCalls:Int = 0;

  public function new(?rejectSeed:Bool = false) {
    super();
    this.rejectSeed = rejectSeed;
  }

  override public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    solveCalls++;
    return rejectSeed ? null : super.solvePose(target, seed, tolerance, freedom);
  }

  override public function sampleCandidates(target:Transform3,
      maxCount:Int,
      tolerance:IkTolerance,
      ?freedom:OrientationPolicy):Array<Array<Float>> {
    sampleCalls++;
    final solution = super.solvePose(target, [for (_ in 0...6) 0.0], tolerance, freedom);
    return solution == null ? [] : [solution];
  }
}

/** Observe successfully submitted publications without replacing the transport
 * or inferring device latency from host-side source replacement callbacks.
 */
private class PublicationObservingRobot extends SimulatedRobot {
  public var publicationObserver:Null<robotkit.execution.ExecutionPlanSubmission->Void>;

  override public function submit(command:robotkit.core.RobotCommand):Void {
    super.submit(command);
    switch command {
      case ExecutionPlan(plan):
        var observer = publicationObserver;
        if (observer != null) observer(plan);
      case _:
    }
  }
}


/** Exact diagnostic capture of the accepted executor publication boundary. */
private class PublishedSourceExport {
  public static function obj(fields:Array<JsonField>):JsonValue return JsonValue.Object(JsonObject.of(fields));

  public static function floats(values:Array<Float>):JsonValue return JsonValue.List([for (value in values)
    JsonValue.Number(value)]);

  public static function nullableFloat(value:Null<Float>):JsonValue return value == null
    ? JsonValue.Null : JsonValue.Number(value);

  public static function describeGeometry(path:motionkit.path.GeometricPath):JsonValue {
    return JsonValue.List([for (piece in path.primitives) switch piece.kind() {
      case Line:
        var a = piece.pointAt(0), b = piece.pointAt(piece.length());
        obj([
          new JsonField("kind", JsonValue.Text("line")),
          new JsonField("start", floats([a.x, a.y])),
          new JsonField("end", floats([b.x, b.y]))
        ]);
      case Arc:
        var arc = cast(piece, motionkit.path.ArcSegment);
        obj([
          new JsonField("kind", JsonValue.Text("arc")),
          new JsonField("center", floats([arc.center.x, arc.center.y])),
          new JsonField("radius", JsonValue.Number(arc.radius)),
          new JsonField("startAngle", JsonValue.Number(arc.startAngle)),
          new JsonField("sweepAngle", JsonValue.Number(arc.sweepAngle))
        ]);
      default:
        throw "Router authored export requires lines and XY arcs";
    }]);
  }

  public static function capture(plan:robotkit.execution.ExecutionPlanSubmission):JsonValue {
    var clock = plan.pathClock;
    if (clock == null || clock.restartFromHeld || Int64.compare(plan.replaceAfterPlanId,
      Int64.ofInt(0)) != 0) throw "Nominal source export needs an ordinary published-clock window";
    return obj([new JsonField("planId", JsonValue.Text(Int64.toStr(plan.planId))),
      new JsonField("modelRevision", JsonValue.Text(Int64.toStr(plan.modelRevision))),
      new JsonField("calibrationRevision", JsonValue.Text(Int64.toStr(plan.calibrationRevision))),
      new JsonField("endsAtRest", JsonValue.Bool(plan.endsAtRest)),
      new JsonField("startPosition", floats(plan.startPosition.toArray())),
      new JsonField("startVelocity", floats(plan.startVelocity.toArray())),
      new JsonField("startAcceleration", floats(plan.startAcceleration.toArray())),
      new JsonField("positionTolerances", floats(plan.positionTolerances.toArray())),
      new JsonField("velocityTolerances", floats(plan.velocityTolerances.toArray())),
      new JsonField("accelerationTolerances", floats(plan.accelerationTolerances.toArray())),
      new JsonField("clock", obj([
        new JsonField("widthPeriods", JsonValue.Integer(Int64.ofInt(clock.widthPeriods))),
        new JsonField("primaryDurationNs", JsonValue.Text(Int64.toStr(clock.primaryDurationNs))),
        new JsonField("margin", JsonValue.Number(clock.derivativeMargin))
      ])),
      new JsonField("segments", JsonValue.List([for (segment in plan.segments) obj([
        new JsonField("startNs", JsonValue.Text(Int64.toStr(segment.timeFromStartNs))),
        new JsonField("durationNs", JsonValue.Text(Int64.toStr(segment.durationNs))),
        new JsonField("coefficients", JsonValue.List([for (row in segment.coefficients) floats(row)]))
      ])])),
      new JsonField("events", JsonValue.List([for (event in plan.events)
      obj([new JsonField("timeNs", JsonValue.Text(Int64.toStr(event.timeNs))),
      new JsonField("channel", JsonValue.Text(event.channel)),
      new JsonField("holdPolicy", JsonValue.Integer(Int64.ofInt(event.holdPolicy.getIndex()))),
      new JsonField("value", switch event.value {
        case Digital(value):
          obj([
            new JsonField("kind", JsonValue.Integer(Int64.ofInt(1))),
            new JsonField("digital", JsonValue.Integer(Int64.ofInt(value ? 1 : 0))),
            new JsonField("analog", JsonValue.Number(0.0)),
            new JsonField("command", JsonValue.Text("")),
            new JsonField("argument", JsonValue.Number(0.0))
          ]);
        case Analog(value):
          obj([
            new JsonField("kind", JsonValue.Integer(Int64.ofInt(2))),
            new JsonField("digital", JsonValue.Integer(Int64.ofInt(0))),
            new JsonField("analog", JsonValue.Number(value)),
            new JsonField("command", JsonValue.Text("")),
            new JsonField("argument", JsonValue.Number(0.0))
          ]);
        case Process(command, argument):
          obj([
            new JsonField("kind", JsonValue.Integer(Int64.ofInt(3))),
            new JsonField("digital", JsonValue.Integer(Int64.ofInt(0))),
            new JsonField("analog", JsonValue.Number(0.0)),
            new JsonField("command", JsonValue.Text(command)),
            new JsonField("argument", JsonValue.Number(argument))
          ]);
      })])]))]);
  }
}
