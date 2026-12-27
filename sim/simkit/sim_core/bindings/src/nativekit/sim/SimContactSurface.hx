package nativekit.sim;

import NativeKitSim;

/** Contact response for an environment shape. Lengths are seconds and friction is dimensionless. */
class SimContactSurface {
  public final friction:Array<Float>;

  public function new(?friction:Array<Float>,
      public final frictionDimensions:Int = 0,
      public final contactTimeConstant:Float = 0.0,
      public final contactDampingRatio:Float = 0.0,
      public final contactFilter:SimContactFilter = SimContactFilter.Layers) {
    this.friction = friction?.copy() ?? [0.0, 0.0, 0.0];
    final error = validate();
    if (error != null) throw error;
  }

  public function writeNative(target:nksim_surface):Void {
    target.set_struct_size(nksim_surface.byteSize());
    for (axis in 0...3) target.set_friction(axis, friction[axis]);
    target.set_friction_dimensions(frictionDimensions);
    target.set_contact_time_constant(contactTimeConstant);
    target.set_contact_damping_ratio(contactDampingRatio);
    target.set_contact_filter(contactFilter);
  }

  function validate():Null<String> {
    if (friction == null || friction.length != 3) return "contact friction needs three values";
    for (value in friction) {
      if (!Math.isFinite(value)
        || value < 0.0) {
        return "contact friction must be finite and non-negative";
      }
    }
    if (frictionDimensions != 0 && frictionDimensions != 1 && frictionDimensions != 3
      && frictionDimensions != 4 && frictionDimensions != 6) {
      return "friction dimensions must be 0, 1, 3, 4 or 6";
    }
    if (contactFilter < SimContactFilter.Layers
      || contactFilter > SimContactFilter.PairsAndEnvironment) {
      return "contact filter is not supported";
    }
    if (!Math.isFinite(contactTimeConstant) || contactTimeConstant < 0.0 || !Math.isFinite(contactDampingRatio)
      || contactDampingRatio < 0.0) {
      return "contact time constant and damping ratio must be finite and non-negative";
    }
    return null;
  }
}
