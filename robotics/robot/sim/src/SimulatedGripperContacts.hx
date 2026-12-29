package materia.robot.simulation;

import materia.robot.runtime.RobotContact;
import materia.robot.runtime.RobotContactOtherKind;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeBlueprint;

/**
 * What a simulated parallel gripper holds: free objects both jaws touch while the jaw switch confirms
 * a grip. It only observes the physics; the jaws are driven by their controller through the cylinder's
 * valve, and a held part is never attached kinematically.
 */
class SimulatedGripperContacts {
  /** Jaw links derived from the cylinder joint and its mirrored follower. */
  public final contactLinks:Array<Int>;

  public function new(public final runtime:RobotRuntime, blueprint:RobotRuntimeBlueprint,
      public final graspSensor:String) {
    if (runtime == null || blueprint == null || graspSensor == null || graspSensor == "")
      throw "Simulated gripper contacts need a runtime and a jaw switch";
    final sensor = blueprint.sensorById(graspSensor);
    if (sensor == null || sensor.kind != "joint_switch" || sensor.joint < 0)
      throw 'Gripper feedback "$graspSensor" must be a joint switch';
    contactLinks = [blueprint.joints[sensor.joint].childLink];
    for (coupling in blueprint.couplings) {
      if (coupling.leader == sensor.joint)
        contactLinks.push(blueprint.joints[coupling.follower].childLink);
    }
    if (contactLinks.length != 2 || contactLinks[0] == contactLinks[1])
      throw 'Parallel gripper "$graspSensor" needs two distinct, mechanically coupled jaw links';
  }

  /** Free objects supported by both jaws with confirmed width feedback, without a kinematic attachment. */
  public function grippedObjects(contacts:Array<RobotContact>):Array<Int> {
    var confirmed = false;
    for (frame in runtime.snapshot().sensors.toArray()) {
      if (frame.sensorId == graspSensor && frame.values.length > 0 && frame.values.get(0) >= 0.5) confirmed = true;
    }
    if (!confirmed) return [];
    final left:Array<Int> = [];
    final right:Array<Int> = [];
    for (contact in contacts) {
      if (contact.active && contact.otherKind == RobotContactOtherKind.Object) {
        final pad:Null<Array<Int>> = if (contact.linkIndex == contactLinks[0]) left
          else if (contact.linkIndex == contactLinks[1]) right else null;
        if (pad != null && !pad.contains(contact.otherObject)) pad.push(contact.otherObject);
      }
    }
    return [for (object in left) if (right.contains(object)) object];
  }
}
