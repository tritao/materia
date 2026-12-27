import RobotKitRuntime;
import TrajectoryCore;
import machinekit.motionbridge.MachineKitRobotCompiler;
import motionkit.MotionOptions;
import motionkit.event.ChannelKind;
import motionkit.event.EventValue;
import motionkit.event.PathEvent;
import motionkit.kinematics.IkTolerance;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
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
import motionkit.robot.ProgramBlocks;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.ProgramPlanner;
import motionkit.robot.StartTolerances;
import motionkit.testing.MotionKitTestSupport;
import motionkit.testing.MotionKitTestSupport.PlanarSolver;
import motionkit.testing.MotionKitTestSupport.WristBranchSolver;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import robotkit.core.RobotCommand;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.TrajectorySegment;
import robotkit.model.JointType;
import robotkit.runtime.RobotRuntimeError;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import spatialkit.Transform3;
import std.Int64;
import std.crypto.Sha256;
import std.fs.Files;
import std.json.JsonValue;
import trajectorykit.validation.ValidationGuarantee;

/** Program contracts, start tolerances, compilation and background planning. */
class ProgramCompilerTests extends MotionKitTestSupport {
  public function new() {
    super();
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
    var fixtureRobot = new SimulatedRobot("start-tolerances",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    homeGantryFixture(blueprint, runtime, simulationHarness, fixtureRobot);
    var count = ids.length;
    var scales = [for (_ in ids) 0.0];
    for (axis in blueprint.axes) {
      for (slot in 0...axis.jointIds.length) {
        scales[ids.indexOf(axis.jointIds[slot])] =
          Math.abs(axis.jointScales[slot]);
      }
    }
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
    near(plan.positionTolerances()[0], 0.00001, "program compiler preserves tight start position tolerance", 1e-12);
    var segments = [for (segment in plan.segments()) new TrajectorySegment(segment.timeFromStartNs,
      segment.durationNs,
      segment.coefficients)];
    var submission = new ExecutionPlanSubmission(plan.planId,
      plan.modelRevision,
      plan.calibrationRevision,
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
      plan.startPositions().copy(),
      plan.startVelocities().copy(),
      plan.startAccelerations().copy(),
      segments,
      null,
      null,
      plan.positionTolerances().copy(),
      plan.velocityTolerances().copy(),
      plan.accelerationTolerances().copy());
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
      for (joint in 0...6) {
        near(end[joint],
          goal[joint],
          "uncoupled single-coordinate move preserves the other joints",
          1e-6);
      }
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
    check(branchError.contains("op 0 IK discontinuity at path distance"),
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
      [for (_ in 0...3) [1.0, 0.0, 0.0, 0.0, 0.0, 0.0]],
      [for (_ in 0...3) [for (_ in 0...6) 0.0]]),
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
    check(delivered.contains(0) && delivered.contains(1) && cornerBlocks.done
      && cornerBlocks.blocks[0].plans.length
      == 2 && cornerBlocks.blocks[0].plans[0].endsAtRest && cornerBlocks.blocks[0].plans[1].endsAtRest,
      'bounded planning publishes each authored stopped stretch in order, got $delivered');
    for (i in 1...delivered.length) {
      check(delivered[i] >= delivered[i - 1] && delivered[i] - delivered[i - 1] <= 1,
        "a bounded planning step preserves ordered incremental publication");
    }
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
    check(limitError.contains("op 0 joint limit 0 at path distance"),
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
      && blended.notes.length == 1 && blended.notes[0].contains("tolerance blended"),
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
    if (same) {
      for (index in 0...planned.length) {
        var expected = compiled.blocks[index].plans, actual = planned[index].plans;
        same = same && actual.length == expected.length
          && '${planned[index].barrier}' == '${compiled.blocks[index].barrier}';
        if (same) {
          for (plan in 0...actual.length) {
            same = same
              && Math.abs(actual[plan].durationSeconds - expected[plan].durationSeconds) < 1e-12
              && Int64.compare(actual[plan].planId,
              expected[plan].planId) == 0;
          }
        }
      }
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
    check(emptyError != null && emptyError.contains("at least one operation"),
      "empty program validation explains the missing operation");
    var frameError = MotionProgram.validate([MotionOp.MoveL(pose, " ", 0.1, Blend.ExactStop)]);
    check(frameError != null && frameError.contains("op 0") && frameError.contains("frame"),
      "program validation identifies an operation with a missing frame");
    var feedError = MotionProgram.validate([MotionOp.MoveL(pose, "work", Math.NaN, Blend.ExactStop)]);
    check(feedError != null && feedError.contains("feed"), "program validation rejects a non-finite feed");
    var blendError = MotionProgram.validate([
      MotionOp.MoveL(pose, "work", 0.1, Blend.ToleranceBlend(0.01)),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(false))
    ]);
    check(blendError != null && blendError.contains("consecutive moves"),
      "program validation keeps tolerance blends between moves");
    var timeoutError = MotionProgram.validate([MotionOp.WaitInput("sprayer.ready",
      InputPredicate.Equals(EventValue.Digital(true)),
      0.0)]);
    check(timeoutError != null && timeoutError.contains("timeout"),
      "program validation rejects a non-positive wait timeout");
    var eventOrderError = MotionProgram.validate([MotionOp.FollowPath(path, "work", 0.1, [events[1], events[0]])]);
    check(eventOrderError != null && eventOrderError.contains("sorted"),
      "program validation rejects unsorted path events");
    throws(() -> new MotionProgram([]), "motion program construction rejects invalid structure");
  }
}

private class SeededPoseProbeSolver extends WristBranchSolver {
  public final rejectSeed:Bool;
  public var solveCalls:Int = 0;
  public var sampleCalls:Int = 0;

  public function new(rejectSeed:Bool = false) {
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
