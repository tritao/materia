package app.examples;

import app.project.ScriptedSetup;
import app.project.SetupScript;
import app.simulation.ApplicationSimulation;
import app.simulation.SensorConfiguration;
import projectkit.scene.SceneObjectData;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;

/** Example used by Materia and the headless scripted-setup runner. */
class TwoRobotSetupScript implements SetupScript {
  public static inline final REFERENCE = "materia.examples.two-robot";
  public function new() {}
  public function reference():String return REFERENCE;
  public function version():Int return 1;
  public function evaluate(output:ScriptedSetup):Void {
    final configuration = SensorConfiguration();
    configureRobot(configuration, 0.25);
    configuration.setRobotPose("materia/robot", [-1.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0]);
    configuration.selectRobot("materia/robot-b");
    configureRobot(configuration, 0.4);
    configuration.setRobotPose("materia/robot-b", [1.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0]);
    configuration.selectRobot("materia/robot");
    configuration.document.markSaved();
    output.define(reference(),
      version(),
      configuration,
      [SceneObjectData {
        id = "moving-obstacle",
        label = "Moving obstacle",
        type = "rectangle",
        x = 0.0,
        y = 1.5,
        z = 1.0,
        width = 0.8,
        height = 0.8,
        depth = 0.8,
        collisionEnabled = true,
        dynamicBody = true,
        mass = 2.0,
        red = 0.9,
        green = 0.35,
        blue = 0.2,
        visible = true
      }],
      ApplicationSimulation.MUJOCO,
      0.01);
  }
  static function configureRobot(configuration:SensorConfiguration, mountX:Float):Void {
    final model = configuration.model;
    final base = model.links[0];
    final arm = model.addLink(Link("Arm", "arm"));
    final joint = Joint("Arm joint", JointType.Revolute, base, arm, "joint/arm");
    joint.limits.lower = -1.2;
    joint.limits.upper = 1.2;
    joint.limits.velocity = 2.0;
    joint.limits.effort = 5.0;
    model.addJoint(joint);
    final mount = model.addFrame(Frame("Arm sensors", arm, "arm/sensors"));
    mount.position = [mountX, 0.0, 0.0];
    final lidar = model.sensors[0];
    lidar.frame = mount;
    lidar.updateRate = 20.0;
    lidar.rayCount = 32;
    lidar.maxRange = 12.0;
    final imu = configuration.add("imu");
    imu.frame = mount;
    imu.updateRate = 100.0;
    imu.noiseStddev = 0.002;
    final encoder = configuration.add("joint_encoder");
    encoder.frame = mount;
    encoder.updateRate = 100.0;
  }
}
