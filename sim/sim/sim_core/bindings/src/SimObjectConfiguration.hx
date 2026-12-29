package nativekit.sim;

import materia.spatial.Transform3;

/** Creation-time physical description, independent of later geometry changes.
    Applying it restores properties, while native pose/twist and reset poses
    remain owned by the object. Contact arrays are copied on capture. */
class SimObjectConfiguration {
  final surface:Null<SimContactSurface>;

  public function new(public final motion:MotionType, public final shape:SimShape, public final mass:Float,
      public final restContactGroup:Null<Int64>,
      surface:Null<SimContactSurface>, final inertial:Null<SimInertialProperties>) {
    this.surface = surface == null ? null : SimContactSurface(surface.friction, surface.frictionDimensions,
      surface.contactTimeConstant, surface.contactDampingRatio, surface.contactFilter);
  }

  public function restore(object:SimObject):Void object.reconfigure(motion, shape, mass, restContactGroup, surface,
    inertial);

  /** Remaining material is a free body. Retain contact response but remove
      the assembly rest group that would otherwise filter out its supports. */
  public function freeBody(shape:SimShape, mass:Float,
      inertial:SimInertialProperties):SimObjectConfiguration return SimObjectConfiguration(MotionType.Dynamic,
    shape,
    mass, null, surface, inertial);

  public function create(session:SimSession, pose:Transform3):SimObject return session.createObject(motion, shape, pose,
    mass, restContactGroup, surface, inertial);
}
