package materia.robot.testing;

import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.spatial.Vec3;

/** A six-axis arm and box hulls for collision and planning tests. */
class ArmFixture {
  /** A UR5-style arm with joints, its flange the tool frame (+Z the wire out of the torch), and its links' ids. */
  public static function arm():{arm:Manipulator, links:Array<String>} {
    final d1 = 0.089159,
      shoulderOffset = 0.13585,
      elbowOffset = -0.1197,
      a2 = 0.425,
      a3 = 0.39225,
      d4 = 0.10915,
      d5 = 0.09465,
      d6 = 0.0823;
    final model = RobotModel("planning-arm");
    final names = [
      "base_link",
      "shoulder_link",
      "upper_arm_link",
      "forearm_link",
      "wrist_1_link",
      "wrist_2_link",
      "wrist_3_link"
    ];
    final links = [for (name in names) model.addLink(Link(name))];
    final offsets = [
      Vec3(0.0, 0.0, d1),
      Vec3(0.0, shoulderOffset, 0.0),
      Vec3(0.0, elbowOffset, a2),
      Vec3(0.0, 0.0, a3),
      Vec3(0.0, d4, 0.0),
      Vec3(0.0, 0.0, d5)
    ];
    final axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]];
    for (i in 0...6) {
      final joint = model.addJoint(Joint('j$i', JointType.Revolute, links[i], links[i + 1]));
      joint.parentFramePosition = offsets[i].toArray();
      joint.axis = axes[i];
      joint.limits.lower = -2.0 * Math.PI;
      joint.limits.upper = 2.0 * Math.PI;
      joint.limits.velocity = 3.0;
    }
    final flange = model.addFrame(Frame("flange", links[6]));
    flange.position = [0.0, d6, 0.0];
    return {arm: Manipulator(model, links[0].id, flange.id), links: names};
  }

  /** The corners of an axis-aligned box, as hull vertices. */
  public static function box(x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float):Array<Float> {
    final result:Array<Float> = [];
    for (x in [x0, x1]) {
      for (y in [y0, y1]) {
        for (z in [z0, z1]) {
          result.push(x);
          result.push(y);
          result.push(z);
        }
      }
    }
    return result;
  }
}
