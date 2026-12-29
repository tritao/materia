package app;

import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import materia.robot.model.TorqueSpeedCurve;
import materia.robot.model.Transmission;

/** Independent force/inertia budgets, rather than a machine-specific tracking adjustment. */
class RapidDriveLimitTests {
  public static function run():Void {
    final model = RobotModel("vertical screw torque envelope");
    final base = model.addLink(Link("base"));
    final head = model.addLink(Link("head"));
    head.mass = 10;
    final rotor = model.addLink(Link("rotor"));
    rotor.mass = 0;
    rotor.inertiaTensor = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    final axis = model.addJoint(Joint("z", Prismatic, base, head));
    axis.axis = [0.0, 0.0, 1.0];
    axis.limits = JointLimits(0, 1, 0.15);
    final screw = model.addJoint(Joint("screw", Continuous, base, rotor));
    screw.armature = 0.0001;
    model.addCoupling(JointCoupling("lead", "z", "screw", 1000, 0));
    final motor = Actuator("servo", 3, 200, SimpleTransmission("screw", 1, 0));
    motor.drive = ServoDrive(1, 3, 100, 200, 0.0001, 4096);
    model.addActuator(motor);
    final steady = SteadyLoads(5, 9.80665);
    final limits = model.coupledLimits("z", steady, false, 0.15);
    // At 150 rad/s the motor gives 2 N m; reflected inertia is 100 kg,
    // head mass 10 kg, weight 98.0665 N, and rail drag 5 N.
    final expected = (2000 - 98.0665 - 5) / 110;
    near(limits.requireAcceleration(), expected);
    if (!(limits.requireAcceleration() < model.coupledLimits("z", steady).requireAcceleration()))
      throw "Rapid acceleration must account for torque falling with speed";
    near(limits.requireVelocity(), 0.15);
    near(model.coupledLimits("z", SteadyLoads(0, 0), false, 0.1).requireAcceleration(), 3000 / 110);
    final dipped = TorqueSpeedCurve([0.0, 100.0, 150.0, 200.0], [3.0, 0.5, 2.0, 1.0]);
    near(dipped.minimumTorque(150), 0.5);
    near(dipped.minimumTorque(50), 1.75);
    near(dipped.minimumTorque(201), 0);
    motor.drive = ServoDrive(1, 3, 100, 200, 0.0001, 4096, dipped);
    near(model.coupledLimits("z", SteadyLoads(0, 0), false, 0.15).requireAcceleration(), 500 / 110);
    println("rapid drive envelope: speed-dependent torque, gravity, lead, reflected inertia and interior torque dip pass");
  }

  static function near(actual:Float, expected:Float):Void {
    if (Math.abs(actual - expected) > 1e-10 * Math.max(1, Math.abs(expected)))
      throw 'Drive budget $actual differs from independent result $expected';
  }
}
