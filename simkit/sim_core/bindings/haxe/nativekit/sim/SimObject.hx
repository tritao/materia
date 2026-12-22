package nativekit.sim;

import NativeKitSim;
import spatialkit.Transform3;

/** One environment body owned by a session. */
class SimObject implements std.Disposable {
  @:allow(nativekit.sim.SimSession) final session:SimSession;
  public final handle:nksim_object;
  public final initialConfiguration:SimObjectConfiguration;
  public var motion(default, null):MotionType;
  /** The collision shape the object was created with. */
  public var shape(default, null):SimShape;

  @:allow(nativekit.sim.SimSession) private function new(session:SimSession, handle:nksim_object,
      configuration:SimObjectConfiguration) {
    this.session = session;
    this.handle = handle;
    initialConfiguration = configuration;
    this.motion = configuration.motion;
    this.shape = configuration.shape;
  }

  /** Replaces geometry and inertia while stopped, retaining native identity,
      pose/twist, joints and reset pose. The description persists across reset. */
  public function reconfigure(motion:MotionType, shape:SimShape, mass:Float = 0.0, ?restContactGroup:Int64,
      ?surface:SimContactSurface, ?inertial:SimInertialProperties):Void session.reconfigureObject(this, motion, shape,
    mass, restContactGroup, surface, inertial);

  @:allow(nativekit.sim.SimSession) private function reconfigured(motion:MotionType, shape:SimShape):Void {
    this.motion = motion;
    this.shape = shape;
  }

  /** Moves a kinematic object for the next tick, while stopped or running. */
  public function drive(pose:Transform3):Void SimWorld.check(NativeKitSim.nksim_session_drive_object(session.nativeHandle(),
    handle, SimPoseNative.toNative(pose)),
    "object.drive");

  /** Moves the object at rest while stopped; the pose becomes its reset pose. */
  public function teleport(pose:Transform3):Void SimWorld.check(NativeKitSim.nksim_session_teleport_object(session.nativeHandle(),
    handle, SimPoseNative.toNative(pose)),
    "object.teleport");

  /** Push this object for the next tick only; see `SimSession.pushObject`. */
  public function pushForNextTick(force:Array<Float>, torque:Array<Float>):Void session.pushObject(this, force, torque);

  /** Places a free dynamic object on the next physics tick and clears its velocity. */
  public function setPoseForNextTick(pose:Transform3):Void session.setObjectPoseForNextTick(this, pose);

  /** Whether this free dynamic body intersects an oriented volume. */
  public function overlapsVolume(pose:Transform3,
      halfExtents:Array<Float>):Bool return session.objectOverlapsVolume(this,
    pose,
    halfExtents);

  /** Whether this dynamic body intersects an oriented volume even while carried. */
  public function overlapsVolumeIncludingCarried(pose:Transform3,
      halfExtents:Array<Float>):Bool return session.objectOverlapsVolumeIncludingCarried(this, pose, halfExtents);

  /** Changes this dynamic body's inertial mass without teleporting it. */
  public function setMass(mass:Float):Void session.setObjectMass(this, mass);

  /** Removes the object while stopped. */
  public function dispose():Void SimWorld.check(NativeKitSim.nksim_session_destroy_object(session.nativeHandle(),
    handle),
    "object.dispose");
}
