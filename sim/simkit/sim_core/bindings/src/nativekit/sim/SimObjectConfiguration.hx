package nativekit.sim;

import spatialkit.Transform3;

/** Creation-time physical description, independent of later geometry changes.
    Applying it restores properties, while native pose/twist and reset poses
    remain owned by the object. Contact arrays are copied on capture. */
class SimObjectConfiguration {
  public final motion:MotionType;
  public final shape:SimShape;
  public final mass:Float;
  public final restContactGroup:Null<Int64>;
  final surface:Null<SimContactSurface>;
  final inertial:Null<SimInertialProperties>;

  public function new(motion:MotionType, shape:SimShape, mass:Float, restContactGroup:Null<Int64>,
      surface:Null<SimContactSurface>, inertial:Null<SimInertialProperties>) {
    this.motion = motion;
    this.shape = shape;
    this.mass = mass;
    this.restContactGroup = restContactGroup;
    this.surface = surface == null ? null : new SimContactSurface(surface.friction, surface.frictionDimensions,
      surface.contactTimeConstant, surface.contactDampingRatio, surface.contactFilter);
    this.inertial = inertial;
  }

  public function restore(object:SimObject):Void object.reconfigure(motion, shape, mass, restContactGroup, surface,
    inertial);

  /** Remaining material is a free body. Retain contact response but remove
      the assembly rest group that would otherwise filter out its supports. */
  public function freeBody(shape:SimShape, mass:Float,
      inertial:SimInertialProperties):SimObjectConfiguration return new SimObjectConfiguration(MotionType.Dynamic,
    shape,
    mass, null, surface, inertial);

  public function create(session:SimSession, pose:Transform3):SimObject return session.createObject(motion, shape, pose,
    mass, restContactGroup, surface, inertial);
}
