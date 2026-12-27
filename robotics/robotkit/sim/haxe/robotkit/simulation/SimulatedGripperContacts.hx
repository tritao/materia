package robotkit.simulation;

import robotkit.runtime.RobotContact;
import robotkit.runtime.RobotContactOtherKind;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;

/**
 * What a simulated parallel gripper holds: free objects both jaws touch while the jaw switch confirms
 * a grip. It only observes the physics; the jaws are driven by their controller through the cylinder's
 * valve, and a held part is never attached kinematically.
 */
class SimulatedGripperContacts {
  public final runtime:RobotRuntime;
  public final graspSensor:String;
  /** Jaw links derived from the cylinder joint and its mirrored follower. */
  public final contactLinks:Array<Int>;

  public function new(runtime:RobotRuntime, blueprint:RobotRuntimeBlueprint, graspSensor:String) {
    if (runtime == null || blueprint == null || graspSensor == null || graspSensor == "")
      throw "Simulated gripper contacts need a runtime and a jaw switch";
    var sensor = blueprint.sensorById(graspSensor);
    if (sensor == null || sensor.kind != "joint_switch" || sensor.joint < 0)
      throw 'Gripper feedback "$graspSensor" must be a joint switch';
    this.runtime = runtime;
    this.graspSensor = graspSensor;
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
    var left:Array<Int> = [], right:Array<Int> = [];
    for (contact in contacts) {
      if (contact.active && contact.otherKind == RobotContactOtherKind.Object) {
        var pad:Null<Array<Int>> = contact.linkIndex == contactLinks[0] ? left
          : contact.linkIndex == contactLinks[1] ? right : null;
        if (pad != null && !pad.contains(contact.otherObject)) pad.push(contact.otherObject);
      }
    }
    return [for (object in left) if (right.contains(object)) object];
  }
}
