package tests;

import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.MotorHold;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.model.Transmission;

/** Independent second-order pole and series-compliance checks; no fitted tracking margins. */
class MotorHoldTests {
  static function close(actual:Float, expected:Float, label:String):Void {
    if (!Math.isFinite(actual)
      || Math.abs(actual - expected) > 1e-11 * Math.max(1.0, Math.abs(expected))) {
      throw '$label: $actual != $expected';
    }
  }

  public static function main():Void {
    run();
    println("MotorHold gain policy: PASS");
  }

  public static function run():Void {
    final robot = RobotModel("declared bandwidth");
    final base = robot.addLink(Link("base"));
    final load = robot.addLink(Link("load"));
    load.mass = 1.0;
    load.inertiaTensor = [0.2, 0.0, 0.0, 0.0, 0.2, 0.0, 0.0, 0.0, 0.2];
    final joint = robot.addJoint(Joint("joint", JointType.Revolute, base, load));
    joint.armature = 0.05;
    final actuator = Actuator("servo", 2.0, 200.0, SimpleTransmission("joint", -100.0, 0.0)) {
      drive = ServoDrive(1.0, 2.0, 100.0, 200.0, 5e-6, 4096.0),
      positionLoopRate = 4000.0
    };
    robot.addActuator(actuator);
    if (MotorHold.of(robot, actuator) != null) throw "A sampling rate alone cannot invent physical gains";

    actuator.servoBandwidthHz = 30.0;
    actuator.servoDampingRatio = 1.0;
    final omega = 2.0 * Math.PI * 30.0;
    final hold = MotorHold.of(robot, actuator);
    if (hold == null) throw "Declared bandwidth must produce a hold";
    // Load inertia 0.2 + rotor inertia 5e-6 * 100^2 = 0.25, in shaft coordinates.
    close(hold.inertia, 0.25, "carried inertia");
    close(hold.stiffness, 0.25 * omega * omega, "stiffness");
    close(hold.damping, 2.0 * 0.25 * omega, "critical damping");
    close(Math.sqrt(hold.stiffness / hold.inertia), omega, "natural frequency");
    close(hold.damping / (2.0 * Math.sqrt(hold.stiffness * hold.inertia)), 1.0, "pole damping ratio");
    close(hold.interval(), 0.5 / omega, "integration interval");
    close(hold.gravityCompensation, 1.0, "rigid reducer static compensation");

    final encoded = RobotModelCodec.decode(RobotModelCodec.encode(robot));
    close(encoded.actuators[0].servoBandwidthHz, 30.0, "serialized bandwidth");
    close(encoded.actuators[0].servoDampingRatio, 1.0, "serialized damping ratio");
    final roundtrip = MotorHold.of(encoded, encoded.actuators[0]);
    if (roundtrip == null) throw "Round-trip must retain the gain model";
    close(roundtrip.stiffness, hold.stiffness, "round-trip stiffness");

    actuator.transmissionStiffness = 20000.0;
    final series = MotorHold.of(robot, actuator);
    if (series == null) throw "Declared reducer must preserve the servo hold";
    final effective = 1.0 / (1.0 / hold.stiffness + 1.0 / 20000.0);
    close(series.stiffness, effective, "series stiffness");
    close(series.damping, hold.damping * Math.pow(effective / hold.stiffness, 2.0), "series damping");
    close(10.0 * (1.0 - series.gravityCompensation) / series.stiffness, 10.0 / 20000.0, "motor encoder reducer sag");
    actuator.servoEncoderPlacement = "output";
    final output = MotorHold.of(robot, actuator);
    if (output == null) throw "Output feedback must preserve the servo hold";
    close(output.gravityCompensation, 1.0, "output encoder compensation");

    for (invalid in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      actuator.servoDampingRatio = invalid;
      var rejected = false;
      try MotorHold.of(robot, actuator) catch (_:Exception) rejected = true;
      if (!rejected) throw "Invalid bandwidth gain models must fail explicitly";
    }
    actuator.servoDampingRatio = 1.0;
    actuator.servoStiffness = 1.0;
    var ambiguous = false;
    try MotorHold.of(robot, actuator) catch (_:Exception) ambiguous = true;
    if (!ambiguous) throw "Authored and derived gains must not silently override each other";
    actuator.servoStiffness = 0.0;
    actuator.drive = materia.robot.model.ActuatorDrive.StepperDrive.stepsOnly(200);
    var wrongDrive = false;
    try MotorHold.of(robot, actuator) catch (_:Exception) wrongDrive = true;
    if (!wrongDrive) throw "Explicit servo tuning on a non-servo cannot silently fall back to the generic law";
    compliantLoadTuning();
    rapidHoldProjection();
    planningStartCell();
  }

  static function planningStartCell():Void {
    final load = materia.robot.model.DriveLoads.AxisLoad("axis", true, 1.0, 0.0, false, 0.0);
    final actuator = Actuator("stepper", 1.0, 1.0, SimpleTransmission("axis", 1.0, 0.0)) {
      fullStepsPerRevolution = 200.0,
      microsteps = 16
    };
    load.motors.push(materia.robot.model.DriveLoads.MotorLoad(actuator, "axis", 2.0 * Math.PI / 0.005, 1.0, 0.0, 0.0));
    final step = 0.005 / 3200.0;
    close(load.stepResolution(), step, "five millimetre screw emitted step");
    close(load.planningStartAtStop(1.9082687162925707e-7, -0.08, 0.0), 0.0, "homed upper stop representative");
    close(load.planningStartAtStop(-0.08 - 0.25 * step, -0.08, 0.0), -0.08, "lower stop representative");
    close(load.planningStartAtStop(0.75 * step, -0.08, 0.0), 0.75 * step, "real overtravel remains visible");
    close(load.planningStartAtStop(-0.04, -0.08, 0.0), -0.04, "interior start remains measured");
    actuator.microsteps = null;
    close(load.planningStartAtStop(1e-7, -0.08, 0.0), 1e-7, "no declared resolution means no cell");
  }

  static function rapidHoldProjection():Void {
    final robot = RobotModel("rapid hold projection");
    final base = robot.addLink(Link("base"));
    final load = robot.addLink(Link("load"));
    load.mass = 1.0;
    load.inertiaTensor = [0.2, 0.0, 0.0, 0.0, 0.2, 0.0, 0.0, 0.0, 0.2];
    final joint = robot.addJoint(Joint("joint", JointType.Revolute, base, load));
    joint.armature = 0.05;
    joint.limits.velocity = 1.0;
    joint.limits.maxAcceleration = 4.0;
    final actuator = Actuator("servo", 2.0, 200.0, SimpleTransmission("joint", -100.0, 0.0));
    actuator.drive = ServoDrive(1.0, 2.0, 100.0, 200.0, 5e-6, 4096.0);
    robot.addActuator(actuator);
    // No declared gain model means no physical motor spring, including in clearance.
    close(materia.robot.model.DriveLoads.rapidDisplacement(robot, ["joint"])[0],
      0.0,
      "unmodeled servo cannot invent a clearance spring");
    // The direct axis already carries its rotor: J=0.2+0.05 and J*a=1 Nm, once.
    actuator.servoBandwidthHz = 30.0;
    actuator.servoDampingRatio = 1.0;
    final omega = 2.0 * Math.PI * 30.0;
    close(materia.robot.model.DriveLoads.rapidDisplacement(robot, ["joint"])[0],
      1.0 / (0.25 * omega * omega),
      "bandwidth-derived rapid hold stiffness");
    actuator.servoBandwidthHz = 0.0;
    actuator.servoDampingRatio = 0.0;
    actuator.servoStiffness = 2.0;
    actuator.servoDamping = 0.02;
    actuator.transmissionStiffness = 7000.0;
    close(materia.robot.model.DriveLoads.rapidDisplacement(robot, ["joint"])[0],
      1.0 / (2.0 * 100.0 * 100.0) + 1.0 / 7000.0,
      "rapid hold includes the declared reducer, without reflecting the ratio twice");
  }

  static function compliantLoadTuning():Void {
    final robot = RobotModel("compliant screw loop");
    final base = robot.addLink(Link("base"));
    final rotor = robot.addLink(Link("rotor"));
    rotor.mass = 0.0;
    rotor.inertiaTensor = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    final table = robot.addLink(Link("table"));
    table.mass = 1000.0;
    final shaft = robot.addJoint(Joint("shaft", JointType.Revolute, base, rotor));
    // Assembly import reflects the motor rotor into the shaft armature exactly once.
    shaft.armature = 0.0001;
    final axis = robot.addJoint(Joint("axis", JointType.Prismatic, base, table));
    final screw = materia.robot.model.JointCoupling("screw", "axis", "shaft", 1000.0, 0.0) {
      stiffness = 1e8,
      dampingRatio = 0.03
    };
    robot.addCoupling(screw);
    final actuator = Actuator("servo", 20.0, 200.0, SimpleTransmission("shaft", 1.0, 0.0)) {
      drive = ServoDrive(10.0, 20.0, 100.0, 200.0, 0.0001, 4096.0),
      servoBandwidthHz = 30.0,
      servoDampingRatio = 1.0
    };
    robot.addActuator(actuator);
    final hold = MotorHold.of(robot, actuator);
    if (hold == null || !hold.compliantLoad) throw "The screw load must retain its physical spring";
    final omega = 2.0 * Math.PI * 30.0;
    // Low-frequency tuning: rotor + table mass / (rad/m)^2. The fast physical
    // integration still sees only the rotor; the table has its own spring DOF.
    final reflected = 0.0001 + 1000.0 / (1000.0 * 1000.0);
    close(hold.inertia, 0.0001, "compliant shaft integration inertia");
    final tuning = hold.tuningInertia;
    if (tuning == null) throw "Bandwidth-derived holds expose their reflected tuning inertia";
    close(tuning, reflected, "reported full reflected tuning inertia");
    close(hold.stiffness, reflected * omega * omega, "compliant axis full-load gain");
    close(hold.damping, 2.0 * reflected * omega, "compliant axis full-load damping");
    close(hold.interval(), 0.5 * Math.sqrt(0.0001 / hold.stiffness), "compliant shaft integration interval");
    axis.axis = [1.0, 0.0, 0.0];
    axis.frictionLoss = 1.0;
    axis.limits.velocity = 0.1;
    axis.limits.maxAcceleration = 2.0;
    actuator.servoBandwidthHz = 0.0;
    actuator.servoDampingRatio = 0.0;
    final couplingOnly = materia.robot.model.DriveLoads.rapidDisplacement(robot, ["axis"])[0];
    actuator.servoBandwidthHz = 30.0;
    actuator.servoDampingRatio = 1.0;
    // Table 1000*2 + friction 1 + separate rotor .0001*1000^2*2 = 2201 N.
    close(materia.robot.model.DriveLoads.rapidDisplacement(robot, ["axis"])[0] - couplingOnly,
      2201.0 / (reflected * omega * omega * 1000.0 * 1000.0),
      "coupled rapid hold reflects the separate rotor and spring into axis coordinates");
  }
}
