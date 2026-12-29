import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.machine.structural.LinearAxis;
import materia.motion.kinematics.AffineJointMap;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.Twist6;
import materia.motion.path.OrientationPolicy;
import materia.motion.robot.CompiledProgram;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.ProgramBlock;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.PublishedPathClockSettings;
import materia.motion.robot.SessionState;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.model.JointType;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Transform3;
import std.Int64;

/** Ownership of a physically consumed prefix is independent of HOLD state. */
@:access(materia.motion.robot.ManipulatorMotion) @:access(materia.motion
  .trajectory.ExecutionPlan) class PublishedProgramTests extends MotionKitTestSupport {
  public function new() super();

  public function testHeldSuccessorRetiresProgramPrefix():Void {
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(LinearAxis(23, 10, 80), "x", 0.08, 0.4);
    for (joint in blueprint.model.joints) {
      joint.limits.setJerk(joint.type == JointType.Prismatic ? 10.0 : 100000.0,
        "Synthetic program ownership fixture, not a hardware rating");
    }
    final deployment = RobotRuntimeCompiler.compile(blueprint.model,
      materia.robot.profile.RobotProfile(),
      blueprint.runtime.revision,
      blueprint.runtime.calibrationRevision);
    final harness = SimulationHarness(0.001);
    final runtime = harness.simulation.addRobot(deployment);
    final robot = SimulatedRobot("published-program-owner",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final origin = robot.snapshot().setpointPositions.get(0);
    final whole = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Trajectory.nanoseconds(3.0),
      coefficients: [[origin, 0.0, 0.0, 0.1 / 27.0, -0.15 / 81.0, 0.06 / 243.0]]
    }]);
    final firstMotion = whole.sliceTicks(Int64.ofInt(0), Trajectory.nanoseconds(1.5));
    final nextMotion = whole.sliceTicks(Trajectory.nanoseconds(1.5), Trajectory.nanoseconds(3.0));
    final limits = ValidationLimits(1, Int64.ofInt(deployment.revision), Int64.ofInt(deployment.calibrationRevision));
    limits.velocity(0, 0.08);
    limits.acceleration(0, 0.4);
    limits.jerk(0, 1.0);
    function certify(value:Trajectory, id:Int):ExecutionPlan {
      final state = value.evaluate(0.0);
      return ExecutionPlan.create(value,
        limits,
        Int64.ofInt(id),
        {positions: state.positions, velocities: state.velocities, accelerations: state.accelerations},
        {position: [1e-6], velocity: [1e-6], acceleration: [1e-6]});
    }
    final first = certify(firstMotion, 1);
    final next = certify(nextMotion, 2);
    first.endsAtRest = false;
    final compiler = ProgramCompiler(PublishedProgramAxisSolver(),
      limits,
      "world",
      {
        maxVelocity: [0.08],
        maxAcceleration: [0.4],
        maxJerk: [1.0],
        jerkProvenance: ["Synthetic ownership fixture"],
        startTolerances: StartTolerances.uniform(1, 1e-6, 1e-6, 1e-6)
      });
    final settings = PublishedPathClockSettings(0.001, 60, 0.001);
    final motion = ManipulatorMotion(robot,
      compiler,
      _ -> null,
      () -> ({events: [], overflow: false}),
      [0],
      {pathClock: settings});
    var block = ProgramBlock([first, next],
      [10, 11],
      null,
      [0.005, 0.01],
      [[0.0, 0.005], [0.005, 0.01]],
      [[0.0, 1.5], [0.0, 1.5]]);
    motion.runCompiled(CompiledProgram([block], []));
    check(motion.failure == null, "published program starts through the normal runner");
    // fromCompiled transfers plan owners into its own aligned block arrays.
    final planning = motion.planner;
    if (planning == null) throw "Compiled program lost its planner owner";
    block = planning.blocks.blocks[0];
    check(motion.startedPlans == 1, "queue publication does not count a future original as started");
    var tick = 0;
    function step():Void {
      motion.update(0.001);
      harness.step(Int64.ofInt(tick++));
    }
    for (_ in 0...1480) step();
    motion.hold();
    for (_ in 0...220) step();
    check(motion.failure == null && motion.sessionState() == Held,
      "runner observes physical Held after crossing a source boundary");
    check(block.plans.length == 1 && block.plans[0] == next && first.isClosed(),
      "runner retires the consumed source and its aligned metadata while Held");
    check(motion.startedPlans == 2, "physically current successor advances the original-plan count once");
    final held = motion.executor.heldSource();
    check(held != null && held.plan == next, "runner selects the actual Held successor for normal restart planning");
    check(motion.progress().op == 11, "Held progress belongs to the successor operation");
    for (_ in 0...20) step();
    check(motion.startedPlans == 2 && block.plans.length == 1,
      "repeated Held observations retain exactly one source owner");
    motion.shutdownPlanning();
    firstMotion.dispose();
    nextMotion.dispose();
    whole.dispose();
    harness.dispose();
  }
}

/** The precompiled runner fixture never asks this one-axis solver for IK. */
private class PublishedProgramAxisSolver implements KinematicsSolver {
  public function new() {}
  public function jointCount():Int return 1;
  public function fork():KinematicsSolver return this;
  public function affineMap():Null<AffineJointMap> return null;
  public function forward(q:Array<Float>):Transform3 return Transform3(q[0]);
  public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> return [target.x];
  public function sampleCandidates(target:Transform3,
      maxCount:Int, tolerance:IkTolerance, ?freedom:OrientationPolicy):Array<Array<Float>> return [[target.x]];
  public function solveDifferential(q:Array<Float>,
      twist:Twist6,
      ?redundancyRate:Array<Float>,
      ?freedom:OrientationPolicy):Null<Array<Float>> return [twist.linearX];
  public function solvePath(request:PathRequest):Array<Null<Array<Float>>> return request.followPointByPoint(this);
}
