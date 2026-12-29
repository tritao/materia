package materia.kinematics;

/**
 * Periodic coordinate changes preserve every mechanical body pose with the same root poses.
 * Check compiled joints rather than only driving DOFs: an affine follower can be a
 * fractional geared rotation or a non-periodic translation driven by a rotary coordinate.
 */
class KinematicPeriods {
  public static function equivalent(model:KinematicModel, from:Array<Float>, to:Array<Float>):Bool {
    if (model == null || from == null || to == null || from.length != model.dofCount()
      || to.length != model.dofCount()) {
      throw "Mechanical periodicity requires two complete model configurations";
    }
    for (values in [from, to]) {
      for (v in values) {
        if (!Math.isFinite(v)) throw "Mechanical periodicity requires finite coordinates";
      }
    }
    for (joint in 0...model.jointCount()) {
      var delta = 0.0;
      for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1])
        delta += model.jointTermScale[term] * (to[model.jointTermDof[term]] - from[model.jointTermDof[term]]);
      if (!Math.isFinite(delta)) return false;
      switch model.jointKind[joint] {
        case JointKind.Revolute:
          if (Math.abs(delta - 2 * Math.PI * Math.round(delta / (2 * Math.PI))) > 0.0000000001) return false;
        case JointKind.Prismatic:
          if (Math.abs(delta) > 0.0000000001) return false;
        case JointKind.Fixed:
      }
    }
    return true;
  }
}
