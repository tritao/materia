import RobotKitRuntime;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.machine.structural.LinearAxis;
import materia.motion.AxisTarget;
import materia.motion.Feed;
import materia.motion.MotionOptions;
import materia.motion.Pose;
import materia.motion.event.ChannelDeclaration;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.HoldPolicy;
import materia.motion.event.PathEvent;
import materia.motion.event.TimedEvent;
import materia.motion.path.GeometricPath;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PathPoint;
import materia.motion.path.PoseArc;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.planner.PathPlanningOptions;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.MotionSystem;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ValidationLimits;
import materia.process.motion.ToolpathPosePath;
import materia.process.path.Toolpath;
import materia.process.path.ToolpathPoint;
import materia.robot.device.DeviceBinding;
import materia.robot.device.DeviceLayout;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.TrajectorySegment;
import materia.robot.kinematics.RobotKinematics;
import materia.robot.model.JointType;
import materia.robot.model.Transmission;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeError;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

class ProcessTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testPoseProcessPath():Void {
    final a = PoseWaypoint(Transform3(), 0.001, 0.01);
    final b = PoseWaypoint(Transform3(1.0, 0.0, 0.0), 0.002, 0.02);
    final path = PosePath("work", [PoseLine(a, b, OrientationPolicy.Interpolated, 0.1, 0.2)]);
    near(path.length(), 1.0, "line length", 1e-9);
    near(path.poseAt(0.5).x, 0.5, "line midpoint", 1e-9);
    near(path.waypointAt(1.0).positionTolerance, 0.002, "endpoint tolerance", 1e-9);
    final arc = PoseArc(PoseWaypoint(Transform3(1, 0, 0), 0.001, 0.01),
      PoseWaypoint(Transform3(0, 1, 0), 0.001, 0.01),
      PoseWaypoint(Transform3(-1, 0, 0), 0.001, 0.01),
      OrientationPolicy.Interpolated,
      0.2);
    near(arc.length(), Math.PI, "semicircle length", 1e-9);
    near(arc.waypointAt(arc.length() / 2).pose.y, 1.0, "arc through via", 1e-9);
    final rotated = PoseLine(a,
      PoseWaypoint(Transform3(0, 0, 0, 0, 0, 1, 0), 0.001, 0.01),
      OrientationPolicy.Interpolated,
      0.1,
      0.2);
    near(rotated.length(), 0.1 * Math.PI, "rotation metric", 1e-9);
    final points = [false, true, false, true, false, true, false];
    final toolpoints:Array<ToolpathPoint> = [];
    for (i in 0...points.length) {
      toolpoints.push(ToolpathPoint(Transform3.from(Vec3(i * 0.1, 0, 0), Quat.identity()),
        0.2,
        points[i]));
    }
    final converted = ToolpathPosePath.convert(Toolpath("work", toolpoints), "sprayer.flow");
    check(converted.events.length == 6, "three process spans have six events");
    near(converted.events[0].distance, 0.1, "first process transition", 1e-9);
    near(converted.events[5].distance, 0.6, "last process transition", 1e-9);
  }

  public function testMotionEventContracts():Void {
    final pathEvent = PathEvent(0.25, "sprayer.flow", EventValue.Analog(0.4), 0.02, HoldPolicy.SafeWhileHeld);
    near(pathEvent.distance, 0.25, "path event retains its authored distance");
    near(pathEvent.leadSeconds, 0.02, "path event retains its actuator lead");
    check(pathEvent.channel == "sprayer.flow", "path event retains its channel");
    check(switch pathEvent.value {
      case Analog(value):
        Math.abs(value - 0.4) < 1e-12;
      case _:
        false;
    }, "path event retains its typed value");

    final timed = TimedEvent(Int64.parseString("123456789"),
      "sprayer.enabled",
      EventValue.Digital(true),
      HoldPolicy.RestoreOnResume);
    check(Int64.compare(timed.timeNs, Int64.parseString("123456789")) == 0,
      "timed event uses plan-relative nanoseconds");
    check(switch timed.value {
      case Digital(value):
        value;
      case _:
        false;
    }, "timed event retains a digital value");

    final channel = ChannelDeclaration("sprayer.flow", ChannelKind.Analog, EventValue.Analog(0.0));
    check(channel.id == "sprayer.flow", "channel declaration retains its stable ID");
    check(switch channel.safeValue {
      case Analog(value):
        value == 0.0;
      case _:
        false;
    }, "channel declaration retains its safe value");

    throws(() -> PathEvent(-0.1, "sprayer.flow", EventValue.Analog(0.0)),
      "path event rejects a negative distance");
    throws(() -> PathEvent(0.0, " ", EventValue.Digital(false)), "path event rejects an empty channel");
    throws(() -> PathEvent(0.0, "sprayer.flow", EventValue.Analog(Math.NaN)),
      "path event rejects a non-finite analog value");
    throws(() -> PathEvent(0.0, "sprayer.command", EventValue.Process("", 0.0)),
      "path event rejects an empty process command");
    throws(() -> TimedEvent(Int64.ofInt(-1), "sprayer.enabled", EventValue.Digital(false)),
      "timed event rejects a negative path time");
    throws(() -> ChannelDeclaration("sprayer.flow", ChannelKind.Analog, EventValue.Digital(false)),
      "channel declaration rejects a mismatched safe value");
  }

  public function testLinearAxisCompilesToRobotModel():Void {
    final axis = LinearAxis(23, 10, 80);
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.1, 0.4);
    check(blueprint.model.links.length == 3, "linear axis compiles frame, carriage and screw rigid bodies");
    check(blueprint.model.joints.length == 2, "linear axis compiles travel and motor shaft joints");
    final joint = blueprint.model.joints[0];
    check(joint.id == "x/carriage-slide" && joint.name == "x/carriage-slide", "linear axis uses a stable joint ID");
    check(joint.type == materia.robot.model.JointType.Prismatic, "linear axis is prismatic");
    near(joint.limits.upper, 0.08, "MachineKit stroke becomes the logical upper limit");
    near(joint.limits.requireVelocity(),
      Math.min(0.1, axis.motor.usableSpeed(24) / Math.abs(blueprint.model.couplings[0].ratio)),
      "compiled axis keeps the motor-derived rate");
    check(blueprint.model.actuators.length == 1 && blueprint.model.actuators[0].id.contains(axis.motor.designation),
      "compiled actuator retains motor identity");
    final expectedRatio = 2.0
      * Math.PI / (axis.nut.travelPerRevolution() * MachineKitRobotCompiler.MILLIMETRES_TO_METRES);
    check(switch blueprint.model.actuators[0].transmission {
      case SimpleTransmission(jointId, ratio, offset):
        jointId == "x/coupling" && ratio == 1.0 && offset == 0.0;
    }, "the motor drives its physical shaft joint");
    near(blueprint.model.couplings[0].ratio, expectedRatio, "the resolved assembly supplies the screw ratio");
    check(expectedRatio < 0.0, "right-hand screw rotates negative to move the carriage along +Z");
    check(blueprint.model.actuators[0].assumed.contains("rotor inertia"),
      "physical axis compilation retains its motor assumption labels");
    near(blueprint.axes[0].jointScales[0], 1.0, "transmission-derived single-joint mapping keeps the old scale");
    near(blueprint.axes[0].jointOffsets[0], 0.0, "transmission-derived single-joint mapping keeps the old offset");
  }

  public function testLeadScrewActuatorRateLimitsPlans():Void {
    final axis = LinearAxis(23, 10, 80);
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.1, 0.4);
    final actuator = blueprint.model.actuators[0];
    final ratio = Math.abs(blueprint.model.couplings[0].ratio);
    actuator.maxRate = 0.02 * ratio;
    blueprint.model.materializeLimits();
    final limited = RobotRuntimeCompiler.compile(blueprint.model, materia.robot.profile.RobotProfile());
    near(limited.joints[0].requireRate(), 0.02, "lead-screw motor rate converts to the tighter joint-space limit");
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(limited);
    final plan = ExecutionPlanSubmission(Int64.ofInt(1), Int64.ofInt(limited.revision),
      Int64.ofInt(limited.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: [0.0],
        velocity: [0.0],
        acceleration: [0.0]
      }, [TrajectorySegment(Int64.ofInt(0), Int64.ofInt(1000000000), [[
        0.0,
        0.03
      ]])]);
    var rejectedForLimit = false;
    try runtime.submitPlan(plan, 1) catch (error:Exception) {
      if ((error is RobotRuntimeError)) {
        final nativeError = cast(error, RobotRuntimeError);
        rejectedForLimit = nativeError.status == RobotKitRuntimeConstants.RK_ERROR_LIMIT;
      }
    }
    check(rejectedForLimit, "runtime rejects a plan faster than the converted motor rate limit");
    simulationHarness.dispose();
  }

  public function testCompiledAxisRunsThroughSimulation():Void {
    final axis = LinearAxis(23, 10, 80);
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.1, 0.4);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("single-axis",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);

    machine.home();
    check(machine.isMoving(), "home creates a motion command");
    machine.update();
    simulationHarness.step(Int64.ofInt(0));
    check(!machine.isMoving(), "zero-distance home completes deterministically");

    machine.moveAxes([AxisTarget("x", 0.04)], MotionOptions(0.08, 0.4));
    var tick = 1;
    while (machine.isMoving()) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
      if (tick > 1000) throw "single-axis trajectory did not complete";
    }
    for (_ in 0...4) simulationHarness.step(Int64.ofInt(tick++));
    final snapshot = robot.snapshot();
    near(snapshot.positions.get(0), 0.04, "simulated robot reaches the MotionKit axis target", 1e-5);
    simulationHarness.dispose();
  }

  public function testHomingAndJogging():Void {
    final axis = LinearAxis(23, 10, 80);
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.1, 0.4);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("jog-axis",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);

    machine.home();
    runMotion(machine, simulationHarness);
    near(robot.snapshot().positions.get(0), 0.0, "homing returns the axis to its authored home", 1e-5);

    final forward = planned(machine.jog("x", 0.02, 1.0));
    near(forward.evaluate(0.0).velocities[0], 0.0, "jog starts at rest");
    near(forward.evaluate(forward.durationSeconds()).velocities[0], 0.0, "jog ends at rest");
    for (sample in trajectoryStates(forward)) {
      check(Math.abs(sample.accelerations[0]) <= 0.4 + 1e-9,
        "jog respects its acceleration limit");
    }
    near(forward.evaluate(forward.durationSeconds()).positions[0],
      0.02, "jog plans the requested logical displacement");
    runMotion(machine, simulationHarness);
    near(robot.snapshot().positions.get(0), 0.02, "positive jog reaches its target", 1e-5);

    machine.jog("x", -0.01, 0.5);
    runMotion(machine, simulationHarness);
    near(robot.snapshot().positions.get(0), 0.015, "negative jog follows the same logical axis API", 1e-5);

    final jogging = machine.axis("x");
    if (jogging == null) throw "compiled axis has no logical x mapping";
    final clamped = planned(machine.jog("x", jogging.maxVelocity, 2.0));
    near(clamped.evaluate(clamped.durationSeconds()).positions[0],
      0.08,
      "jog clamps its endpoint to the authored upper limit");
    runMotion(machine, simulationHarness);
    near(robot.snapshot().positions.get(0), 0.08, "clamped jog stops at the axis limit", 1e-5);
    final jogAxis = jogging;
    throws(() -> machine.jog("x", jogAxis.maxVelocity * 1.001, 1.0),
      "jog rejects a velocity above the axis rate limit");
    throws(() -> machine.jog("x", 0.0, 1.0), "jog rejects a zero velocity");
    simulationHarness.dispose();
  }

  public function testCompiledXYZGantryRunsThroughSimulation():Void {
    final assembly = materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(80, 60, 40));
    final blueprint = MachineKitRobotCompiler.compileGantry(assembly, 0.1, 0.4);
    check(blueprint.model.joints.length == blueprint.model.couplings.length + 3
      && blueprint.model.actuators.length == 4,
      "physical gantry retains XYZ, four motor shafts and its passive idlers");
    for (i in 0...3) {
      final joint = blueprint.model.joints[i];
      check(joint.id == ["x", "y", "z"][i], "physical gantry uses stable XYZ leader IDs");
      check(joint.type == materia.robot.model.JointType.Prismatic, "XYZ leaders are prismatic");
      final limits = blueprint.model.coupledLimits(joint.id);
      near(blueprint.axes[i].maxVelocity,
        Math.min(0.1, limits.requireVelocity()),
        "logical job ceiling respects the physical drive");
    }
    final gantry = RobotKinematics.compile(blueprint.model);
    final flange = [for (frame in blueprint.model.frames) if (frame.flangeIncludePath != null) frame][0];
    final carriage = gantry.bodyIndex(flange.link.id);
    final gantrySnapshot = KinematicSnapshot.of(KinematicState(gantry));
    final tip = gantrySnapshot.framePose(gantry.frameIndex(flange.id));
    near(tip.x, assembly.flangeZero.x * 0.001, "physical flange zero X");
    near(tip.y, assembly.flangeZero.y * 0.001, "physical flange zero Y");
    near(tip.z, assembly.flangeZero.z * 0.001, "physical flange zero Z");
    check(gantry.dofCount() == 3, "four driven shafts retain three independent coordinates");
    final flatJacobian = gantrySnapshot.bodyJacobian(carriage);
    for (axis in 0...3) {
      final column = gantry.dofIndex(["x", "y", "z"][axis]);
      for (row in 0...6) {
        near(flatJacobian[row * gantry.dofCount() + column],
          if (row == axis)(if (axis == 2) -1.0 else 1.0) else 0.0,
          "physical gantry moves X/Y horizontally and Z downward");
      }
    }

    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("xyz-gantry",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    check(machine.axis("x") != null && machine.axis("y") != null && machine.axis("z") != null,
      "XYZ gantry exposes all logical axes");

    homeGantryFixture(blueprint, runtime, simulationHarness, robot, machine);
    final home = robot.snapshot();
    final homePositions = home.positions.toArray();
    for (axisBlueprint in blueprint.axes) {
      final axis = machine.axis(axisBlueprint.id);
      if (axis == null) throw 'XYZ gantry has no logical axis "${axisBlueprint.id}"';
      near(axis.logicalPosition(home.setpointPositions.toArray()),
        axisBlueprint.homePosition,
        'XYZ gantry holds ${axisBlueprint.id} at its authored reference');
      final load = materia.robot.model.DriveLoads.basicForAxis(blueprint.model, axisBlueprint.jointIds[0]);
      if (load == null || !(load.stepResolution() > 0)) throw "Gantry home fixture needs a modelled stepper resolution";
      final halfStep = 0.5 * load.stepResolution() / Math.abs(axis.jointScale(0));
      near(axis.logicalPosition(homePositions),
        axisBlueprint.homePosition,
        'XYZ gantry home counter is within its nearest emitted step on ${axisBlueprint.id}',
        halfStep + 64 * 2.220446049250313e-16);
    }
    throws(() -> machine.moveAxes([AxisTarget("x", 0.081)]), "XYZ gantry rejects an out-of-range axis target");

    machine.moveAxes([AxisTarget("x", 0.02), AxisTarget("y", 0.01), AxisTarget("z", 0.015)],
      MotionOptions(0.08, 0.4));
    runMotion(machine, simulationHarness);
    final firstMove = robot.snapshot();
    near(firstMove.positions.get(0), 0.02, "XYZ gantry reaches X axis target", 1e-5);
    near(firstMove.positions.get(1), 0.01, "XYZ gantry reaches Y axis target", 1e-5);
    near(firstMove.positions.get(2), 0.015, "XYZ gantry reaches Z axis target", 1e-5);

    final linear = planned(machine.moveLinear(Pose.xyz(0.03, 0.02, 0.025), Feed.mmPerSecond(50)));
    final midpoint = linear.evaluate(linear.durationSeconds() * 0.5);
    // moveLinear begins at the measured counter, which need not equal the last ideal target.
    final xAlpha = (midpoint.positions[0] - firstMove.positions.get(0)) / (0.03 - firstMove.positions.get(0));
    final yAlpha = (midpoint.positions[1] - firstMove.positions.get(1)) / (0.02 - firstMove.positions.get(1));
    final zAlpha = (midpoint.positions[2] - firstMove.positions.get(2)) / (0.025 - firstMove.positions.get(2));
    near(xAlpha, yAlpha, "Cartesian move preserves the X/Y line", 1e-5);
    near(xAlpha, zAlpha, "Cartesian move preserves the X/Z line", 1e-5);
    runMotion(machine, simulationHarness);
    final linearMove = robot.snapshot();
    near(linearMove.positions.get(0), 0.03, "Cartesian move reaches X target", 1e-5);
    near(linearMove.positions.get(1), 0.02, "Cartesian move reaches Y target", 1e-5);
    near(linearMove.positions.get(2), 0.025, "Cartesian move reaches Z target", 1e-5);

    final cornerPath = GeometricPath.lines([
      PathPoint(linearMove.positions.get(0), linearMove.positions.get(1), linearMove.positions.get(2)),
      PathPoint(0.04, 0.02, 0.025),
      PathPoint(0.04, 0.03, 0.025)
    ]);
    final cornerMove = machine.movePath(cornerPath, PathPlanningOptions.exactStopMode(), MotionOptions(0.05, 0.2));
    check(cornerMove.segments().length > 1, "MotionSystem exposes buffered line-path planning");
    final axisSolver = AxisKinematics(blueprint);
    final ids = [for (joint in blueprint.model.joints) joint.id];
    final scales = [for (_ in ids) 0.0];
    for (axis in blueprint.axes) {
      for (slot in 0...axis.jointIds.length) {
        scales[ids.indexOf(axis.jointIds[slot])] =
          Math.abs(axis.jointScales[slot]);
      }
    }
    final velocity = [for (joint in blueprint.model.joints) joint.limits.requireVelocity()];
    final acceleration = [for (joint in blueprint.model.joints) joint.limits.requireAcceleration()];
    final jerk = [for (scale in scales) 10.0 * scale];
    final limits = ValidationLimits(ids.length,
      Int64.ofInt(blueprint.runtime.revision),
      Int64.ofInt(blueprint.runtime.calibrationRevision));
    for (joint in 0...ids.length) {
      final bound = blueprint.model.joints[joint].limits;
      limits.position(joint, bound.lower, bound.upper);
      limits.velocity(joint, velocity[joint]);
      limits.acceleration(joint, acceleration[joint]);
      limits.jerk(joint, jerk[joint]);
    }
    final compiler = ProgramCompiler(axisSolver,
      limits,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in jerk) "ProcessTests explicit scenario jerk input"],
        startTolerances: StartTolerances([for (scale in scales) 0.02 * scale],
          [for (scale in scales) 0.02 * scale],
          [for (scale in scales) 0.02 * scale])
      },
      {
        cartesianResolution: 0.005,
        maxJointJump: 0.5,
        positionTolerance: 0.005,
        orientationTolerance: 0.02,
        perJointMaxJump: [for (scale in scales) 0.5 * scale],
        jointIds: ids,
        couplings: blueprint.model.couplings
      });
    final pose = (point:PathPoint) -> PoseWaypoint(Transform3(point.x, point.y, point.z), 0.005, 0.02);
    final programPath = PosePath("work",
      [
        PoseLine(pose(PathPoint(0.03, 0.02, 0.025)),
          pose(PathPoint(0.04, 0.02, 0.025)),
          OrientationPolicy.Fixed,
          0.1,
          0.05),
        PoseLine(pose(PathPoint(0.04, 0.02, 0.025)),
          pose(PathPoint(0.04, 0.03, 0.025)),
          OrientationPolicy.Fixed,
          0.1,
          0.05)
      ]);
    final compiled = compiler.compile(MotionProgram([MotionOp.FollowPath(programPath, "work", 0.05, [])]),
      robot.snapshot().positions.toArray(),
      Int64.ofInt(700));
    // The sharp corner is an exact stop: each side of it is its own plan.
    final programPlans = compiled.blocks[0].plans;
    check(programPlans.length == 2 && compiled.blocks[0].opIndices.join(",") == "0,0",
      "a followed path stops at its sharp corner, in two plans of one op");
    final programPlan = programPlans[programPlans.length - 1];
    final programEnd = programPlan.evaluate(programPlan.durationSeconds).positions;
    final movePathEnd = cornerMove.evaluate(cornerMove.durationSeconds()).positions;
    for (joint in 0...3) {
      near(programEnd[joint],
        movePathEnd[joint],
        'gantry ProgramCompiler matches movePath joint $joint',
        1e-5);
    }
    compiled.dispose();
    runMotion(machine, simulationHarness);
    final cornerEnd = robot.snapshot();
    near(cornerEnd.positions.get(0), 0.04, "line path reaches its X endpoint", 1e-5);
    near(cornerEnd.positions.get(1), 0.03, "line path reaches its Y endpoint", 1e-5);
    simulationHarness.dispose();
  }

  public function testMachineKitLeadScrewThroughVirtualDevice():Void {
    final screw = LeadScrewThread(MetricTrapezoidal, 10, 2, 4);
    final axis = LinearAxis(23, 10, 80, null, 30, screw);
    near(axis.nut.travelPerRevolution(), -8.0, "four-start right-hand screw moves -8 mm per positive revolution");
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.01, 0.04);
    final ratio = 2.0 * Math.PI / (axis.nut.travelPerRevolution() * MachineKitRobotCompiler.MILLIMETRES_TO_METRES);
    final options = VirtualDeviceOptions();
    // 200 full steps at 16 microsteps a turn.
    final binding = DeviceBinding.bind(blueprint.model,
      DeviceLayout([for (index in 0...blueprint.model.actuators.length) materia.robot.device.DeviceChannel(index,
      blueprint.model.actuators[index].id,
      1,
      2)]),
      options.stepTickHz);
    near(blueprint.model.couplings[0].ratio, ratio, "the physical coupling takes its ratio from the screw");
    near(binding.channels[0].ratio, ratio, "device commands normalize the shaft to its screw leader");
    check(blueprint.model.joints[binding.channels[0].jointIndex].id == blueprint.axes[0].jointIds[0],
      "the virtual channel commands the independent carriage coordinate");
    near(binding.channels[0].feedbackRatio, 1.0, "physical feedback measures the motor shaft in radians");
    check(blueprint.model.joints[binding.channels[0].feedbackJointIndex].id == blueprint.axes[0].jointIds[1],
      "the virtual channel retains the physical motor feedback joint");
    options.actuators = binding.virtualActuators();
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime, null, options);
    for (tick in 1...21) simulationHarness.step(Int64.ofInt(tick));
    final robot = SimulatedRobot("lead-screw-virtual",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    var carriage = -1;
    for (index in 0...blueprint.model.links.length) {
      if (blueprint.model.links[index].id
        == "x/carriage") {
        carriage = index;
      }
    }
    if (carriage < 0) throw "compiled axis has no physical carriage";
    final before = simulation.linkPose(0, carriage);
    machine.moveAxes([AxisTarget("x", 0.02)], MotionOptions(0.01, 0.04));
    runMotion(machine, simulationHarness);
    for (_ in 0...20) simulationHarness.step();
    final finalJoint = robot.snapshot().positions.get(0);
    check(Math.abs(finalJoint - 0.02) <= 1.0 / 400000.0 + 1e-6,
      "MachineKit lead screw follows the virtual RKD6 step position");
    final after = simulation.linkPose(0, carriage);
    check(Math.abs(after.position[2] - before.position[2] - 0.02) <= 1.0 / 400000.0 + 1e-6,
      "lead screw step position moves the SimKit carriage");
    simulationHarness.dispose();
  }

}
