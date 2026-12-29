package materia.process;

import materia.process.skill.WeldPlan.WeldParameters;
import materia.process.tool.WeldArcModel;

/** Deposition follows seam progress, including the checked acceleration law. */
class WeldWireRate {
  public static function forProgress(parameters:WeldParameters, from:Float, to:Float, seconds:Float,
      overlapEnd:Float):Float {
    if (parameters == null || !Math.isFinite(from) || !Math.isFinite(to) || !Math.isFinite(seconds)
      || !Math.isFinite(overlapEnd) || from < 0 || to < from || seconds <= 0
      || !Math.isFinite(parameters.travelSpeed) || parameters.travelSpeed <= 0
      || !Math.isFinite(parameters.wireSpeed) || parameters.wireSpeed < WeldArcModel.MIN_WIRE_SPEED) {
      throw "Weld deposition rate needs ordered progress, a positive interval and a sustainable recipe";
    }
    if ((from + to) / 2 < overlapEnd) return WeldArcModel.MIN_WIRE_SPEED;
    final rate = parameters.wireSpeed * (to - from) / (seconds * parameters.travelSpeed);
    return Math.max(WeldArcModel.MIN_WIRE_SPEED, Math.min(parameters.wireSpeed, rate));
  }
}
