package nativekit.sim;

/** Optional axis, limits, and drive parameters for `SimWorld.createJointWithOptions`. */
typedef SimJointOptions = {
  /** Unit joint axis expressed in body A's local frame (defaults to `[0, 0, 1]`). */
  ?axisA:Array<Float>,
  /** Lower position limit in SI (radians for revolute, metres for prismatic). Active when `lowerLimit < upperLimit`. */
  ?lowerLimit:Float,
  /** Upper position limit in SI (radians for revolute, metres for prismatic). Active when `lowerLimit < upperLimit`. */
  ?upperLimit:Float,
  /** Force/torque ceiling in SI (N or N m); 0 means unspecified, negative means unpowered. */
  ?maxForce:Float,
  /** Rotor/reflected inertia in SI (kg m² or kg). */
  ?armature:Float,
  /** Passive viscous damping in SI (N m s/rad or N s/m). */
  ?damping:Float,
  /** Passive dry friction loss in SI (N m or N). */
  ?frictionLoss:Float
};
