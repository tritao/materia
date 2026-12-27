package motionkit.robot;

import motionkit.kinematics.IkTolerance;
import robotkit.manipulation.KinematicGroup;

/** Selects an FK-verified model-derived family; unsupported geometry stays explicit. */
class BranchIk {
  public static function of(group:KinematicGroup, ?tolerance:IkTolerance):AnalyticIk {
    if (group == null) throw "Branch IK requires a kinematic group";
    final reasons:Array<String> = [];
    try return CartesianAnalyticIk(group) catch (error:Exception) reasons.push("Cartesian: " + '$error');
    try return EaikAnalyticIk(group) catch (error:Exception) reasons.push("EAIK: " + '$error');
    return NumericBranchIk(group, reasons.join("; "), tolerance);
  }
}
