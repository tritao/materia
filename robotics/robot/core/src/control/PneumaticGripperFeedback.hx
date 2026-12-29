package materia.robot.control;

import materia.robot.execution.ProcessEventValue;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeJointBlueprint;
import materia.robot.runtime.RobotSnapshot;

/** Read-only opening confirmation for a cylinder and its coupled parallel jaw. */
class PneumaticGripperFeedback {
  final ends:Array<{joint:RobotRuntimeJointBlueprint, lower:Bool}> = [];

  public function new(blueprint:RobotRuntimeBlueprint, graspSensor:String) {
    final sensor = blueprint.sensorById(graspSensor);
    if (sensor == null || sensor.kind != "joint_switch") return;
    final drives =
      [for (drive in blueprint.cylinderDrives) if (drive.isPneumatic() && drive.joint == sensor.joint) drive];
    if (drives.length != 1 || drives[0].channelB == null) return;
    final drive = drives[0];
    final couplings = [for (coupling in blueprint.couplings)
      if (coupling.leader == drive.joint || coupling.follower == drive.joint) coupling];
    // Other mechanisms retain the normal opening dwell.
    if (couplings.length != 1 || couplings[0].leader != drive.joint) return;
    final coupling = couplings[0];
    if (drive.joint < 0 || drive.joint >= blueprint.joints.length || coupling.follower < 0
      || coupling.follower >= blueprint.joints.length || coupling.ratio == 0) {
      return;
    }
    final leader = blueprint.joints[drive.joint];
    final follower = blueprint.joints[coupling.follower];
    final lower = drive.extendSign > 0;
    final target = (lower ? leader.lowerLimit : leader.upperLimit) * coupling.ratio + coupling.offset;
    final followerLower = lower == (coupling.ratio > 0);
    if (Math.abs(target - (followerLower ? follower.lowerLimit : follower.upperLimit)) > 1e-8) return;
    ends.push({joint: leader, lower: lower});
    ends.push({joint: follower, lower: followerLower});
  }

  /** Both observed jaws must be settled at their opening stops with opening commanded. */
  public function isOpen(state:RobotSnapshot, command:ProcessEventValue):Bool {
    switch command {
      case Digital(false):
      case _: return false;
    }
    if (ends.length != 2) return false;
    for (end in ends) {
      final joint = end.joint;
      if (joint.joint >= state.q.length || joint.joint >= state.dq.length) return false;
      final q = state.q.get(joint.joint);
      final velocity = state.dq.get(joint.joint);
      if (!Math.isFinite(q) || !Math.isFinite(velocity) || Math.abs(velocity) > 1e-4) return false;
      final target = end.lower ? joint.lowerLimit : joint.upperLimit;
      final inward = (q - target) * (end.lower ? 1 : -1);
      // The compliant end cushion can put an open jaw slightly beyond its nominal stroke.
      if (inward > 1e-5 || inward < -joint.overtravel - 1e-5) return false;
    }
    return true;
  }
}
