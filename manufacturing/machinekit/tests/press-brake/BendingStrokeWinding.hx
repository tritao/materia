import materia.kinematics.KinematicPeriods;
import materia.motion.robot.JointLifts;
import materia.robot.manipulation.Manipulator;

/** Choose periodic turns from the preceding handling state, retaining the complete checked stroke.
 * Endpoint geometry is invariant; the transfer itself still needs ordinary collision planning.
 */
class BendingStrokeWinding {
  public static function choose(arm:Manipulator, lifts:JointLifts, approach:Array<Float>, stroke:Array<Array<Float>>,
      reference:Array<Float>):{
        entry:Array<Float>,
        samples:Array<Array<Float>>
      } {
    if (arm == null || lifts == null || approach == null || reference == null || stroke == null || stroke.length == 0
      || arm.dofCount() != 6 || approach.length != 6 || reference.length != 6) {
      throw "Bending winding needs a six-axis approach, reference and complete checked stroke";
    }
    for (q in [approach, reference].concat(stroke)) {
      if (q == null || q.length != 6) throw "Bending winding received an incomplete configuration";
      for (v in q) {
        if (!Math.isFinite(v)) throw "Bending winding requires finite configurations";
      }
    }
    var chosen:Null<{entry:Array<Float>, samples:Array<Array<Float>>}> = null;
    var best = Math.POSITIVE_INFINITY;
    for (lift in lifts.enumerate(approach)) {
      if (BendingRobotGripCheck.marginFailure(arm, lift.q) != null
        || !preservesGeometry(arm, approach, lift.q)) {
        continue;
      }
      final shift = [for (i in 0...6) lift.q[i] - approach[i]];
      final samples = [for (q in stroke) [for (i in 0...6) q[i] + shift[i]]];
      var valid = true;
      for (q in samples) {
        if (BendingRobotGripCheck.marginFailure(arm, q) != null) {
          valid = false;
          break;
        }
      }
      if (!valid) continue;
      var cost = 0.0;
      for (i in 0...6) cost += (lift.q[i] - reference[i]) * (lift.q[i] - reference[i]);
      if (cost < best) {
        best = cost;
        chosen = {entry: lift.q.copy(), samples: samples};
      }
    }
    if (chosen == null) throw "No periodic winding retains the complete checked stroke's joint margin";
    return chosen;
  }

  /** An affine joint can share a rotary DOF without itself being periodic. Verify every
   * compiled mechanical joint, so a geared rotation or a driven slide cannot be wrapped away.
   */
  public static function preservesGeometry(arm:Manipulator, from:Array<Float>, to:Array<Float>):Bool
    return KinematicPeriods.equivalent(arm.model, arm.stateOf(from).q, arm.stateOf(to).q);
}
