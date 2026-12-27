import machinekit.motionbridge.MachineKitRobotCompiler;
import machinekit.structural.LinearAxis;
import motionkit.kinematics.AffineJointMap;
import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.KinematicsSolver;
import motionkit.kinematics.PathRequest;
import motionkit.kinematics.Twist6;
import motionkit.path.OrientationPolicy;
import motionkit.robot.CompiledProgram;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.ProgramBlock;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.PublishedPathClockSettings;
import motionkit.robot.SessionState;
import motionkit.robot.StartTolerances;
import motionkit.testing.MotionKitTestSupport;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import robotkit.model.JointType;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import spatialkit.Transform3;
import std.Int64;

/** Ownership of a physically consumed prefix is independent of HOLD state. */
@:access(motionkit.robot.ManipulatorMotion) @:access(motionkit.trajectory.ExecutionPlan) class PublishedProgramTests extends MotionKitTestSupport {
  public function new() super();

  public function testHeldSuccessorRetiresProgramPrefix():Void {
    var blueprint = MachineKitRobotCompiler.compileLinearAxis(new LinearAxis(23, 10, 80), "x", 0.08, 0.4);
    for (joint in blueprint.model.joints) {
      joint.limits.setJerk(joint.type == JointType.Prismatic ? 10.0 : 100000.0,
        "Synthetic program ownership fixture, not a hardware rating");
    }
    var deployment = RobotRuntimeCompiler.compile(blueprint.model,
      new robotkit.profile.RobotProfile(),
      blueprint.runtime.revision,
      blueprint.runtime.calibrationRevision);
    var harness = new SimulationHarness(0.001);
    var runtime = harness.simulation.addRobot(deployment);
    var robot = new SimulatedRobot("published-program-owner",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    var origin = robot.snapshot().setpointPositions.get(0);
    var whole = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Trajectory.nanoseconds(3.0),
      coefficients: [[origin, 0.0, 0.0, 0.1 / 27.0, -0.15 / 81.0, 0.06 / 243.0]]
    }]);
    var firstMotion = whole.sliceTicks(Int64.ofInt(0), Trajectory.nanoseconds(1.5));
    var nextMotion = whole.sliceTicks(Trajectory.nanoseconds(1.5), Trajectory.nanoseconds(3.0));
    var limits = new ValidationLimits(1, Int64.ofInt(deployment.revision), Int64.ofInt(deployment.calibrationRevision));
    limits.velocity(0, 0.08);
    limits.acceleration(0, 0.4);
    limits.jerk(0, 1.0);
    function certify(value:Trajectory, id:Int):ExecutionPlan {
      var state = value.evaluate(0.0);
      return ExecutionPlan.create(value,
        limits,
        Int64.ofInt(id),
        state.positions,
        state.velocities,
        state.accelerations,
        [1e-6],
        [1e-6],
        [1e-6]);
    }
    var first = certify(firstMotion, 1), next = certify(nextMotion, 2);
    first.endsAtRest = false;
    var compiler = new ProgramCompiler(new PublishedProgramAxisSolver(),
      limits,
      "world",
      [0.08],
      [0.4],
      [1.0],
      ["Synthetic ownership fixture"],
      StartTolerances.uniform(1, 1e-6, 1e-6, 1e-6));
    var settings = new PublishedPathClockSettings(0.001, 60, 0.001);
    var motion = new ManipulatorMotion(robot,
      compiler,
      _ -> null,
      () -> ({events: [], overflow: false}),
      [0],
      null,
      null,
      settings);
    var block = new ProgramBlock([first, next],
      [10, 11],
      null,
      [0.005, 0.01],
      [[0.0, 0.005], [0.005, 0.01]],
      [[0.0, 1.5], [0.0, 1.5]]);
    motion.runCompiled(new CompiledProgram([block], []));
    check(motion.failure == null, "published program starts through the normal runner");
    // fromCompiled transfers plan owners into its own aligned block arrays.
    var planning = motion.planner;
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
    var held = motion.executor.heldSource();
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
  public function forward(q:Array<Float>):Transform3 return new Transform3(q[0]);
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
