import RobotKitRuntime;
import TrajectoryCore;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.MotionOptions;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.kinematics.IkTolerance;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.program.Blend;
import materia.motion.program.InputPredicate;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ProgramBlocks;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.ProgramPlanner;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.testing.MotionKitTestSupport.PlanarSolver;
import materia.motion.testing.MotionKitTestSupport.WristBranchSolver;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.core.RobotCommand;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.JointType;
import materia.robot.runtime.RobotRuntimeError;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.trajectory.validation.ValidationGuarantee;
import materia.spatial.Transform3;
import std.Int64;
import std.crypto.Sha256;
import std.fs.Files;
import std.json.JsonValue;

/** Program contracts, start tolerances, compilation and background planning. */
class ProgramCompilerTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testProgramStartTolerances():Void {
    final blueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(80, 80,
      80)),
      0.1,
      0.4);
    final solver = AxisKinematics(blueprint);
    final model = blueprint.model;
    final ids = [for (joint in model.joints) joint.id];
    final simulationHarness = SimulationHarness(0.01);
    final runtime = simulationHarness.simulation.addRobot(blueprint.runtime);
    final fixtureRobot = SimulatedRobot("start-tolerances",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    homeGantryFixture(blueprint, runtime, simulationHarness, fixtureRobot);
    final count = ids.length;
    final scales = [for (_ in ids) 0.0];
    for (axis in blueprint.axes) {
      for (slot in 0...axis.jointIds.length) {
        scales[ids.indexOf(axis.jointIds[slot])] =
          Math.abs(axis.jointScales[slot]);
      }
    }
    final speeds = [for (joint in model.joints) joint.limits.requireVelocity()];
    final accelerations = [for (joint in model.joints) joint.limits.requireAcceleration()];
    final jerks = [for (scale in scales) 10.0 * scale];
    final limits = ValidationLimits(count,
      Int64.ofInt(blueprint.runtime.revision),
      runtime.snapshot().calibrationRevision);
    for (joint in 0...count) {
      final bound = model.joints[joint].limits;
      limits.position(joint, bound.lower, bound.upper);
      limits.velocity(joint, speeds[joint]);
      limits.acceleration(joint, accelerations[joint]);
      limits.jerk(joint, jerks[joint]);
    }
    var rejectedLength = false;
    try ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: speeds,
        maxAcceleration: accelerations,
        maxJerk: jerks,
        jerkProvenance: [for (_ in jerks) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances([0.00001], [for (_ in ids) 0.02], [for (_ in ids) 0.02])
      }) catch (_:Exception) rejectedLength =
      true;
    check(rejectedLength, "program compiler rejects incomplete start tolerances");
    var rejectedNegative = false;
    try StartTolerances([0.00001,
      -1.0, 0.00001], [0.02, 0.02, 0.02], [0.02, 0.02, 0.02]) catch (_:Exception) rejectedNegative = true;
    check(rejectedNegative, "program compiler rejects negative start tolerances");
    var rejectedNonfinite = false;
    try StartTolerances([0.00001,
      Math.NaN, 0.00001], [0.02, 0.02, 0.02], [0.02, 0.02, 0.02]) catch (_:Exception) rejectedNonfinite = true;
    check(rejectedNonfinite, "program compiler rejects non-finite start tolerances");

    final compiler = ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: speeds,
        maxAcceleration: accelerations,
        maxJerk: jerks,
        jerkProvenance: [for (_ in jerks) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances([for (scale in scales) 0.00001 * scale],
          [for (scale in scales) 0.02 * scale],
          [for (scale in scales) 0.02 * scale])
      },
      {
        cartesianResolution: 0.01,
        maxJointJump: 0.5,
        positionTolerance: 0.005,
        orientationTolerance: 0.02,
        perJointMaxJump: [for (scale in scales) 0.5 * scale],
        jointIds: ids,
        couplings: model.couplings
      });
    final start = [for (_ in ids) 0.0];
    final goal = start.copy();
    for (slot in 0...blueprint.axes[0].jointIds.length) {
      final joint = ids.indexOf(blueprint.axes[0].jointIds[slot]);
      start[joint] = blueprint.axes[0].jointScales[slot] * 0.001;
      goal[joint] = blueprint.axes[0].jointScales[slot] * 0.01;
    }
    final compiled = compiler.compile(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal), MotionOptions(),
      Blend.ExactStop)]),
      start,
      Int64.ofInt(812));
    final plan = compiled.blocks[0].plans[0];
    near(plan.positionTolerances()[0], 0.00001, "program compiler preserves tight start position tolerance", 1e-12);
    final segments = [for (segment in plan.segments()) TrajectorySegment(segment.timeFromStartNs,
      segment.durationNs,
      segment.coefficients)];
    final submission = ExecutionPlanSubmission(plan.planId, plan.modelRevision, plan.calibrationRevision,
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: plan.startPositions().copy(),
        velocity: plan.startVelocities().copy(),
        acceleration: plan.startAccelerations().copy()
      }, segments, {
        positionTolerances: plan.positionTolerances().copy(),
        velocityTolerances: plan.velocityTolerances().copy(),
        accelerationTolerances: plan.accelerationTolerances().copy()
      });
    var rejectedAtRuntime = false;
    try fixtureRobot.submit(materia.robot.core.RobotCommand.ExecutionPlan(submission)) catch (error:Exception) {
      if ((error is RobotRuntimeError)) {
        final nativeError = cast(error, RobotRuntimeError);
        rejectedAtRuntime = nativeError.status == RobotKitRuntimeConstants.RK_ERROR_INVALID_STATE;
        if (!rejectedAtRuntime) throw error;
      }
    }
    check(rejectedAtRuntime, "runtime rejects compiled program whose start exceeds tight tolerance");
    simulationHarness.dispose();
    compiled.dispose();

  }

  public function testProgramCompiler():Void {
    final fixture = buildContractArmFixture();
    final solver = ManipulatorKinematics(fixture.arm, 1e-8);
    final limits = ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...6) limits.jerk(joint, 20.0);
    final velocity = [for (_ in 0...6) 2.0];
    final acceleration = [for (_ in 0...6) 4.0];
    final jerk = [for (_ in 0...6) 20.0];
    final compiler = ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    final start = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    final goal = start.copy();
    goal[0] += 0.05;
    final program = MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
      MotionOptions(), Blend.ExactStop)]);
    final compiled = compiler.compile(program, start, Int64.ofInt(100));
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
      final single = compiler.compile(MotionProgram([MotionOp.MoveJ(target, MotionOptions(), Blend.ExactStop)]),
        start,
        Int64.ofInt(100));
      defer single.dispose();
      final plan = single.blocks[0].plans[0];
      final end = plan.evaluate(plan.durationSeconds).positions;
      for (joint in 0...6) {
        near(end[joint],
          goal[joint],
          "uncoupled single-coordinate move preserves the other joints",
          1e-6);
      }
    }

    final outputBeforeWait = compiler.compile(MotionProgram([
      MotionOp.SetOutput("spindle.speed", EventValue.Analog(8000.0)),
      MotionOp.WaitInput("spindle.at_speed", InputPredicate.Equals(EventValue.Digital(true)), 3.0)
    ]),
      start,
      Int64.ofInt(150));
    check(outputBeforeWait.blocks.length == 1 && outputBeforeWait.blocks[0].plans.length == 1,
      "output before a wait gets a plan in the preceding block");
    final startup = outputBeforeWait.blocks[0].plans[0];
    check(startup.events.length == 1 && Int64.compare(startup.events[0].timeNs, Int64.ofInt(0)) == 0,
      "spindle output fires at the start of the wait's preceding plan");
    near(startup.durationSeconds, 0.01, "stationary output plan lasts one controller cycle", 1e-9);
    near(startup.evaluate(startup.durationSeconds).positions[0],
      start[0],
      "output plan holds the starting position",
      1e-9);
    outputBeforeWait.dispose();

    final startPose = solver.forward(start);
    final endQ = start.copy();
    endQ[0] += 0.025;
    final endPose = solver.forward(endQ);
    final path = PosePath("work",
      [PoseLine(PoseWaypoint(startPose, 0.005, 0.02),
      PoseWaypoint(endPose, 0.005, 0.02),
      OrientationPolicy.Interpolated,
      0.1,
      0.1)]);
    final pathProgram = MotionProgram([
      MotionOp.FollowPath(path,
        "work",
        0.1,
        [PathEvent(path.length() * 0.5, "sprayer.enabled", EventValue.Digital(true))]),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(false)),
      MotionOp.WaitInput("sprayer.ready", InputPredicate.Equals(EventValue.Digital(true)), 2.0),
      MotionOp.MoveJ(MoveTarget.JointTarget(start), MotionOptions(), Blend.ExactStop),
      MotionOp.Dwell(0.1)
    ]);
    final lowered = compiler.compile(pathProgram, start, Int64.ofInt(200));
    check(lowered.blocks.length == 2 && lowered.blocks[0].plans.length == 1 && lowered.blocks[1].plans.length == 1,
      "WaitInput splits a path and a return move into separate blocks");
    final pathPlan = lowered.blocks[0].plans[0];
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

    final line = compiler.compile(MotionProgram([MotionOp.MoveL(endPose, "work", 0.1, Blend.ExactStop)]),
      start,
      Int64.ofInt(300));
    check(line.blocks[0].plans[0].report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "MoveL meets the sampled Cartesian tolerance");
    line.dispose();
    final poseMove =
      compiler.compile(MotionProgram([MotionOp.MoveJ(MoveTarget.PoseTarget(solver.forward([for (_ in 0...6) 0.0]),
      "work", null),
      MotionOptions(),
      Blend.ExactStop)]),
      start,
      Int64.ofInt(301));
    check(poseMove.blocks[0].plans.length == 1, "MoveJ resolves a reachable 6R pose through candidate IK");
    poseMove.dispose();

    final seededPoseSolver = SeededPoseProbeSolver();
    final seededPoseCompiler = ProgramCompiler(seededPoseSolver,
      limits,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    final poseTarget = Transform3(0.25);
    final seededPoseMove =
      seededPoseCompiler.compile(MotionProgram([MotionOp.MoveJ(MoveTarget.PoseTarget(poseTarget, "work", null),
      MotionOptions(),
      Blend.ExactStop)]),
      start,
      Int64.ofInt(302));
    check(seededPoseSolver.solveCalls == 1 && seededPoseSolver.sampleCalls == 0,
      "a pose move uses the current posture's IK branch before multistart sampling");
    seededPoseMove.dispose();

    final fallbackPoseSolver = SeededPoseProbeSolver(true);
    final fallbackPoseCompiler = ProgramCompiler(fallbackPoseSolver,
      limits,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    final fallbackPoseMove =
      fallbackPoseCompiler.compile(MotionProgram([MotionOp.MoveJ(MoveTarget.PoseTarget(poseTarget, "work", null),
      MotionOptions(),
      Blend.ExactStop)]),
      start,
      Int64.ofInt(303));
    check(fallbackPoseSolver.solveCalls == 1 && fallbackPoseSolver.sampleCalls == 1,
      "an unreachable seeded pose move falls back to the alternate IK branches");
    fallbackPoseMove.dispose();

    final branchSolver = WristBranchSolver();
    final branchCompiler = ProgramCompiler(branchSolver,
      limits,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.05,
        maxJointJump: 0.5
      });
    final branchPath = PosePath("work",
      [PoseLine(PoseWaypoint(Transform3(0.0), 0.005, 0.02),
      PoseWaypoint(Transform3(1.0), 0.005, 0.02),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    var branchError = "";
    try branchCompiler.compile(MotionProgram([MotionOp.FollowPath(branchPath, "work", 0.1, [])]),
      [0.0, 0.0, 0.0, 0.0, 0.1, 0.0],
      Int64.ofInt(400)) catch (error:Exception) branchError = '$error';
    check(branchError.contains("op 0 IK discontinuity at path distance"),
      "a wrist-branch jump is rejected with its op and path distance");

    final linearSolver = WristBranchSolver(false);
    final linearCompiler = ProgramCompiler(linearSolver,
      limits,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.05
      });
    final linearPath = PosePath("work",
      [PoseLine(PoseWaypoint(Transform3(0.0), 0.005, 0.02),
      PoseWaypoint(Transform3(0.1), 0.005, 0.02),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    final linearProgram = MotionProgram([MotionOp.FollowPath(linearPath,
      "work",
      0.1,
      [PathEvent(0.05, "sprayer.enabled", EventValue.Digital(true), 0.02)])]);
    final linearPlan = linearCompiler.compile(linearProgram, [0.0, 0.0, 0.0, 0.0, 0.1, 0.0], Int64.ofInt(500));
    final reference = ToppraPathTiming().time(JointPathSamples([0.0, 0.05, 0.1],
      [[0.0, 0.0, 0.0, 0.0, 0.1, 0.0], [0.05, 0.0, 0.0, 0.0, 0.1, 0.0], [0.1, 0.0, 0.0, 0.0, 0.1, 0.0]],
      [for (_ in 0...3) [1.0, 0.0, 0.0, 0.0, 0.0, 0.0]],
      [for (_ in 0...3) [for (_ in 0...6) 0.0]]),
      PathTimingLimits(velocity, acceleration, [0.1, 0.1]));
    check(Int64.compare(linearPlan.blocks[0].plans[0].events[0].timeNs,
      Trajectory.nanoseconds(reference.distanceToTime(0.05) - 0.02)) == 0,
      "FollowPath event follows the lowered distance-to-time law and lead");
    reference.releaseDistanceMap();
    reference.trajectory.dispose();
    linearPlan.dispose();
    // A path that turns back keeps its authored stop. Bounded worker steps
    // publish the first stretch before completing the second.
    final cornerPath = PosePath("work",
      [
        PoseLine(PoseWaypoint(Transform3(0.0), 0.005, 0.02),
          PoseWaypoint(Transform3(0.1), 0.005, 0.02),
          OrientationPolicy.Fixed,
          0.1,
          0.1),
        PoseLine(PoseWaypoint(Transform3(0.1), 0.005, 0.02),
          PoseWaypoint(Transform3(0.05), 0.005, 0.02),
          OrientationPolicy.Fixed,
          0.1,
          0.1)
      ]);
    final cornerBlocks = ProgramBlocks();
    final stepping = linearCompiler.begin(MotionProgram([MotionOp.FollowPath(cornerPath, "work", 0.1, [])]),
      [0.0, 0.0, 0.0, 0.0, 0.1, 0.0],
      Int64.ofInt(503),
      0,
      cornerBlocks);
    final delivered:Array<Int> = [];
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
    final bounded = ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(1));
    bounded.position(0, -0.1, 0.05);
    final boundedCompiler = ProgramCompiler(linearSolver,
      bounded,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.05
      });
    var limitError = "";
    try boundedCompiler.compile(linearProgram,
      [0.0, 0.0, 0.0, 0.0, 0.1, 0.0], Int64.ofInt(501)) catch (error:Exception) limitError = '$error';
    check(limitError.contains("op 0 joint limit 0 at path distance"),
      "path joint-limit diagnostics identify the op, joint, and distance");
    final yaw = Transform3(0.0, 0.0, 0.0, 0.0, 0.0, Math.sin(Math.PI / 4.0), Math.cos(Math.PI / 4.0));
    final freePath = PosePath("work",
      [PoseLine(PoseWaypoint(Transform3(), 0.005, 0.02),
      PoseWaypoint(yaw, 0.005, 0.02),
      OrientationPolicy.FreeAboutTool,
      0.1,
      0.1)]);
    final freePlan = linearCompiler.compile(MotionProgram([MotionOp.FollowPath(freePath, "work", 0.1, [])]),
      [0.0, 0.0, 0.0, 0.0, 0.1, 0.0],
      Int64.ofInt(502));
    check(freePlan.blocks[0].plans[0].report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "FreeAboutTool accepts a free twist about the tool axis");
    freePlan.dispose();

    final planarCompiler = ProgramCompiler(PlanarSolver(),
      limits,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in jerk) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.005
      });
    final blended = planarCompiler.compile(MotionProgram([
      MotionOp.MoveL(Transform3(0.05, 0.0), "work", 0.1, Blend.ToleranceBlend(0.005)),
      MotionOp.MoveL(Transform3(0.05, 0.05), "work", 0.1, Blend.ExactStop)
    ]),
      [for (_ in 0...6) 0.0],
      Int64.ofInt(503));
    check(blended.blocks.length == 1 && blended.blocks[0].plans.length == 1
      && blended.notes.length == 1 && blended.notes[0].contains("tolerance blended"),
      "planar MoveL corner uses C3 tolerance blending in one timed plan");
    final blendedPlan = blended.blocks[0].plans[0];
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
    final turn = Math.PI / 6.0;
    final shallow = planarCompiler.compile(MotionProgram([
      MotionOp.MoveL(Transform3(0.05, 0.0), "work", 0.1, Blend.ToleranceBlend(0.001)),
      MotionOp.MoveL(Transform3(0.05 + 0.05 * Math.cos(turn), 0.05 * Math.sin(turn)), "work", 0.1, Blend.ExactStop)
    ]),
      [for (_ in 0...6) 0.0],
      Int64.ofInt(504));
    final shallowCheck = shallow.blocks[0].plans[0].report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE];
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
    final fixture = buildContractArmFixture();
    final solver = ManipulatorKinematics(fixture.arm, 1e-8);
    final limits = ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...6) limits.jerk(joint, 20.0);
    final compiler = ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: [for (_ in 0...6) 2.0],
        maxAcceleration: [for (_ in 0...6) 4.0],
        maxJerk: [for (_ in 0...6) 20.0],
        jerkProvenance: [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    final start = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    final ops:Array<MotionOp> = [];
    for (index in 0...6) {
      final goal = start.copy();
      goal[0] += index % 2 == 0 ? 0.05 : 0.0;
      ops.push(MotionOp.MoveJ(MoveTarget.JointTarget(goal), MotionOptions(), Blend.ExactStop));
      if (index == 2) ops.push(MotionOp.Dwell(0.1));
    }
    final program = MotionProgram(ops);
    final compiled = compiler.compile(program, start, Int64.ofInt(300));
    final planner = ProgramPlanner(compiler, program, start, Int64.ofInt(300), 0, 1e9);
    while (!planner.blocks.done && planner.failure == null) planner.waitForMore();
    final planned = planner.blocks.finishedBlocks();
    var same = planner.failure == null && planned.length == compiled.blocks.length;
    if (same) {
      for (index in 0...planned.length) {
        final expected = compiled.blocks[index].plans;
        final actual = planned[index].plans;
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
    final paced = ProgramPlanner(compiler, program, start, Int64.ofInt(400), 0, 1e-6);
    paced.waitForMore();
    std.time.Clock.sleep(0.2);
    paced.poll();
    check(paced.blocks.blocks[0].plans.length == 1 && !paced.isStopped(),
      "the planner waits once its lookahead is planned");
    paced.started(1);
    while (paced.blocks.blocks[0].plans.length < 2) paced.waitForMore();
    check(paced.blocks.blocks[0].plans.length == 2, "starting a plan lets the planner plan the next");
    final delivered = paced.blocks.blocks[0].plans.copy();
    paced.dispose();
    var waited = 0;
    while (!paced.isStopped() && waited++ < 200) std.time.Clock.sleep(0.01);
    check(paced.isStopped() && delivered[0].isClosed() && delivered[1].isClosed(),
      "disposing a waiting planner stops its worker and disposes its plans");

    // Keep both workers waiting on bounded lookahead before checking their registration.
    // An unbounded worker may finish before active() is observed.
    final running = ProgramPlanner(compiler, program, start, Int64.ofInt(500), 0, 1e-6);
    final waiting = ProgramPlanner(compiler, program, start, Int64.ofInt(600), 0, 1e-6);
    running.waitForMore();
    waiting.waitForMore();
    check(ProgramPlanner.active() >= 2, "planners with a worker still going are counted");
    check(ProgramPlanner.shutdown() == 0 && ProgramPlanner.active() == 0 && running.isStopped() && waiting.isStopped(),
      "a shutdown stops every worker and waits for them");
    running.dispose();
    waiting.dispose();
  }

  public function testMotionProgramContracts():Void {
    final pose = Transform3(0.2, 0.1, 0.3);
    final path = PosePath("work",
      [PoseLine(PoseWaypoint(Transform3(0.0, 0.0, 0.0), 0.005, 0.02),
      PoseWaypoint(Transform3(0.1, 0.0, 0.0), 0.005, 0.02),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    final events = [
      PathEvent(0.02, "sprayer.enabled", EventValue.Digital(true)),
      PathEvent(0.08, "sprayer.enabled", EventValue.Digital(false))
    ];
    final program = MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget([0.1, -0.2]), MotionOptions(1.0, 2.0), Blend.ExactStop),
      MotionOp.MoveL(pose, "work", 0.2, Blend.ToleranceBlend(0.002)),
      MotionOp.MoveC(Transform3(0.25, 0.15, 0.3), Transform3(0.3, 0.1, 0.3), "work", 0.15, Blend.ExactStop),
      MotionOp.FollowPath(path, "work", 0.1, events),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(false)),
      MotionOp.WaitInput("sprayer.ready", InputPredicate.Equals(EventValue.Digital(true)), 2.0)
    ]);
    check(program.ops.length == 6, "motion program retains its ordered operations");
    check(MotionProgram.validate(program.ops) == null, "a structurally valid motion program has no validation error");

    final emptyError = MotionProgram.validate([]);
    check(emptyError != null && emptyError.contains("at least one operation"),
      "empty program validation explains the missing operation");
    final frameError = MotionProgram.validate([MotionOp.MoveL(pose, " ", 0.1, Blend.ExactStop)]);
    check(frameError != null && frameError.contains("op 0") && frameError.contains("frame"),
      "program validation identifies an operation with a missing frame");
    final feedError = MotionProgram.validate([MotionOp.MoveL(pose, "work", Math.NaN, Blend.ExactStop)]);
    check(feedError != null && feedError.contains("feed"), "program validation rejects a non-finite feed");
    final blendError = MotionProgram.validate([
      MotionOp.MoveL(pose, "work", 0.1, Blend.ToleranceBlend(0.01)),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(false))
    ]);
    check(blendError != null && blendError.contains("consecutive moves"),
      "program validation keeps tolerance blends between moves");
    final timeoutError = MotionProgram.validate([MotionOp.WaitInput("sprayer.ready",
      InputPredicate.Equals(EventValue.Digital(true)),
      0.0)]);
    check(timeoutError != null && timeoutError.contains("timeout"),
      "program validation rejects a non-positive wait timeout");
    final eventOrderError = MotionProgram.validate([MotionOp.FollowPath(path, "work", 0.1, [events[1], events[0]])]);
    check(eventOrderError != null && eventOrderError.contains("sorted"),
      "program validation rejects unsorted path events");
    throws(() -> MotionProgram([]), "motion program construction rejects invalid structure");
  }
}

private class SeededPoseProbeSolver extends WristBranchSolver {
  public var solveCalls:Int = 0;
  public var sampleCalls:Int = 0;

  public function new(public final rejectSeed:Bool = false) {
    super();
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
