package materia.motion.robot;

import materia.robot.model.Actuator;
import materia.robot.model.RobotModel;

/** Absolute logical home at the wired end, with drive/switch uncertainty inside travel. */
class HomingDatum {
  /** Put a switch-referenced stepper home inside the soft limit by its stated uncertainty. */
  public static function forAxis(model:RobotModel, axisId:String, lower:Float, upper:Float):Float {
    var home = lower;
    var jointIndex = -1;
    for (index in 0...model.joints.length) {
      if (model.joints[index].id == axisId) jointIndex = index;
    }
    if (jointIndex < 0) throw 'Gantry axis "$axisId" has no compiled joint';
    var repeatability = 0.0;
    var homeSide = 0;
    for (contact in model.switches) {
      if (contact.role == "home" && contact.joint == axisId) {
        if (homeSide != 0 && homeSide != contact.side) throw 'Machine axis "$axisId" homes at conflicting ends';
        homeSide = contact.side;
        repeatability = Math.max(repeatability, contact.repeatability);
      }
    }
    home = homeSide > 0 ? upper : lower;
    var resolution = 0.0;
    for (actuator in model.actuators) {
      final mapping = singleLeaderRatio(model, actuator);
      final microsteps = actuator.microsteps;
      if (mapping == null || mapping.jointIndex != jointIndex || microsteps == null
        || microsteps <= 0 || actuator.fullStepsPerRevolution <= 0.0) {
        continue;
      }
      resolution = Math.max(resolution,
        2 * Math.PI / (actuator.fullStepsPerRevolution * microsteps * Math.abs(mapping.ratio)));
    }
    if (repeatability == 0.0 && resolution == 0.0) return home;
    final inset = repeatability + resolution;
    if (!Math.isFinite(inset) || inset <= 0.0 || inset >= upper - lower)
      throw 'Gantry axis "$axisId" has no room for its switch and drive home uncertainty';
    return homeSide > 0 ? upper - inset : lower + inset;
  }

  /** Resolve a single-leader transmission chain in materia.robot.model without depending on robotkit-serial. */
  static function singleLeaderRatio(model:RobotModel,
      actuator:Actuator):Null<{jointIndex:Int, ratio:Float}> {
    var target:String;
    var ratio:Float;
    switch actuator.transmission {
      case SimpleTransmission(joint, value, _):
        target = joint;
        ratio = value;
    }
    final visited = Map<String, Bool>();
    while (true) {
      if (visited.exists(target)) throw 'Transmission cycle at "$target"';
      visited.set(target, true);
      final terms = [for (coupling in model.couplings) if (coupling.follower == target) coupling];
      if (terms.length == 0) {
        for (index in 0...model.joints.length) {
          if (model.joints[index].id == target)
            return {jointIndex: index, ratio: ratio};
        }
        throw 'Actuator "${actuator.id}" follows missing joint "$target"';
      }
      if (terms.length != 1) return null;
      final term = terms[0];
      ratio *= term.ratio;
      if (!Math.isFinite(ratio) || ratio == 0.0)
        throw 'Transmission for "${actuator.id}" must be finite and nonzero';
      target = term.leader;
    }
    return null;
  }
}
