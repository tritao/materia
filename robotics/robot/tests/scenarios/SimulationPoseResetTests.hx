package materia.robot.scenarios;

import RobotKitRuntime;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.robot.model.CollisionShape;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.VirtualActuatorOptions;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationHarness;
import materia.robot.tool.ToolGeometry;
import materia.spatial.Vec3;
import std.Int64;

class SimulationPoseResetTests {
  public static function run(backend:Int):Void {
    final position = [1.25, -2.5, 0.75];
    final rotation = [Math.sin(0.3), 0.0, 0.0, Math.cos(0.3)];
    final simulationHarness = SimulationHarness(0.01, 1, backend);

    final simulation = simulationHarness.simulation;
    final piece:Array<Float> = [];
    for (index in 0...8) {
      piece.push((index & 1) == 0 ? -0.01 : 0.01);
      piece.push((index & 2) == 0 ? -0.01 : 0.01);
      piece.push((index & 4) == 0 ? 0.0 : 0.02);
    }
    simulation.addRobotAtPose(RobotRuntimeBlueprint(1, 0, 1),
      position,
      rotation,
      {tool: ToolGeometry.convex([piece], 0.005), toolLink: 0});
    simulationHarness.teleportRobot(0, [4.0, 5.0, 6.0]);
    simulationHarness.resetRobot(0);
    checkPose(simulation, position, rotation, 'resetRobot on backend $backend');
    simulationHarness.teleportRobot(0, [7.0, 8.0, 9.0]);
    simulationHarness.reset();
    checkPose(simulation, position, rotation, 'reset on backend $backend');
    simulationHarness.dispose();
    final boxSimulationHarness = SimulationHarness(0.01, 1, backend);

    final boxSimulation = boxSimulationHarness.simulation;
    boxSimulation.addRobotAtPose(RobotRuntimeBlueprint(2, 0, 1),
      [0, 0, 0],
      [0, 0, 0, 1],
      {tool: ToolGeometry.box(Vec3(0.01, 0.01, 0.02), Vec3(0, 0, 0.02)), toolLink: 0});
    boxSimulationHarness.step(Int64.ofInt(0));
    boxSimulationHarness.dispose();
    if (backend == 1) {
      toolProximity();
      posedToolShapes();
    }
    driveReferenceCompilation();
    downstreamInertia();
    compliantServoLoad();
    coupling(backend);
    stepperSlip(backend);
    if (backend == 1) {
      servoCoupling();
      deviceStepsOverTick();
    }
  }

  /**
   * A device emits a tick's steps over the tick, so a shaft its motor holds ends the tick where the counter does, which
   * the next snapshot reports. Were they one jump at the tick's start, the shaft would run ahead of the counter.
   */
  static function deviceStepsOverTick():Void {
    final model = RobotModel("held slide");
    final base = model.addLink(Link("base"));
    final slide = model.addLink(Link("slide"));
    slide.mass = 2.0;
    slide.inertiaTensor = [0.01, 0.0, 0.0, 0.0, 0.01, 0.0, 0.0, 0.0, 0.01];
    final axis = model.addJoint(Joint("axis", JointType.Prismatic, base, slide));
    axis.axis = [1, 0, 0];
    axis.limits = JointLimits(-2.0, 2.0, 3.0, 10.0, 10.0);
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    final options = VirtualDeviceOptions();
    options.actuators = [
      VirtualActuatorOptions("motor", 0, 1.0, 0.0, 20000.0, {
        minStepTicks: 1,
        directionSetupTicks: 0,
        skewBound: 0.0,
        feedbackJointIndex: 0,
        feedbackRatio: 1.0,
        feedbackOffset: 0.0,
        holdStiffness: 2.0e6,
        holdInertia: 2.0
      })
    ];
    final harness = SimulationHarness(0.01, 1, 1);
    final runtime = harness.simulation.addRobot(blueprint, null, options);
    for (tick in 1...21) harness.step(Int64.ofInt(tick));
    runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(7), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: [0.0],
        velocity: [0.0],
        acceleration: [0.0]
      }, [TrajectorySegment(Int64.ofInt(0), Int64.ofInt(1000000000), [[
        0.0,
        0.0,
        0.0,
        5.0,
        -7.5,
        3.0
      ]])]),
      1);
    var worst = 0.0;
    var fastest = 0.0;
    var before = 0.0;
    var shaft = 0.0;
    for (tick in 21...140) {
      harness.step(Int64.ofInt(tick));
      final counter = runtime.snapshot().q.get(0);
      worst = Math.max(worst, Math.abs(shaft - counter));
      fastest = Math.max(fastest, Math.abs(counter - before));
      before = counter;
      shaft = harness.simulation.linkPose(0, 1).position[0];
    }
    if (!(fastest > 0.005)) throw 'The device carried out its plan: $fastest m a tick';
    if (!(worst < 0.02 * fastest)) throw 'A held shaft moves with its counter: strayed $worst m at $fastest m a tick';
    harness.dispose();
  }

  /** A geared joint holds with authored gains and optional reducer compliance, without
   * reflecting its already-joint-coordinate inertia through the reduction twice.
   */
  static function driveReferenceCompilation():Void {
    final model = RobotModel("explicit servo loop");
    final base = model.addLink(Link("base"));
    final load = model.addLink(Link("load"));
    load.mass = 1.0;
    load.inertiaTensor = [0.2, 0.0, 0.0, 0.0, 0.2, 0.0, 0.0, 0.0, 0.2];
    final joint = model.addJoint(Joint("joint", JointType.Revolute, base, load));
    joint.armature = 0.05;
    final actuator = Actuator("servo", 0, 0, Transmission.SimpleTransmission(joint.id, 100, 0)) {
      drive = ServoDrive(1, 2, 100, 200, 5e-6, 4096),
      positionLoopRate = 4000
    };
    model.addActuator(actuator);
    final computed = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    if (computed.joints[0].servoStiffness != 0.0 || computed.joints[0].servoDamping != 0.0)
      throw "Servo drive defaults do not model a physical position loop";
    if (computed.fastestPositionLoopRate() != null)
      throw "An unmodeled drive must explicitly report no simulated loop rate";
    actuator.servoStiffness = 200;
    actuator.servoDamping = 1;
    final rigid = materia.robot.model.MotorHold.of(model, actuator);
    if (rigid == null || rigid.stiffness != 2e6 || rigid.damping != 1e4 || rigid.gravityCompensation != 1.0)
      throw "Authored servo gains model a hold with a rigid unspecified reducer";
    final rigidRuntime = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    if (rigidRuntime.joints[0].servoStiffness != rigid.stiffness || rigidRuntime.joints[0].servoDamping
      != rigid.damping) {
      throw "Runtime compilation retains the authored hold without reducer compliance";
    }
    actuator.transmissionStiffness = 20000;
    final physical = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    if (physical.joints[0].servoStiffness <= 0 || physical.fastestPositionLoopRate() != 4000)
      throw "Authored motor and reducer data must compile a physical hold";
    if (Math.abs(physical.joints[0].reflectedInertia - 0.25)
      > 1e-12) {
      throw "An uncoupled geared joint must not reflect its load inertia twice";
    }
    // A static torque twists the motor and reducer by the sum of their deflections.
    final hold = materia.robot.model.MotorHold.of(model, actuator);
    if (hold == null) throw "A modeled servo must have a hold";
    final torque = 10.0;
    if (Math.abs(torque / hold.stiffness - (torque / 2e6 + torque / 20000)) > 1e-15)
      throw "Motor and reducer deflections must add in series";
    final attenuation = hold.stiffness / 2e6;
    if (Math.abs(hold.damping - 1e4 * attenuation * attenuation) > 1e-12
      || Math.abs(hold.interval() - 0.5 * Math.sqrt(hold.inertia / hold.stiffness)) > 1e-15) {
      throw "Authored damping and integration interval must follow the equivalent spring";
    }
    final expectedSag = torque / 20000;
    if (Math.abs(torque * (1.0 - hold.gravityCompensation) / hold.stiffness - expectedSag) > 1e-15)
      throw "Motor-side feedback removes motor lag while preserving reducer deflection";
    actuator.servoEncoderPlacement = "output";
    final outputHold = materia.robot.model.MotorHold.of(model, actuator);
    if (outputHold == null || outputHold.gravityCompensation != 1.0)
      throw "Output-side feedback compensates static reducer deflection";
    actuator.servoEncoderPlacement = "motor";
    actuator.servoDamping = 0;
    if (materia.robot.model.MotorHold.of(model, actuator) != null)
      throw "Missing authored damping does not silently select default physical gains";
    actuator.servoDamping = 1;
    actuator.transmission = Transmission.SimpleTransmission(joint.id, 1, 0);
    actuator.transmissionStiffness = 0;
    final direct = materia.robot.model.MotorHold.of(model, actuator);
    if (direct == null || direct.stiffness != 200 || direct.damping != 1)
      throw "A direct-drive servo needs no nonexistent reducer spring";

    model.actuators.truncate(0);
    final stepper = Actuator("stepper", 0.5, 100, Transmission.SimpleTransmission(joint.id, -2, 0.25)) {
      drive = materia.robot.model.ActuatorDrive.StepperDrive(200,
        1e-5,
        0.6,
        materia.robot.model.TorqueSpeedCurve.flat(0.5, 100)),
      microsteps = 16,
      maxStepRate = 200000
    };
    model.addActuator(stepper);
    final counted = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    final steps = 3200.0 / (2.0 * Math.PI);
    if (counted.joints[0].servoStiffness != 120.0 || counted.joints[0].servoDamping <= 0.0
      || Math.abs(counted.joints[0].stepperStepsPerUnit + 2.0 * steps) > 1e-12
      || Math.abs(counted.joints[0].stepperOffset - 0.25 * steps) > 1e-12) {
      throw "A stepper needs its motor hold and its signed rotor counter mapping through the transmission";
    }
    final motorLoad = materia.robot.model.DriveLoads.basicForAxis(model, joint.id);
    if (motorLoad == null || Math.abs(motorLoad.stepResolution() - 1.0 / (2.0 * steps)) > 1e-12)
      throw "Completion and homing resolution must reflect a signed motor step into axis units";
    stepper.encoder = "shaft-encoder";
    final encoded = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    if (encoded.joints[0].stepperStepsPerUnit != 0.0) throw "An explicitly encoded stepper keeps physical feedback";
  }

  /**
   * A servo that turns a belt's pulley: with the belt a spring (any stiffness; only zero is rigid) the pulley turns
   * without the carriage, so the servo's spring is integrated against the pulley and its rotor alone, a much shorter
   * stability interval than against the carriage it would carry through a rigid belt.
   */
  static function compliantServoLoad():Void {
    function build(stiffness:Float):RobotRuntimeBlueprint {
      final model = RobotModel("servo belt");
      final base = model.addLink(Link("base"));
      final carriage = model.addLink(Link("carriage"));
      carriage.mass = 1.0;
      carriage.inertiaTensor = [0.001, 0.0, 0.0, 0.0, 0.001, 0.0, 0.0, 0.0, 0.001];
      final wheel = model.addLink(Link("pulley"));
      wheel.mass = 0.02;
      wheel.inertiaTensor = [2e-5, 0.0, 0.0, 0.0, 2e-5, 0.0, 0.0, 0.0, 2e-5];
      final x = model.addJoint(Joint("x", JointType.Prismatic, base, carriage));
      x.axis = [1, 0, 0];
      x.limits = JointLimits(-0.2, 0.2);
      final pulley = model.addJoint(Joint("pulley", JointType.Revolute, base, wheel));
      pulley.axis = [0, 0, 1];
      // A 10 mm pulley: 100 rad a metre of belt.
      final belt = JointCoupling("belt", x.id, pulley.id, 100.0, 0.0) {stiffness, dampingRatio = 0.1};
      model.addCoupling(belt);
      final actuator = Actuator("servo", 0, 0, Transmission.SimpleTransmission(pulley.id, 1, 0)) {
        drive = ServoDrive(1, 2, 100, 200, 5e-6, 4096),
        positionLoopRate = 4000,
        servoStiffness = 20,
        servoDamping = 0.01
      };
      model.addActuator(actuator);
      return RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    }
    final spring = build(80000.0);
    final rigid = build(0.0);
    final springPulley = spring.joints[1];
    final rigidPulley = rigid.joints[1];
    if (!springPulley.compliantLoad
      || rigidPulley.compliantLoad) {
      throw "Only a pulley a spring belt stretches from is a compliant load";
    }
    // The pulley's own 2e-5 kg m^2 outweighs the rotor's 5e-6.
    if (Math.abs(springPulley.reflectedInertia - 2e-5)
      > 1e-12) {
      throw 'A compliant load reflects the pulley and its rotor only: ${springPulley.reflectedInertia}';
    }
    // Through a rigid belt the carriage turns with the pulley: 1 kg at 10 mm is 1e-4 kg m^2 more.
    if (!(rigidPulley.reflectedInertia
      >= 1e-4)) {
      throw 'A rigid load reflects the carriage it carries: ${rigidPulley.reflectedInertia}';
    }
    final compliant = spring.servoStabilityInterval(true);
    if (!(Math.isFinite(compliant) && Math.abs(compliant - 0.5 * Math.sqrt(2e-5 / 20.0)) < 1e-12
      && compliant < rigid.servoStabilityInterval(false))) {
      throw 'A servo on a spring belt needs the pulley\'s interval: $compliant against ${rigid.servoStabilityInterval(false)}';
    }
    if (rigid.servoStabilityInterval(true)
      != Math.POSITIVE_INFINITY) {
      throw "A rigid machine has no compliant servo load";
    }
  }

  /** The drive stability estimate includes masses beyond the immediate child. */
  static function downstreamInertia():Void {
    final model = RobotModel("carried inertia");
    final base = model.addLink(Link("base"));
    final first = model.addLink(Link("first"));
    first.mass = 2;
    first.centerOfMass = [0.5, 0, 0];
    first.inertiaTensor = [0.1, 0, 0, 0, 0.2, 0, 0, 0, 0.3];
    final second = model.addLink(Link("second"));
    second.mass = 3;
    second.centerOfMass = [0.5, 0, 0];
    second.inertiaTensor = [0.4, 0, 0, 0, 0.5, 0, 0, 0, 0.6];
    final shoulder = model.addJoint(Joint("shoulder", JointType.Revolute, base, first));
    shoulder.axis = [0, 0, 1];
    final elbow = model.addJoint(Joint("elbow", JointType.Revolute, first, second));
    elbow.axis = [0, 0, 1];
    elbow.parentFramePosition = [1, 0, 0];
    for (joint in [shoulder, elbow]) {
      final actuator = Actuator(joint.name, 0, 0, Transmission.SimpleTransmission(joint.id, 1, 0)) {
        drive = ServoDrive(1, 2, 100, 200, 5e-6, 4096),
        positionLoopRate = 4000,
        servoStiffness = 200,
        servoDamping = 1
      };
      model.addActuator(actuator);
    }
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    if (Math.abs(blueprint.joints[0].reflectedInertia - 8.15) > 1e-10 || Math.abs(blueprint.joints[1].reflectedInertia
      - 1.35) > 1e-10) {
      throw "Drive inertia must include downstream tensors and parallel-axis offsets";
    }
  }

  /** A joint a stepper lost steps on sits its slip behind the command, and what it turns with goes along. */
  static function stepperSlip(backend:Int):Void {
    final model = RobotModel("slipping pair");
    final base = model.addLink(Link("base"));
    final first = model.addLink(Link("first"));
    final second = model.addLink(Link("second"));
    final source = model.addJoint(Joint("source", JointType.Revolute, base, first));
    final follower = model.addJoint(Joint("follower", JointType.Revolute, base, second));
    source.limits = JointLimits(-2, 2);
    follower.limits = JointLimits(-2, 2);
    model.addCoupling(JointCoupling("gears", source.id, follower.id, -2.0, 0.0));
    final harness = SimulationHarness(0.01, 1, backend);
    final runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(model,
      materia.robot.profile.RobotProfile()));
    runtime.submitPosition(0, 0.3, 1);
    for (index in 0...100) harness.step(Int64.ofInt(index));
    final tolerance = backend == 0 ? 1e-9 : 0.02;
    var q = runtime.snapshot().q;
    if (Math.abs(q.get(0) - 0.3) > tolerance) throw 'pair did not reach its command on backend $backend: ${q.get(0)}';
    harness.simulation.setJointSlip(0, 0, -0.05);
    for (index in 100...300) harness.step(Int64.ofInt(index));
    q = runtime.snapshot().q;
    if (Math.abs(q.get(0) - 0.25) > tolerance || Math.abs(q.get(1) + 2.0 * q.get(0))
      > tolerance) {
      throw 'slip did not hold the joint behind its command on backend $backend: ${q.get(0)}, ${q.get(1)}';
    }
    harness.simulation.setJointSlip(0, 0, 0.0);
    for (index in 300...500) harness.step(Int64.ofInt(index));
    if (Math.abs(runtime.snapshot().q.get(0) - 0.3)
      > tolerance) {
      throw 'clearing the slip did not put the joint back on its command on backend $backend';
    }
    harness.dispose();
  }

  /** A servo on a motor joint carries the joint coupled to it, which takes no commands of its own. */
  static function servoCoupling():Void {
    final build = (peak:Float) -> {
      final model = RobotModel("servo pair");
      final base = model.addLink(Link("base"));
      final load = model.addLink(Link("load"));
      final rotor = model.addLink(Link("rotor"));
      load.mass = 1.0;
      load.inertiaTensor = [0.01, 0.0, 0.0, 0.0, 0.01, 0.0, 0.0, 0.0, 0.01];
      rotor.mass = 0.1;
      rotor.inertiaTensor = [1e-4, 0.0, 0.0, 0.0, 1e-4, 0.0, 0.0, 0.0, 1e-4];
      final arm = model.addJoint(Joint("arm", JointType.Revolute, base, load));
      final motor = model.addJoint(Joint("motor", JointType.Continuous, base, rotor));
      arm.limits = JointLimits(-2, 2);
      motor.limits = JointLimits(-100, 100);
      // The arm turns once for five turns of the motor.
      model.addCoupling(JointCoupling("gearbox", "arm", "motor", 5.0, 0.0));
      final actuator = Actuator("servo", null, null, Transmission.SimpleTransmission("motor", 1.0, 0.0));
      actuator.drive = ServoDrive(peak / 2.0, peak, 100.0, 200.0, 1e-4, 4096.0);
      // Synthetic bench controller: preserve the gains previously obtained implicitly from drive defaults.
      // The reduction is the explicit rigid coupling above, not an unidentified collapsed reducer.
      actuator.servoStiffness = 100.0 * peak;
      actuator.servoDamping = peak;
      model.addActuator(actuator);
      model.materializeLimits();
      return model;
    };
    final compiled = RobotRuntimeCompiler.compile(build(1.2), materia.robot.profile.RobotProfile());
    if (!(compiled.joints[1].servoStiffness > 0.0) || compiled.joints[0].servoStiffness
      != 0.0) {
      throw 'only the motor joint is a servo: ${compiled.joints[0].servoStiffness}, ${compiled.joints[1].servoStiffness}';
    }
    if (compiled.joints[1].maxEffort
      != 1.2) {
      throw 'the servo limits its joint to its peak torque: ${compiled.joints[1].maxEffort}';
    }
    final harness = SimulationHarness(0.001, 1, 1);
    final runtime = harness.simulation.addRobot(compiled);
    // The plan commands the whole chain, as a trajectory does: the arm to 0.3, its motor to 1.5.
    runtime.submitPositions([0.3, 1.5], 1);
    for (index in 0...1500) harness.step(Int64.ofInt(index));
    final q = runtime.snapshot().q;
    if (Math.abs(q.get(0) - 0.3) > 0.02 || Math.abs(q.get(1) - 1.5)
      > 0.1) {
      throw 'the servo did not carry its coupled joint to the command: ${q.get(0)}, ${q.get(1)}';
    }
    harness.dispose();
    // The arm alone is not commanded: with no target for the motor it stays put.
    final idle = SimulationHarness(0.001, 1, 1);
    final held = idle.simulation.addRobot(RobotRuntimeCompiler.compile(build(1.2),
      materia.robot.profile.RobotProfile()));
    held.submitPosition(0, 0.3, 1);
    for (index in 0...500) idle.step(Int64.ofInt(index));
    if (Math.abs(held.snapshot().q.get(0))
      > 0.02) {
      throw 'a joint moved only through its coupling must not be commanded: ${held.snapshot().q.get(0)}';
    }
    idle.dispose();
  }

  static function toolProximity():Void {
    final simulationHarness = SimulationHarness(0.01, 2, 1);
    defer simulationHarness.dispose();

    final simulation = simulationHarness.simulation;
    final cup:Array<Float> = [];
    for (index in 0...8) {
      cup.push((index & 1) == 0 ? -0.01 : 0.01);
      cup.push((index & 2) == 0 ? -0.01 : 0.01);
      cup.push((index & 4) == 0 ? 0.0 : 0.02);
    }
    final runtime = simulation.addRobotAtPose(RobotRuntimeBlueprint(1, 0, 1),
      [0, 0, 0],
      [0, 0, 0, 1],
      {tool: ToolGeometry.convex([cup], 0.03), toolLink: 0});
    final obstacle = simulationHarness.spawnBox([0, 0, 0.05], [0.01, 0.01, 0.01]);
    defer simulationHarness.removeObject(obstacle);
    simulationHarness.step(Int64.ofInt(0));
    final contacts = runtime.toolProximity();
    if (contacts.length == 0 || contacts[0].toolPieceIndex != 0 || contacts[0].active
      || contacts[0].otherObject != obstacle.handle.rawValue) {
      throw "Tool cup proximity was not reported";
    }
  }

  static function posedToolShapes():Void {
    final harness = SimulationHarness(0.01, 2, 1);
    defer harness.dispose();
    final blueprint = RobotRuntimeBlueprint(1, 0, 1);
    blueprint.linkCollisionShapes.push(materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape(0,
      CollisionShape(materia.collision.CollisionGeometry.Box(0.01, 0.01, 0.01))));
    final points:Array<Float> =
      [for (i in 0...8) for (a in 0...3)((i & (1 << a)) == 0 ? -1 : 1) * (a == 0 ? 0.1 : 0.01)];
    final q = Math.sqrt(0.5);
    final rotated = CollisionShape(materia.collision.CollisionGeometry.Convex(points), [1, 0, 0], [0, 0, q, q]);
    final sphere = CollisionShape(materia.collision.CollisionGeometry.Sphere(0.02), [-1, 0, 0]);
    final runtime = harness.simulation.addRobotAtPose(blueprint,
      [0, 0, 0],
      [0, 0, 0, 1],
      {tool: [sphere, rotated], toolLink: 0});
    // Physical contacts need a dynamic participant. Static/kinematic pairs
    // without an explicit proximity shell are excluded by MuJoCo's contract.
    final atTool = harness.spawnBox([1, 0.06, 0], [0.01, 0.01, 0.01], true);
    defer harness.removeObject(atTool);
    final atLink = harness.spawnBox([0.015, 0, 0], [0.01, 0.01, 0.01], true);
    defer harness.removeObject(atLink);
    harness.step(Int64.ofInt(0));
    var toolContact = false;
    var linkContact = false;
    for (contact in runtime.contacts()) {
      if (contact.otherObject == atTool.handle.rawValue && contact.toolPieceIndex == 1) toolContact = true;
      if (contact.otherObject == atLink.handle.rawValue && contact.toolPieceIndex == -1) linkContact = true;
    }
    if (!toolContact
      || !linkContact) {
      throw "Posed tool shapes must preserve tool-piece identity alongside link geometry";
    }
  }

  static function coupling(backend:Int):Void {
    final model = RobotModel("coupled joints");
    final base = model.addLink(Link("base"));
    final first = model.addLink(Link("first"));
    final second = model.addLink(Link("second"));
    final source = model.addJoint(Joint("source", JointType.Revolute, base, first));
    final follower = model.addJoint(Joint("follower", JointType.Revolute, base, second));
    source.limits = JointLimits(-2, 2);
    follower.limits = JointLimits(-2, 2);
    model.addCoupling(JointCoupling("gears", source.id, follower.id, -2.0, 0.0));
    final simulationHarness = SimulationHarness(0.01, 1, backend);

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()));
    // A plan leaving the follower out turns it with its source, so the runtime names the pair.
    if (runtime.couplings.length != 1 || runtime.couplings[0].leader != 0 || runtime.couplings[0].follower != 1
      || runtime.couplings[0].ratio != -2.0) {
      throw 'runtime did not report its coupling on backend $backend';
    }
    runtime.submitPosition(0, 0.3, 1);
    for (index in 0...200) simulationHarness.step(Int64.ofInt(index));
    final q = runtime.snapshot().q;
    final tolerance = backend == 0 ? 1e-9 : 0.02;
    if (!(Math.abs(q.get(0)) > 0.1 && Math.abs(q.get(1) + 2.0 * q.get(0))
      < tolerance)) {
      throw 'coupling did not follow source on backend $backend: ${q.get(0)}, ${q.get(1)}';
    }
    simulationHarness.dispose();
  }

  /** A joint is as fast as every joint that turns with it allows: a lead screw caps its axis. */
  public static function coupledLimits():Void {
    final model = RobotModel("screw axis");
    final base = model.addLink(Link("base"));
    final carriage = model.addLink(Link("carriage"));
    final screw = model.addLink(Link("screw"));
    final pulley = model.addLink(Link("pulley"));
    final axis = model.addJoint(Joint("axis", JointType.Prismatic, base, carriage));
    final turn = model.addJoint(Joint("turn", JointType.Revolute, base, screw));
    final belt = model.addJoint(Joint("belt", JointType.Revolute, base, pulley));
    axis.limits = JointLimits(0, 0.3, 0.08, 400, 0.5);
    axis.limits.overtravel = 0.005;
    // 2 mm lead: pi * 1000 rad per metre of travel. The screw turns at most 100 rad/s.
    turn.limits = JointLimits(-1e9, 1e9, 100);
    // A belt off the screw at 1:2, limited to 150 rad/s and 2000 rad/s², with no limit of its own on speed below.
    belt.limits = JointLimits(-1e9, 1e9, 150, null, 2000);
    model.addCoupling(JointCoupling("lead", "axis", "turn", -Math.PI * 1000, 0.0));
    model.addCoupling(JointCoupling("belt", "turn", "belt", 2.0, 0.0));
    final limits = model.coupledLimits("axis");
    final screwSpeed = 100 / (Math.PI * 1000);
    final beltSpeed = 150 / (2 * Math.PI * 1000);
    if (Math.abs(limits.requireVelocity() - Math.min(screwSpeed,
      beltSpeed)) > 1e-12) {
      throw 'coupled velocity limit ${limits.requireVelocity()}';
    }
    if (Math.abs(limits.requireAcceleration() - Math.min(0.5,
      2000 / (2 * Math.PI * 1000))) > 1e-12) {
      throw 'coupled acceleration limit ${limits.requireAcceleration()}';
    }
    if (limits.lower != 0 || limits.upper != 0.3 || limits.effort != 400
      || limits.overtravel != 0.005) {
      throw "coupled limits must keep the joint's own travel, effort and overtravel";
    }
    if (axis.limits.requireVelocity() != 0.08) throw "coupled limits must not change the model";
    // A joint with no limit of its own takes its followers'.
    axis.limits.velocity = null;
    if (Math.abs(model.coupledLimits("axis").requireVelocity() - Math.min(screwSpeed,
      beltSpeed)) > 1e-12) {
      throw "an unlimited joint should take its followers' limit";
    }
    axis.limits.velocity = 0;
    if (model.coupledLimits("axis").requireVelocity() != 0) throw "a stated zero velocity must remain a stopped joint";
    axis.limits.velocity = null;
    if (model.coupledLimits("belt").requireVelocity() != 150) throw "a follower is not limited by its leader";

    // A motor on the screw: 0.63 N m up to 137 rad/s, a 3e-5 kg m² rotor, through a 40% screw.
    final motorModel = RobotModel("motor axis");
    final frame = motorModel.addLink(Link("frame"));
    final table = motorModel.addLink(Link("table"));
    final rotor = motorModel.addLink(Link("rotor"));
    table.mass = 10.0;
    rotor.mass = 0.2;
    rotor.centerOfMass = [0.0, 0.0, 0.0];
    rotor.inertiaTensor = [1e-5, 0.0, 0.0, 0.0, 1e-5, 0.0, 0.0, 0.0, 4e-6];
    final slide = motorModel.addJoint(Joint("slide", JointType.Prismatic, frame, table));
    final screwJoint = motorModel.addJoint(Joint("screw", JointType.Continuous, frame, rotor));
    slide.limits = JointLimits(0, 0.3);
    screwJoint.limits = JointLimits(-1e9, 1e9);
    screwJoint.axis = [0.0, 0.0, 1.0];
    screwJoint.armature = 3e-5;
    final screwLead = JointCoupling("lead", "slide", "screw", Math.PI * 1000, 0.0);
    screwLead.efficiency = 0.4;
    motorModel.addCoupling(screwLead);
    motorModel.addActuator(Actuator("motor",
      0.63,
      137.0,
      materia.robot.model.Transmission.SimpleTransmission("screw", 1.0, 0.0)));
    final driven = motorModel.coupledLimits("slide");
    final scale = Math.PI * 1000;
    if (Math.abs(driven.requireVelocity() - 137.0 / scale)
      > 1e-12) {
      throw 'a motor caps its axis at its rate through the screw: ${driven.requireVelocity()}';
    }
    // a = eta s T / (m + eta (J_screw + J_rotor) s²), with the screw's own 4e-6 about its axis.
    final expected = 0.4 * scale * 0.63 / (10.0 + 0.4 * (4e-6 + 3e-5) * scale * scale);
    if (Math.abs(driven.requireAcceleration() - expected) > expected
      * 1e-12) {
      throw 'a motor accelerates its axis by its force over mass and turning inertia: ${driven.requireAcceleration()}, expected $expected';
    }
    // Two motors, one per screw, as on a gantry's two sides: twice the force and twice the turning inertia.
    final second = motorModel.addLink(Link("rotor2"));
    second.mass = 0.2;
    second.inertiaTensor = rotor.inertiaTensor.copy();
    final other = motorModel.addJoint(Joint("screw2", JointType.Continuous, frame, second));
    other.limits = JointLimits(-1e9, 1e9);
    other.armature = 3e-5;
    final otherLead = JointCoupling("lead2", "slide", "screw2", -Math.PI * 1000, 0.0);
    otherLead.efficiency = 0.4;
    motorModel.addCoupling(otherLead);
    motorModel.addActuator(Actuator("motor2",
      0.63,
      137.0,
      materia.robot.model.Transmission.SimpleTransmission("screw2", 1.0, 0.0)));
    final pair = 2 * 0.4 * scale * 0.63 / (10.0 + 2 * 0.4 * (4e-6 + 3e-5) * scale * scale);
    if (Math.abs(motorModel.coupledLimits("slide").requireAcceleration() - pair)
      > pair * 1e-12) {
      throw "two motors add their force and their screws' turning inertia";
    }
    // A servo with no explicit limits is held to its peak torque and maximum speed: 1.5 N m, 200 rad/s.
    motorModel.actuators.splice(0, motorModel.actuators.length);
    final servo = Actuator("servo",
      null,
      null,
      materia.robot.model.Transmission.SimpleTransmission("screw", 1.0, 0.0));
    servo.drive = ServoDrive(0.5, 1.5, 100.0, 200.0, 3e-5, 4096.0);
    motorModel.addActuator(servo);
    // Only the first screw is driven now; the second joins the axis as turning inertia all the same.
    final servoLimits = motorModel.coupledLimits("slide");
    final servoExpected = 0.4 * scale * 1.5 / (10.0 + 2 * 0.4 * (4e-6 + 3e-5) * scale * scale);
    if (Math.abs(servoLimits.requireVelocity() - 200.0 / scale)
      > 1e-12) {
      throw 'a servo caps its axis at its maximum speed: ${servoLimits.requireVelocity()}';
    }
    if (Math.abs(servoLimits.requireAcceleration() - servoExpected) > servoExpected
      * 1e-12) {
      throw 'a servo accelerates its axis at its peak torque: ${servoLimits.requireAcceleration()}, expected $servoExpected';
    }
  }

  static function checkPose(simulation:Simulation,
      position:Array<Float>, rotation:Array<Float>, operation:String):Void {
    final actual = simulation.robotPose(0);
    for (axis in 0...3) {
      if (!(Math.abs(actual.position[axis] - position[axis])
        < 1e-6)) {
        throw '$operation did not restore position axis $axis';
      }
    }
    for (axis in 0...4) {
      if (!(Math.abs(actual.rotation[axis] - rotation[axis])
        < 1e-6)) {
        throw '$operation did not restore rotation axis $axis';
      }
    }
  }
}
