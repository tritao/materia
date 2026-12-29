package materia.robot.device;

import materia.robot.model.Actuator;
import materia.robot.model.RobotModel;

/** Actuator = ratio * (independent joint - offset), in SI coordinates. */
struct DeviceTransmissionMapping {
  public final jointIndex:Int;
  public final ratio:Float;
  public final offset:Float;
  /** False when a shaft follows a sum of independent coordinates. */
  public final singleLeader:Bool;
}

/** Resolve complete one-leader transmission chains for RKD's physical channel grouping. */
class DeviceTransmission {
  public static function of(model:RobotModel, actuator:Actuator):DeviceTransmissionMapping {
    var target:String;
    var ratio:Float;
    var offset:Float;
    switch actuator.transmission {
      case SimpleTransmission(joint, value, zero):
        target = joint;
        ratio = value;
        offset = zero;
    }
    function indexOf(id:String):Int {
      for (index in 0...model.joints.length) {
        if (model.joints[index].id == id) return index;
      }
      throw 'Device actuator "${actuator.id}" follows missing joint "$id"';
    }
    final original = DeviceTransmissionMapping(jointIndex: indexOf(target), ratio:, offset:, singleLeader: false);
    final visited = Map<String, Bool>();
    while (true) {
      if (visited.exists(target)) throw 'Device transmission cycle at "$target"';
      visited.set(target, true);
      final terms = [for (coupling in model.couplings) if (coupling.follower == target) coupling];
      if (terms.length == 0) {
        return DeviceTransmissionMapping(jointIndex: indexOf(target), ratio:, offset:,
          singleLeader: true);
      }
      // A sum cannot be represented by RKD6's one-coordinate channel. Preserve the
      // original shaft coordinate; the native compiler evaluates its coupling sum.
      if (terms.length != 1) return original;
      final term = terms[0];
      // follower = term.ratio * leader + term.offset; the transmission
      // stores a joint-coordinate zero, rather than an actuator-coordinate sum.
      offset = (offset - term.offset) / term.ratio;
      ratio *= term.ratio;
      if (!Math.isFinite(ratio) || ratio == 0
        || !Math.isFinite(offset)) {
        throw 'Device transmission for "${actuator.id}" must be finite and nonzero';
      }
      target = term.leader;
    }
    return original;
  }
}
