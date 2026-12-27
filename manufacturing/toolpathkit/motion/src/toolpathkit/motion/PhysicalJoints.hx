package toolpathkit.motion;

import robotkit.model.JointType;
import robotkit.model.RobotModel;
import robotkit.simulation.Simulation;
import spatialkit.Quat;
import spatialkit.Vec3;

/**
 * Where physics has some of a robot's joints, read from its links: a device robot's snapshot is the device's
 * reconstruction from step counts (what the controller knows), while a belt that stretches or a carriage that swings
 * moves the links. A prismatic joint's value is the child link's travel along the joint's axis relative to its parent, a
 * revolute joint's the child's turn about it (unwrapped, so a continuous joint like an extruder keeps counting).
 * Values are absolute: the links' pose when the reader is made is the robot as built, every joint at its coordinate zero
 * (the assembly's initial pose, where the device also powers on), so a value is that zero plus the links' travel since. A
 * turning joint's whole turns are not in its links' pose: the first reading takes the count nearest the reported value.
 */
class PhysicalJoints {
  final simulation:Simulation;
  final robotIndex:Int;
  final joints:Array<Int>;
  final model:RobotModel;
  final parents:Array<Int> = [];
  final children:Array<Int> = [];
  /** Each joint's axis in its parent link's frame and in its child link's frame. */
  final parentAxes:Array<Vec3> = [];
  final childAxes:Array<Vec3> = [];
  final referencePosition:Array<Vec3> = [];
  final referenceRotation:Array<Quat> = [];
  var turned:Array<Float> = [];
  var counted = false;

  /** The joints (indices into `model.joints`) to read from `simulation`'s robot `robotIndex`, which stands as built. */
  public function new(simulation:Simulation, robotIndex:Int, model:RobotModel, joints:Array<Int>) {
    this.simulation = simulation;
    this.robotIndex = robotIndex;
    this.model = model;
    this.joints = joints.copy();
    for (index in joints) {
      var joint = model.joints[index];
      if (joint.type != JointType.Prismatic && joint.type != JointType.Revolute && joint.type != JointType.Continuous)
        throw 'Joint "${joint.id}" is not prismatic, revolute or continuous: its physical value is not read from its links';
      parents.push(model.links.indexOf(joint.parent));
      children.push(model.links.indexOf(joint.child));
      var axis = Vec3.fromArray(joint.axis).normalized();
      parentAxes.push(Quat.fromArray(joint.parentFrameRotation).rotate(axis));
      childAxes.push(Quat.fromArray(joint.childFrameRotation).rotate(axis));
    }
    var pose = relative();
    for (slot in 0...joints.length) {
      referencePosition.push(pose.offsets[slot]);
      referenceRotation.push(pose.rotations[slot]);
      turned.push(0.0);
    }
  }

  /** The joints' physical values, in the order given, when the device reports `reported` (which only counts turns). */
  public function read(reported:Array<Float>):Array<Float> {
    var pose = relative();
    var values = [for (slot in 0...joints.length) value(slot, pose.offsets[slot], pose.rotations[slot],
      reported[slot])];
    counted = true;
    return values;
  }

  /** Each child link's position and turn in its parent link's frame. */
  function relative():{offsets:Array<Vec3>, rotations:Array<Quat>} {
    var offsets:Array<Vec3> = [], rotations:Array<Quat> = [];
    for (slot in 0...joints.length) {
      var parent = simulation.linkPose(robotIndex, parents[slot]),
        child = simulation.linkPose(robotIndex,
          children[slot]);
      var inverse = Quat.fromArray(parent.rotation).conjugate();
      offsets.push(inverse.rotate(Vec3.fromArray(child.position).sub(Vec3.fromArray(parent.position))));
      rotations.push(inverse.multiply(Quat.fromArray(child.rotation)));
    }
    return {offsets: offsets, rotations: rotations};
  }

  function value(slot:Int, offset:Vec3, rotation:Quat, reported:Float):Float {
    if (model.joints[joints[slot]].type
      == JointType.Prismatic) {
      return offset.sub(referencePosition[slot]).dot(parentAxes[slot]);
    }
    // The child's turn since it was built, in its own frame, about the axis, in (-pi, pi].
    var delta = referenceRotation[slot].conjugate().multiply(rotation);
    if (delta.w < 0) delta = new Quat(-delta.x, -delta.y, -delta.z, -delta.w);
    var vector = new Vec3(delta.x, delta.y, delta.z);
    var angle = 2.0 * Math.atan2(vector.dot(childAxes[slot]), delta.w);
    // Whole turns: the first reading's nearest the reported value, then the nearest the last reading, so a joint that
    // keeps turning keeps counting.
    var near = counted ? turned[slot] : reported;
    turned[slot] = angle + Math.round((near - angle) / (2.0 * Math.PI)) * 2.0 * Math.PI;
    return turned[slot];
  }
}
