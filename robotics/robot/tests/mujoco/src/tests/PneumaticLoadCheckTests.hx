package tests;

import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.PneumaticDrive;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;

/** The limit of a pneumatic load check, on MuJoCo, where the load can push the ram back. */
class PneumaticLoadCheckTests {
  /** Trapped finite pressure still yields to a load exceeding pressure times area. */
  public static function run():Void {
    final result = RobotModel("load-check-overload");
    final root = result.addLink(Link("base"));
    final ram = result.addLink(Link("ram"));
    ram.mass = 100;
    final joint = result.addJoint(Joint("ram", JointType.Prismatic, root, ram));
    joint.axis = [0.0, 0.0, 1.0];
    joint.limits.lower = -0.2;
    joint.limits.upper = 0.2;
    final drive = PneumaticDrive({bore: 0.032, rod: 0.012, stroke: 0.4}, 0.03, 600000, {
      supply: "air",
      channelA: "valve/a",
      channelB: "valve/b",
      normallyToA: false,
      extendSign: 1
    }, true);
    final actuator = Actuator("cylinder",
      drive.extensionForce(),
      drive.ratedSpeed,
      Transmission.SimpleTransmission(joint.id, 1, 0));
    actuator.drive = drive;
    result.addActuator(actuator);
    final overload = SimulationHarness(0.001, 1, materia.robot.simulation.SimulationSpace.MUJOCO);
    defer overload.dispose();
    final runtime = overload.simulation.addRobot(RobotRuntimeCompiler.compile(result,
      materia.robot.profile.RobotProfile()));
    runtime.writeDigitalOutput("valve/a", true);
    runtime.writeDigitalOutput("valve/b", false);
    overload.step();
    overload.simulation.setCylinderPressureRatio(0, 0, 0);
    for (_ in 0...250) overload.step();
    if (!(overload.simulation.jointSample(0, 0).get_position() < -0.001)) {
      throw "assertion failed: "
        + "Trapped finite pressure cannot hold a load exceeding pressure times area; no position lock is added";
    }
  }
}
