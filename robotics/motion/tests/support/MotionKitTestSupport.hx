package materia.motion.testing;

import RobotKitRuntime;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.machine.structural.LinearAxis;
import materia.motion.AxisTarget;
import materia.motion.MotionOptions;
import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.kinematics.AffineJointMap;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.Twist6;
import materia.motion.path.OrientationPolicy;
import materia.motion.robot.MotionSystem;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.SessionState;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import materia.robot.core.Robot;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.RobotStatus;
import materia.robot.core.StopMode;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.recording.RecordingRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.runtime.RobotRuntimeError;
import materia.robot.runtime.RuntimeRobotAdapter;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Transform3;
import std.Int64;

class MotionKitTestSupport {
  public static var assertions:Int = 0;
  public function new() {}

  public function buildContractArmFixture():{model:RobotModel, arm:Manipulator} {
    final model = RobotModel("motionkit-contract-arm");
    final links = [for (name in ["base",
      "shoulder", "upper-arm", "forearm", "wrist-1", "wrist-2", "wrist-3"]) model.addLink(Link(name))];
    final offsets = [
      [0.0, 0.0, 0.089159],
      [0.0, 0.13585, 0.0],
      [0.0, -0.1197, 0.425],
      [0.0, 0.0, 0.39225],
      [0.0, 0.10915, 0.0],
      [0.0, 0.0, 0.09465]
    ];
    final axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]];
    for (joint in 0...6) {
      final value = model.addJoint(Joint('joint-$joint', JointType.Revolute, links[joint], links[joint + 1]));
      value.parentFramePosition = offsets[joint];
      value.axis = axes[joint];
      value.limits.lower = -2.0 * Math.PI;
      value.limits.upper = 2.0 * Math.PI;
    }
    final flange = model.addFrame(Frame("flange", links[6]));
    flange.position = [0.0, 0.0823, 0.0];
    return {model: model, arm: Manipulator(model, links[0].id, flange.id)};
  }

  /** A 7-axis arm with alternating Z/Y axes (the layout of common collaborative arms), limits ±2.9 rad. */
  public function buildSevenAxisArmFixture():{model:RobotModel, arm:Manipulator} {
    final model = RobotModel("motionkit-seven-axis-arm");
    final links = [for (i in 0...8) model.addLink(Link(i == 0 ? "base" : 'link-$i'))];
    final offsets = [0.0, 0.34, 0.0, 0.4, 0.0, 0.4, 0.0];
    for (joint in 0...7) {
      final value = model.addJoint(Joint('joint-$joint', JointType.Revolute, links[joint], links[joint + 1]));
      value.parentFramePosition = [0.0, 0.0, offsets[joint]];
      value.axis = joint % 2 == 0 ? [0.0, 0.0, 1.0] : [0.0, 1.0, 0.0];
      value.limits.lower = -2.9;
      value.limits.upper = 2.9;
      value.limits.velocity = 2.0;
      value.limits.maxAcceleration = 4.0;
    }
    final flange = model.addFrame(Frame("flange", links[7]));
    flange.position = [0.0, 0.0, 0.126];
    return {model: model, arm: Manipulator(model, links[0].id, flange.id)};
  }

  /**
   * A workcell: the contract 6-axis arm (joints ±π) on a 2 m rail along X,
   * and a turntable positioner beside it carrying the workpiece ("work"
   * frame), placed so the arm cannot reach round its far side.
   * Joints in model order: rail, the arm's six, the turntable.
   */
  public function buildWorkcellFixture():{model:RobotModel, group:materia.robot.manipulation.KinematicGroup} {
    final model = RobotModel("motionkit-workcell");
    final floor = model.addLink(Link("floor"));
    final carriage = model.addLink(Link("carriage"));
    final rail = model.addJoint(Joint("rail", JointType.Prismatic, floor, carriage));
    rail.axis = [1.0, 0.0, 0.0];
    rail.includePath = "";
    rail.limits.lower = 0.0;
    rail.limits.upper = 2.0;
    final links = [carriage].concat([for (name in ["shoulder",
      "upper-arm", "forearm", "wrist-1", "wrist-2", "wrist-3"]) model.addLink(Link(name))]);
    final offsets = [
      [0.0, 0.0, 0.089159],
      [0.0, 0.13585, 0.0],
      [0.0, -0.1197, 0.425],
      [0.0, 0.0, 0.39225],
      [0.0, 0.10915, 0.0],
      [0.0, 0.0, 0.09465]
    ];
    final axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]];
    for (joint in 0...6) {
      final value = model.addJoint(Joint('joint-$joint', JointType.Revolute, links[joint], links[joint + 1]));
      value.includePath = "arm";
      value.parentFramePosition = offsets[joint];
      value.axis = axes[joint];
      value.limits.lower = -Math.PI;
      value.limits.upper = Math.PI;
    }
    final flange = model.addFrame(Frame("flange", links[6]));
    flange.position = [0.0, 0.0823, 0.0];
    flange.flangeIncludePath = "arm";
    final table = model.addLink(Link("table"));
    final turntable = model.addJoint(Joint("turntable", JointType.Revolute, floor, table));
    // Two turns either way: a positioner turns the workpiece round and round.
    turntable.parentFramePosition = [0.75, 0.75, 0.1];
    turntable.axis = [0.0, 0.0, 1.0];
    turntable.limits.lower = -4.0 * Math.PI;
    turntable.limits.upper = 4.0 * Math.PI;
    final work = model.addFrame(Frame("work", table));
    work.position = [0.0, 0.0, 0.05];
    for (joint in model.joints) {
      joint.limits.velocity = 1.0;
      joint.limits.maxAcceleration = 2.0;
    }
    return {
      model: model,
      group: materia.robot.manipulation.KinematicGroup(model, floor.id, flange.id, work.id, null)
    };
  }

  public function poseRotationDelta(from:Transform3, to:Transform3, scale:Float):Array<Float> {
    var x = to.qw * -from.qx + to.qx * from.qw + to.qy * -from.qz - to.qz * -from.qy;
    var y = to.qw * -from.qy - to.qx * -from.qz + to.qy * from.qw + to.qz * -from.qx;
    var z = to.qw * -from.qz + to.qx * -from.qy - to.qy * -from.qx + to.qz * from.qw;
    var w = to.qw * from.qw - to.qx * -from.qx - to.qy * -from.qy - to.qz * -from.qz;
    if (w < 0.0) {
      x = -x;
      y = -y;
      z = -z;
      w = -w;
    }
    final sinHalf = Math.sqrt(x * x + y * y + z * z);
    if (sinHalf < 1e-12) return [0.0, 0.0, 0.0];
    final angleScale = 2.0 * Math.atan2(sinHalf, w) * scale / sinHalf;
    return [x * angleScale, y * angleScale, z * angleScale];
  }

  public function runMotion(machine:MotionSystem, harness:SimulationHarness):Void {
    var tick = 0;
    final homeStatus = machine.homingStatus();
    final maximumTicks = homeStatus != "Idle" && homeStatus != "Complete" && homeStatus != "Fault" ? 60000 : 2000;
    while (machine.isMoving()) {
      harness.step();
      machine.update();
      tick++;
      if (tick > maximumTicks) {
        final snapshot = machine.robot.snapshot();
        throw 'MotionKit trajectory did not complete: safety=${snapshot.safety} fault=${snapshot.faultCode} session=${snapshot.sessionState} active=${snapshot.trajectoryActive} queue=${snapshot.trajectoryQueueDepth} time=${snapshot.trajectoryTimeNs} duration=${snapshot.trajectoryDurationNs} committed=${snapshot.committedUntilNs}';
      }
    }
    for (_ in 0...4) harness.step();
  }

  var gantryBlueprint_:Null<MotionSystemBlueprint> = null;

  /** Reuse the unchanging CAD fixture; every trial still owns fresh runtime and simulation state. */
  public function gantryBlueprint():MotionSystemBlueprint {
    var compiled = gantryBlueprint_;
    if (compiled == null) {
      compiled =
        MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(200, 60,
        40)),
        0.1,
        0.4);
      gantryBlueprint_ = compiled;
    }
    return compiled;
  }

  /** Establish actual switch references before fixtures submit ordinary gantry plans. */
  public function homeGantryFixture(blueprint:MotionSystemBlueprint,
      runtime:materia.robot.runtime.RobotRuntime,
      harness:SimulationHarness,
      ?fixtureRobot:Robot,
      ?fixtureMotion:MotionSystem):Int {
    final model = blueprint.model;
    final robot:Robot = fixtureRobot ?? SimulatedRobot("homing-fixture",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    final homing = fixtureMotion ?? MotionSystem(robot, blueprint);
    homing.configureRuntimeHoming(runtime, () -> {}, harness.simulation.homingSides(0));
    var tick = 1;
    harness.step(Int64.ofInt(tick));
    homing.home();
    while (homing.homingStatus() != "Complete" && tick < 60000) {
      harness.step(Int64.ofInt(++tick));
      homing.update(harness.simulation.fixedTimestepSeconds);
    }
    check(homing.homingStatus() == "Complete", "Gantry fixture establishes physical switch references");
    return tick;
  }

  /**
   * Starts a streamed x move, injects an event at eventTick, optionally
   * resumes once the machine has come to rest, and runs until everything has
   * settled. Returns the commanded X reference after every tick, and checks emitted counters separately.
   */
  public function gantryReferenceTrial(queueSupport:Bool,
      eventTick:Int,
      event:(MotionSystem) -> Void,
      resumeAfterStop:Bool,
      ?begin:(MotionSystem) -> Void):Array<Float> {
    final blueprint = gantryBlueprint();
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = RuntimeRobotAdapter("limits",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name],
      {
        ownsRuntime: false,
        startRuntime: false,
        faultMessage: "simulated runtime fault",
        executionPolicy: queueSupport ? null : materia.robot.core.ExecutionCapabilities.unavailable()
      });
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    if (queueSupport) homeGantryFixture(blueprint, runtime, simulationHarness, robot, machine);
    if (begin == null) machine.moveAxes([AxisTarget("x", 0.15)], MotionOptions(0.05, 0.4));
    else begin(machine);
    final load = materia.robot.model.DriveLoads.basicForAxis(blueprint.model, "x");
    if (load == null || !(load.stepResolution() > 0)) throw "Gantry trial needs an emitted-step resolution";
    final halfStep = 0.5 * load.stepResolution();
    final positions:Array<Float> = [];
    final counters:Array<Float> = [];
    var previousReference = robot.snapshot().setpointPositions.get(0);
    var tick = 0;
    var stillTicks = 0;
    function step():Void {
      machine.update();
      tick++;
      try simulationHarness.step() catch (error:Exception)
        throw 'gantry trial (queue $queueSupport, event at $eventTick) failed at tick $tick: $error';
      final observation = robot.snapshot();
      final position = observation.setpointPositions.get(0);
      final counter = observation.positions.get(0);
      // The simulation samples emitted counters before staging the next owner-cycle reference.
      check(counter >= Math.min(previousReference, position) - halfStep - 1e-9
        && counter <= Math.max(previousReference, position) + halfStep + 1e-9,
        'emitted counter follows the adjacent owner references at event $eventTick, tick $tick');
      stillTicks = (positions.length > 0
        && Math.abs(position - positions[positions.length - 1]) < 1e-12
        && Math.abs(counter - counters[counters.length - 1]) < 1e-12) ? stillTicks + 1 : 0;
      positions.push(position);
      counters.push(counter);
      previousReference = position;
      if (tick > 3000) throw 'gantry trial at tick $eventTick did not settle';
    }
    for (_ in 0...eventTick) step();
    event(machine);
    if (resumeAfterStop) {
      stillTicks = 0;
      while (stillTicks < 3) step();
      machine.resume();
    }
    stillTicks = 0;
    while (machine.isMoving() || stillTicks < 3) step();
    near(counters[counters.length - 1], positions[positions.length - 1],
      "settled emitted counter follows the held reference", halfStep + 1e-9);
    check(peakSecondDifference(counters) <= peakSecondDifference(positions)
      + 4 * halfStep / (0.01 * 0.01) + 1e-9,
      "emitted acceleration stays within the reference plus the quantization envelope");
    simulationHarness.dispose();
    return positions;
  }

  public function peakSecondDifference(positions:Array<Float>):Float {
    var peak = 0.0;
    for (index in 2...positions.length) {
      peak = Math.max(peak,
        Math.abs(positions[index] - 2.0 * positions[index - 1] + positions[index - 2]) / (0.01 * 0.01));
    }
    return peak;
  }

  /**
   * Over any rig, recording every observed joint each tick: begin a
   * motion, inject an event at eventTick, optionally resume once at rest, and
   * run until settled.
   */
  public function rigTrial(rig:TrialRig,
      eventTick:Int,
      event:(MotionSystem) -> Void,
      resumeAfterStop:Bool,
      begin:(MotionSystem) -> Void):Array<Array<Float>> {
    return rigTrialTrace(rig, eventTick, event, resumeAfterStop, begin).counters;
  }

  /** Paired commanded references and emitted counters from each owner publication. */
  public function rigTrialTrace(rig:TrialRig,
      eventTick:Int,
      event:(MotionSystem) -> Void,
      resumeAfterStop:Bool,
      begin:(MotionSystem) -> Void):{
        references:Array<Array<Float>>,
        counters:Array<Array<Float>>
      } {
    final machine = rig.machine;
    begin(machine);
    final positions:Array<Array<Float>> = [];
    final references:Array<Array<Float>> = [];
    var tick = 0;
    var stillTicks = 0;
    function step():Void {
      machine.update();
      rig.harness.step();
      tick++;
      final snapshot = rig.robot.snapshot();
      final current = snapshot.positions.toArray();
      final reference = snapshot.setpointPositions.toArray();
      var still = positions.length > 0;
      if (still) {
        for (joint in 0...current.length) {
          if (Math.abs(current[joint] - positions[positions.length - 1][joint])
            >= 1e-12 || Math.abs(reference[joint] - references[references.length - 1][joint]) >= 1e-12) {
            still = false;
          }
        }
      }
      stillTicks = still ? stillTicks + 1 : 0;
      positions.push(current);
      references.push(reference);
      if (tick > 4000) throw 'rig trial at tick $eventTick did not settle';
    }
    for (_ in 0...eventTick) step();
    event(machine);
    if (resumeAfterStop) {
      stillTicks = 0;
      while (stillTicks < 3) step();
      machine.resume();
    }
    stillTicks = 0;
    while (machine.isMoving() || stillTicks < 3) step();
    rig.harness.dispose();
    return {references: references, counters: positions};
  }

  public function jointPeak(positions:Array<Array<Float>>, joint:Int):Float {
    var peak = 0.0;
    for (index in 2...positions.length) {
      peak = Math.max(peak,
        Math.abs(positions[index][joint]
        - 2.0 * positions[index - 1][joint] + positions[index - 2][joint]) / (0.01 * 0.01));
    }
    return peak;
  }

  public function gantryRig(queueSupport:Bool):TrialRig {
    final blueprint = gantryBlueprint();
    final simulationHarness = SimulationHarness(0.01);
    final runtime = simulationHarness.simulation.addRobot(blueprint.runtime);
    final robot = RuntimeRobotAdapter("rig",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name],
      {
        ownsRuntime: false,
        startRuntime: false,
        faultMessage: "simulated runtime fault",
        executionPolicy: queueSupport ? null : materia.robot.core.ExecutionCapabilities.unavailable()
      });
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    if (queueSupport) homeGantryFixture(blueprint, runtime, simulationHarness, robot, machine);
    return TrialRig(machine, simulationHarness, robot);
  }

  public function segmentDistance(x:Float, y:Float, ax:Float, ay:Float, bx:Float, by:Float):Float {
    final dx = bx - ax;
    final dy = by - ay;
    final alpha = Math.max(0.0, Math.min(1.0, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)));
    final px = ax + alpha * dx - x;
    final py = ay + alpha * dy - y;
    return Math.sqrt(px * px + py * py);
  }

  public function dualMotorRig(queueSupport:Bool):TrialRig {
    // The second motor is geared 2:1 and mounted reversed, so its joint moves
    // twice as far, the other way, with twice the speed and acceleration.
    final model = RobotModel("dual-motor-geared");
    final base = model.addLink(Link("gantry.base"));
    final left = model.addLink(Link("gantry.left"));
    final right = model.addLink(Link("gantry.right"));
    final leftJoint = model.addJoint(Joint("x.left", JointType.Prismatic, base, left, "x.left"));
    final rightJoint = model.addJoint(Joint("x.right", JointType.Prismatic, left, right, "x.right"));
    leftJoint.limits.lower = 0.0;
    leftJoint.limits.upper = 0.08;
    leftJoint.limits.velocity = 0.1;
    leftJoint.limits.maxAcceleration = 0.4;
    rightJoint.limits.lower = -0.16;
    rightJoint.limits.upper = 0.0;
    rightJoint.limits.velocity = 0.2;
    rightJoint.limits.maxAcceleration = 0.8;
    final blueprint = MotionSystemBlueprint.fromRobotModel(model,
      [MotionAxisBlueprint("x", ["x.left", "x.right"], 0.0, 0.08, 0.08, 0.4,
      {homePosition: 0.0, jointScales: [1.0, -2.0], jointOffsets: [0.0, 0.0]})]);
    final simulationHarness = SimulationHarness(0.01);
    final runtime = simulationHarness.simulation.addRobot(blueprint.runtime);
    final recording = RobotRecording();
    final robot = RecordingRobot(RuntimeRobotAdapter("dual-motor-geared",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name],
      {
        ownsRuntime: false,
        startRuntime: false,
        faultMessage: "simulated runtime fault",
        executionPolicy: queueSupport ? null : materia.robot.core.ExecutionCapabilities.unavailable()
      }),
      recording);
    return TrialRig(MotionSystem.fromBlueprint(robot, blueprint), simulationHarness, robot, recording);
  }

  /** Unwraps a move that started at once because the machine was at rest. */
  public function planned(value:Null<Trajectory>):Trajectory {
    if (value == null) throw "Move was deferred behind a stop but was expected to start at once";
    return value;
  }

  public function trajectoryStates(value:Trajectory):Array<materia.motion.trajectory.TrajectoryState> {
    final result = [];
    final duration = value.durationSeconds();
    for (index in 0...101) result.push(value.evaluate(duration * index / 100.0));
    return result;
  }

  public function peakChordAcceleration(value:Trajectory, joint:Int):Float {
    var peak = 0.0;
    for (index in 0...501) {
      peak = Math.max(peak,
        Math.abs(value.evaluate(value.durationSeconds() * index / 500.0).accelerations[joint]));
    }
    return peak;
  }

  public function check(value:Bool, message:String):Void {
    if (!value) throw message;
    MotionKitTestSupport.assertions++;
  }

  public function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void {
    check(Math.abs(actual - expected) <= tolerance * Math.max(1.0, Math.abs(expected)),
      '$message: $actual != $expected');
  }

  public function throws(action:() -> Void, message:String):Void {
    var didThrow = false;
    try action() catch (_:Exception) didThrow = true;
    check(didThrow, message);
  }
}

/** Deterministic IK branch switch at a synthetic wrist singularity. */
class WristBranchSolver implements KinematicsSolver {
  public function affineMap():Null<AffineJointMap> return null;
  public function fork():KinematicsSolver return this;

  final jump:Bool;
  public function new(jump:Bool = true) this.jump = jump;
  public function jointCount():Int return 6;
  public function forward(q:Array<Float>):Transform3 return Transform3(q[0]);
  public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    final q = seed.copy();
    q[0] = target.x;
    q[4] = !jump || target.x < 0.5 ? 0.1 : -2.0;
    return q;
  }
  public function sampleCandidates(target:Transform3,
      maxCount:Int, tolerance:IkTolerance, ?freedom:OrientationPolicy):Array<Array<Float>> {
    final q = solvePose(target, [for (_ in 0...6) 0.0], tolerance);
    return q == null ? [] : [q];
  }
  public function solvePath(request:materia.motion
    .kinematics.PathRequest):Array<Null<Array<Float>>> return request.followPointByPoint(this);
  public function solveDifferential(q:Array<Float>,
      twist:Twist6,
      ?redundancyRate:Array<Float>,
      ?freedom:OrientationPolicy):Null<Array<Float>> return [
        twist.linearX,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0
      ];
}

class PlanarSolver implements KinematicsSolver {
  public function affineMap():Null<AffineJointMap> return null;
  public function fork():KinematicsSolver return this;

  public function new() {}
  public function jointCount():Int return 6;
  public function forward(q:Array<Float>):Transform3 return Transform3(q[0], q[1]);
  public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    final q = seed.copy();
    q[0] = target.x;
    q[1] = target.y;
    return q;
  }
  public function sampleCandidates(target:Transform3,
      maxCount:Int, tolerance:IkTolerance, ?freedom:OrientationPolicy):Array<Array<Float>> {
    final q = solvePose(target, [for (_ in 0...6) 0.0], tolerance);
    return q == null ? [] : [q];
  }
  public function solvePath(request:materia.motion
    .kinematics.PathRequest):Array<Null<Array<Float>>> return request.followPointByPoint(this);
  public function solveDifferential(q:Array<Float>,
      twist:Twist6,
      ?redundancyRate:Array<Float>,
      ?freedom:OrientationPolicy):Null<Array<Float>> return [
        twist.linearX,
        twist.linearY,
        0.0,
        0.0,
        0.0,
        0.0
      ];
}

/** Virtual robot probe for state transitions and runtime command assertions. */
class SessionTransitionRobot implements Robot {
  public final inner:Robot;
  public final commands:Array<RobotCommand> = [];
  public var stops:Int = 0;
  public var faultOverride:Int = 0;
  public var tagOverride:Null<Int64> = null;
  public var rejectNext:Bool = false;

  public function new(inner:Robot) this.inner = inner;
  public function id():RobotId return inner.id();
  public function status():RobotStatus return inner.status();
  public function description():RobotDescription return inner.description();
  public function capabilities():RobotCapabilities return inner.capabilities();
  public function snapshot():RobotSnapshot {
    final value = inner.snapshot();
    if (faultOverride == 0 && tagOverride == null) return value;
    return RobotSnapshot(value.id, value.sourceSequence, value.sourceTimestampNs, {
      positions: value.positions.toArray(),
      velocities: value.velocities.toArray(),
      efforts: value.efforts.toArray(),
      setpointPositions: value.setpointPositions.toArray()
    }, value.mode, faultOverride == 0 ? value.faultCode : faultOverride, {
      receivedTimestampNs: value.receivedTimestampNs,
      sensors: value.sensors.toArray(),
      sourceClockId: value.sourceClockId,
      receivedClockId: value.receivedClockId,
      safety: value.safety,
      trajectoryQueueDepth: value.trajectoryQueueDepth,
      trajectoryActive: value.trajectoryActive,
      trajectoryTimeNs: value.trajectoryTimeNs,
      trajectoryDurationNs: value.trajectoryDurationNs,
      trajectoryTag: tagOverride ?? value.trajectoryTag,
      trajectoryTagTimeNs: value.trajectoryTagTimeNs,
      sessionState: value.sessionState,
      activePlanId: value.activePlanId,
      committedUntilNs: value.committedUntilNs,
      queueEndTimeNs: value.queueEndTimeNs
    });
  }
  public function streams():materia.robot.streams.SensorStreams return inner.streams();
  public function events(afterOrdinal:Int64,
      max:Int):Array<materia.robot.core.RobotEvent> return inner.events(afterOrdinal,
    max);
  public function fault():Null<RobotFault> return inner.fault();
  public function submit(command:RobotCommand):Void {
    if (rejectNext) {
      rejectNext = false;
      throw RobotRuntimeError(RobotKitRuntimeConstants.RK_ERROR_INVALID_STATE, "runtime.submitPlan");
    }
    inner.submit(command);
    commands.push(command);
  }
  public function stop(mode:StopMode):Void {
    inner.stop(mode);
    stops++;
  }
  public function resetSafety():Void inner.resetSafety();
  public function setChangeListener(listener:Null<(RobotId) -> Void>):Void inner.setChangeListener(listener);
  public function close():Void inner.close();

  public function planCount():Int return commandCount("plan");
  public function commandCount(kind:String):Int {
    var count = 0;
    for (command in commands) {
      switch command {
        case ExecutionPlan(_):
          if (kind == "plan") count++;
        case Resume:
          if (kind == "resume") count++;
        case Hold:
          if (kind == "hold") count++;
        case Abort:
          if (kind == "abort") count++;
        case _:
      }
    }
    return count;
  }
}

class SessionTransitionRig implements std.Disposable {
  public final harness:SimulationHarness;
  @:borrowed public final simulation:Simulation;
  public final robot:SessionTransitionRobot;
  public final machine:MotionSystem;
  public final options:MotionOptions = MotionOptions(0.05, 0.2);
  var tick:Int = 0;

  public function new(id:String) {
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(LinearAxis(23, 10, 80), "x", 0.08, 0.4);
    harness = SimulationHarness(0.01);
    simulation = harness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    robot = SessionTransitionRobot(SimulatedRobot(id,
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]));
    machine = MotionSystem.fromBlueprint(robot, blueprint);
  }

  public function start():Void {
    machine.moveAxes([AxisTarget("x", 0.07)], options);
    advance(5);
  }

  public function advance(count:Int):Void {
    for (_ in 0...count) {
      machine.update();
      harness.step(Int64.ofInt(tick++));
    }
  }

  public function settleStop():Void {
    var steps = 0;
    while (!(switch (machine.sessionState()) {
      case SessionState.Idle: true;
      default: false;
    }) && !(switch (machine.sessionState()) {
      case SessionState.Running: true;
      default: false;
    })) {
      advance(1);
      if (++steps > 500) throw "session stop did not settle";
    }
  }

  public function settleHold():Void {
    var steps = 0;
    while ((switch (machine.sessionState()) {
      case SessionState.Holding: true;
      default: false;
    })) {
      advance(1);
      if (++steps > 500) throw "session hold did not settle";
    }
  }

  public function dispose():Void harness.dispose();
}

/** Robot wrapper that can hold submitted commands back, to simulate transport delay. */
class LaggingRobot implements Robot {
  public var lagging:Bool = false;
  public var lateRejections:Int = 0;
  public var replacementAttempts:Int = 0;
  public var lastReplacementLeadNs:Int64 = Int64.ofInt(0);
  final inner:Robot;
  var heldCommands:Array<RobotCommand> = [];

  public function new(inner:Robot) this.inner = inner;

  public function release():Void {
    lagging = false;
    for (command in heldCommands) inner.submit(command);
    heldCommands = [];
  }

  public function id():RobotId return inner.id();
  public function status():RobotStatus return inner.status();
  public function description():RobotDescription return inner.description();
  public function capabilities():RobotCapabilities return inner.capabilities();
  public function snapshot():RobotSnapshot return inner.snapshot();
  public function streams():materia.robot.streams.SensorStreams return inner.streams();
  public function events(afterOrdinal:Int64,
      max:Int):Array<materia.robot.core.RobotEvent> return inner.events(afterOrdinal,
    max);
  public function fault():Null<RobotFault> return inner.fault();
  public function submit(command:RobotCommand):Void {
    if (command is ExecutionPlan(plan)) {
      if (Int64.compare(plan.replaceAfterPlanId, Int64.ofInt(0)) != 0) {
        replacementAttempts++;
        lastReplacementLeadNs = Int64.sub(plan.replaceAfterTimeNs, inner.snapshot().committedUntilNs);
        if (lateRejections > 0) {
          lateRejections--;
          throw RobotRuntimeError(RobotKitRuntimeConstants.RK_ERROR_INVALID_STATE, "runtime.submitPlan");
        }
      }
    }
    if (lagging) heldCommands.push(command);
    else inner.submit(command);
  }
  public function stop(mode:StopMode):Void inner.stop(mode);
  public function resetSafety():Void inner.resetSafety();
  public function setChangeListener(listener:Null<(RobotId) -> Void>):Void inner.setChangeListener(listener);
  public function close():Void inner.close();
}

/** Virtual arm with an injectable snapshot fault for lifecycle transitions. */
class FaultingArmRobot extends SimulatedRobot {
  public var faultOverride:Int = 0;
  public final commands:Array<RobotCommand> = [];

  public function new(id:RobotId,
      runtime:materia.robot.runtime.RobotRuntime,
      name:String,
      links:Array<String>,
      joints:Array<String>) super(id,
    runtime,
    name,
    links,
    joints);

  override public function submit(command:RobotCommand):Void {
    super.submit(command);
    commands.push(command);
  }

  public function commandCount(kind:String):Int {
    var count = 0;
    for (command in commands) {
      if (switch command {
        case Hold:
          kind == "hold";
        case Resume:
          kind == "resume";
        case Abort:
          kind == "abort";
        case ExecutionPlan(_):
          kind == "plan";
        case _:
          false;
      }) {
        count++;
      }
    }
    return count;
  }

  override public function snapshot():RobotSnapshot {
    final value = super.snapshot();
    if (faultOverride == 0) return value;
    return RobotSnapshot(value.id, value.sourceSequence, value.sourceTimestampNs, {
      positions: value.positions.toArray(),
      velocities: value.velocities.toArray(),
      efforts: value.efforts.toArray(),
      setpointPositions: value.setpointPositions.toArray()
    }, value.mode, faultOverride, {
      receivedTimestampNs: value.receivedTimestampNs,
      sensors: value.sensors.toArray(),
      sourceClockId: value.sourceClockId,
      receivedClockId: value.receivedClockId,
      safety: value.safety,
      trajectoryQueueDepth: value.trajectoryQueueDepth,
      trajectoryActive: value.trajectoryActive,
      trajectoryTimeNs: value.trajectoryTimeNs,
      trajectoryDurationNs: value.trajectoryDurationNs,
      trajectoryTag: value.trajectoryTag,
      trajectoryTagTimeNs: value.trajectoryTagTimeNs,
      sessionState: value.sessionState,
      activePlanId: value.activePlanId,
      committedUntilNs: value.committedUntilNs,
      queueEndTimeNs: value.queueEndTimeNs
    });
  }
}

/** A simulated arm whose first joint reads `sag` away from where it stands: a load its drive cannot hold out. */
class SaggingArmRobot extends SimulatedRobot {
  public var sag:Float = 0.0;

  override public function snapshot():RobotSnapshot {
    final value = super.snapshot();
    final positions = value.positions.toArray();
    positions[0] += sag;
    return RobotSnapshot(value.id, value.sourceSequence, value.sourceTimestampNs, {
      positions: positions,
      velocities: value.velocities.toArray(),
      efforts: value.efforts.toArray(),
      setpointPositions: value.setpointPositions.toArray()
    }, value.mode, value.faultCode, {
      receivedTimestampNs: value.receivedTimestampNs,
      sensors: value.sensors.toArray(),
      sourceClockId: value.sourceClockId,
      receivedClockId: value.receivedClockId,
      safety: value.safety,
      trajectoryQueueDepth: value.trajectoryQueueDepth,
      trajectoryActive: value.trajectoryActive,
      trajectoryTimeNs: value.trajectoryTimeNs,
      trajectoryDurationNs: value.trajectoryDurationNs,
      trajectoryTag: value.trajectoryTag,
      trajectoryTagTimeNs: value.trajectoryTagTimeNs,
      sessionState: value.sessionState,
      activePlanId: value.activePlanId,
      committedUntilNs: value.committedUntilNs,
      queueEndTimeNs: value.queueEndTimeNs
    });
  }
}

/** A simulated machine for sweep trials. */
class TrialRig {
  public final recording:Null<RobotRecording>;

  public function new(public final machine:MotionSystem, public final harness:SimulationHarness,
      public final robot:Robot, ?recording:RobotRecording) {
    this.recording = recording;
  }
}

/** Real endpoint with deterministic pending ACKs at the runtime boundary. */
@:access(materia.robot.runtime.RobotRuntime) class PendingRestartRuntime extends materia.robot.runtime.RobotRuntime {
  public var queueFull:Int = 0;
  public final restartSequences:Array<Int> = [];
  public function new(source:materia.robot.runtime.RobotRuntime,
      blueprint:materia.robot.runtime.RobotRuntimeBlueprint) super(source.endpoint,
    blueprint);
  override public function submitPlan(plan:ExecutionPlanSubmission, sequence:Int):Void {
    if (plan.pathClock != null && plan.pathClock.restartFromHeld) {
      restartSequences.push(sequence);
      if (queueFull > 0) {
        queueFull--;
        throw RobotRuntimeError(RobotKitRuntimeConstants.RK_ERROR_QUEUE_FULL, "runtime.submitPlan");
      }
    }
    super.submitPlan(plan, sequence);
  }
}
