package materia.robot.kinematics;

import materia.kinematics.JointKind;
import materia.kinematics.KinematicModel;
import materia.kinematics.KinematicModelBuilder;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.RobotModel;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/**
 * Compiles a `RobotModel` into a `materia.kinematics.KinematicModel`. Compiled
 * IDs are the robot's own: body IDs are `LinkId`s, joint and DOF IDs are
 * `JointId`s, frame IDs are `FrameId`s. Joints follow ARCHITECTURE.md's
 * joint-frame convention: `child = parent · parentFrame · motion · childFrame⁻¹`.
 */
class RobotKinematics {
  /** The whole model: every link, joint, joint coupling and frame. */
  public static function compile(robot:RobotModel):KinematicModel {
    if (robot == null) throw "Robot kinematics requires a robot model";
    final builder = KinematicModelBuilder();
    final bodies = Map<String, Int>();
    for (link in robot.links) {
      if (link != null) bodies.set(link.id, builder.addBody(link.id));
    }
    for (joint in robot.joints) {
      if (joint != null) addJoint(builder, joint, bodies);
    }
    for (coupling in robot.couplings) {
      builder.couple(coupling.follower,
        coupling.leader,
        coupling.ratio,
        coupling.offset);
    }
    addFrames(builder, robot, bodies);
    return builder.build();
  }

  /** Sensor positions at the scalar RobotModel boundary, converted once into full DOF state. */
  public static function observedState(robot:RobotModel, positions:Array<Float>):materia.kinematics.KinematicState {
    if (positions == null
      || positions.length != robot.joints.length) {
      throw "Robot observations need one scalar position per model joint";
    }
    for (position in positions) {
      if (!Math.isFinite(position)) throw "Robot joint observations must be finite";
    }
    final model = compile(robot);
    return materia.kinematics.KinematicState(model, [for (dof in 0...model.dofCount()) positions[model.dofJoint[dof]]]);
  }

  static function addJoint(builder:KinematicModelBuilder, joint:Joint, bodies:Map<String, Int>):Void {
    final parent = joint.parent == null ? null : bodies.get(joint.parent.id);
    final child = joint.child == null ? null : bodies.get(joint.child.id);
    if (parent == null || child == null) throw 'Joint "${joint.id}" connects links that are not part of the model';
    final parentTJoint = transform(joint.parentFramePosition, joint.parentFrameRotation);
    final jointTChild = transform(joint.childFramePosition, joint.childFrameRotation).inverse();
    switch joint.type {
      case JointType.Fixed:
        builder.addJoint(joint.id, JointKind.Fixed, parent, child, parentTJoint, jointTChild);
      case JointType.Revolute, JointType.Continuous, JointType.Prismatic:
        final axis = unitAxis(joint);
        final kind = joint.type == JointType.Prismatic ? JointKind.Prismatic : JointKind.Revolute;
        final continuous = joint.type == JointType.Continuous;
        // `lower >= upper` is the model's convention for an unbounded joint (see JointGroup).
        final limited = !continuous && joint.limits != null && joint.limits.lower < joint.limits.upper;
        builder.addJoint(joint.id,
          kind,
          parent,
          child,
          parentTJoint,
          jointTChild, {
            axis: axis,
            lower: limited ? joint.limits.lower : null,
            upper: limited ? joint.limits.upper : null,
            defaultValue: 0.0,
            continuous: continuous
          });
      case other:
        throw 'Joint "${joint.id}" has unsupported kinematic chain type "$other"';
    }
  }

  static function addFrames(builder:KinematicModelBuilder, robot:RobotModel, bodies:Map<String, Int>):Void {
    for (frame in robot.frames) {
      if (frame != null && frame.link != null) {
        final body = bodies.get(frame.link.id);
        if (body != null) builder.addFrame(frame.id, body, transform(frame.position, frame.rotation));
      }
    }
  }

  /** Builds a rigid transform from raw position and xyzw rotation arrays, normalizing the quaternion. */
  static function transform(position:Array<Float>,
      rotation:Array<Float>):Transform3 return Transform3.from(Vec3.fromArray(position),
    Quat.fromArray(rotation).normalized());

  static function unitAxis(joint:Joint):Vec3 {
    if (joint.axis == null || joint.axis.length != 3) throw 'Joint "${joint.id}" has an invalid motion axis';
    final x = joint.axis[0];
    final y = joint.axis[1];
    final z = joint.axis[2];
    final norm = Math.sqrt(x * x + y * y + z * z);
    if (!Math.isFinite(norm)
      || Math.abs(norm - 1.0) > 1e-6) {
      throw 'Joint "${joint.id}" motion axis must be unit length';
    }
    return Vec3(x, y, z);
  }
}
