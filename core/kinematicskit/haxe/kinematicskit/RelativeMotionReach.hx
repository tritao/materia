package kinematicskit;

/**
 * Configuration-independent pair motion bounds in the lowest common ancestor's frame.
 * A shared ancestor transform preserves Euclidean separation and need not inflate either
 * object. Every joint below that ancestor still contributes, including affine followers
 * driven by a DOF also used above the ancestor. Geometry uncertainty and margins are separate.
 */
class RelativeMotionReach {
  public final model:KinematicModel;

  public function new(model:KinematicModel) {
    if (model == null) throw "Relative motion reach requires a compiled model";
    this.model = model;
  }

  /**
   * Dot these nonnegative coefficients with per-DOF travel to bound the change
   * of pair separation. Each radius encloses its complete geometry in its body frame.
   */
  public function coefficients(a:Int, radiusA:Float, b:Int, radiusB:Float):Array<Float> {
    for (body in [a, b]) {
      if (body < 0 || body >= model.bodyCount()) throw "Relative motion body is outside its model";
    }
    for (radius in [radiusA, radiusB]) {
      if (!Math.isFinite(radius) || radius < 0) throw "Relative motion radii must be finite and nonnegative";
    }
    var ancestors = [for (_ in 0...model.bodyCount()) false];
    var current = a;
    while (current >= 0) {
      ancestors[current] = true;
      current = parent(current);
    }
    var common = b;
    while (common >= 0 && !ancestors[common]) common = parent(common);
    var result = [for (_ in 0...model.dofCount()) 0.0];
    append(a, radiusA, common, result);
    append(b, radiusB, common, result);
    return result;
  }

  function parent(body:Int):Int {
    var joint = model.bodyParentJoint[body];
    return joint < 0 ? -1 : model.jointParent[joint];
  }

  function append(body:Int, radius:Float, common:Int, result:Array<Float>):Void {
    while (body != common && model.bodyParentJoint[body] >= 0) {
      var joint = model.bodyParentJoint[body];
      radius += length(model.jointJointTChild, joint);
      switch model.jointKind[joint] {
        case JointKind.Revolute:
          for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1])
            result[model.jointTermDof[term]] += Math.abs(model.jointTermScale[term]) * radius;
        case JointKind.Prismatic:
          for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1])
            result[model.jointTermDof[term]] += Math.abs(model.jointTermScale[term]);
          radius += Math.max(Math.abs(model.jointLower[joint]), Math.abs(model.jointUpper[joint]));
        case JointKind.Fixed:
      }
      radius += length(model.jointParentTJoint, joint);
      body = model.jointParent[joint];
    }
  }

  static function length(transforms:Array<Float>, joint:Int):Float {
    var i = 7 * joint;
    return Math.sqrt(transforms[i] * transforms[i] + transforms[i + 1] * transforms[i + 1]
      + transforms[i + 2] * transforms[i + 2]);
  }
}
