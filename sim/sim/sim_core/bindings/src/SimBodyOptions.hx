package nativekit.sim;

/** Optional collision filtering and inertial overrides for `SimWorld.createBodyWithOptions`. */
typedef SimBodyOptions = {
  /** Collision category bitmask (default 1). */
  ?collisionLayer:Int,
  /** Collision acceptance bitmask (default 1). */
  ?collisionMask:Int,
  /** Nonzero group excludes contacts between bodies overlapping in their rest pose. */
  ?restContactGroup:Int,
  /** Explicit local centre of mass (m) and centroidal inertia tensor (kg m²). */
  ?inertial:SimInertialProperties
};
