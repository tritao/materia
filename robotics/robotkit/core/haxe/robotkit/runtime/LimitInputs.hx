package robotkit.runtime;

import robotkit.core.SensorFrame;
import robotkit.model.JointSwitch;

/**
 * Which joints' limit inputs are active. A joint's input is active while any of its limit switches is tripped; a home
 * switch that is also its end's limit (`JointSwitch.limitOnceReferenced`, one input wired for both) counts only once its
 * joint is referenced, so the homing cycle can seek it.
 */
class LimitInputs {
  final joints = new Map<String, Int>();
  final shared = new Map<String, Bool>();
  final releasing = new Map<String, Bool>();

  /** `jointIndex` gives a switch's joint's index, or -1 when the robot has no such joint. */
  public function new(switches:Array<JointSwitch>, jointIndex:(String) -> Int) {
    for (contact in switches) {
      if (contact.role == "limit" || contact.limitOnceReferenced) {
        var index = jointIndex(contact.joint);
        if (index < 0) throw 'Limit switch "${contact.id}" monitors an unknown joint';
        joints.set(contact.id, index);
        if (contact.limitOnceReferenced) shared.set(contact.id, true);
      }
    }
  }

  /** The joint whose limit input switch `id` drives, or null when it drives none. */
  public function joint(id:String):Null<Int> return joints.get(id);

  /**
   * A shared input is still pressed when its captured home edge is
   * latched. Permit that one input to pull off; it becomes a limit at its
   * first released reading. Ordinary reference changes do not suppress it.
   */
  public function allowHomeRelease(id:String):Void {
    if (shared.exists(id)) releasing.set(id, true);
  }

  /** Whether `joint`'s limit input is active, with `tripped` saying which switches are tripped now. */
  public function active(joint:Int, tripped:(String) -> Bool, referenced:(Int) -> Bool):Bool {
    for (id => value in joints) {
      if (value == joint) {
        var isActive = tripped(id);
        var ready = referenced(joint);
        if (releasing.exists(id)) {
          if (!ready || !isActive) releasing.remove(id);
          else continue;
        }
        if ((!shared.exists(id) || ready) && isActive) return true;
      }
    }
    return false;
  }

  /** Allocation-free equivalent of `active` for hot sensor-frame publication paths. */
  public function activeForFrames(joint:Int, frames:Map<String, SensorFrame>, ready:Bool):Bool {
    for (id => value in joints) {
      if (value == joint) {
        var signal = frames.get(id);
        var isActive = signal != null && signal.values.get(0) == 1.0;
        if (releasing.exists(id)) {
          if (!ready || !isActive) releasing.remove(id);
          else continue;
        }
        if ((!shared.exists(id) || ready) && isActive) return true;
      }
    }
    return false;
  }
}
