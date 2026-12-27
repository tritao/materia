package tests;

import robotkit.model.Actuator;
import robotkit.model.ActuatorDrive.PneumaticDrive;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Transmission;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulationHarness;

/** The limit of a pneumatic load check, on MuJoCo, where the load can push the ram back. */
class PneumaticLoadCheckTests {
  /** Trapped finite pressure still yields to a load exceeding pressure times area. */
  public static function run():Void {
    var result = new RobotModel("load-check-overload");
    var root = result.addLink(new Link("base")), ram = result.addLink(new Link("ram"));
    ram.mass = 100;
    var joint = result.addJoint(new Joint("ram", JointType.Prismatic, root, ram));
    joint.axis = [0.0, 0.0, 1.0];
    joint.limits.lower = -0.2;
    joint.limits.upper = 0.2;
    var drive = new PneumaticDrive(0.032, 0.012, 0.4, 0.03, 600000, "air", "valve/a", "valve/b", false, 1, true);
    var actuator = new Actuator("cylinder",
      drive.extensionForce(),
      drive.ratedSpeed,
      Transmission.SimpleTransmission(joint.id, 1, 0));
    actuator.drive = drive;
    result.addActuator(actuator);
    var overload = new SimulationHarness(0.001, 1, robotkit.simulation.SimulationSpace.MUJOCO);
    defer overload.dispose();
    var runtime = overload.simulation.addRobot(RobotRuntimeCompiler.compile(result,
      new robotkit.profile.RobotProfile()));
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
