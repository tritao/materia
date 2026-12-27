package nativekit.sim;

import NativeKitScene;
import NativeKitSim;
import nativekit.scene.Scene;
import spatialkit.Transform3;

/**
 * One shared simulated space around a borrowed world and scene: the fixed
 * clock, stepping, realtime ticking, and the objects and actors every
 * participant shares. Dispose it before the world and scene.
 */
class SimSession implements std.Disposable {
  /** Concrete execution category, including Test for diagnostic dynamics. */
  public final fidelity:SimulationFidelity;
  public final modelLayers:SimulationModelLayers;
  final owner:Ownednksim_session;
  final statusScratch:nksim_session_status = new nksim_session_status();
  final clockScratch:nksim_clock = new nksim_clock();
  final stepObservers:Array<{id:Int, callback:() -> Void}> = [];
  final resetObservers:Array<{id:Int, callback:() -> Void}> = [];
  var nextStepObserverId:Int = 1;
  var topologyOpen:Bool = false;
  var disposed:Bool = false;

  public function new(scene:Scene, final world:nksim_world) {
    final desc = new nksim_session_desc();
    desc.set_struct_size(nksim_session_desc.byteSize());
    desc.set_scene(scene.nativeHandle());
    desc.set_world(world);
    final result = NativeKitSim.nksim_session_create(desc);
    SimWorld.check(result.status, "session.create");
    owner = result.out_session;
    final profile = statusScratch;
    profile.set_struct_size(nksim_session_status.byteSize());
    final statusResult = NativeKitSim.nksim_session_get_status(owner.borrow(), profile);
    if (statusResult.status != NativeKitSimConstants.NKSIM_OK) {
      owner.close();
      SimWorld.check(statusResult.status, "session.status");
    }
    final level = profile.get_fidelity();
    fidelity = switch level {
      case NativeKitSimConstants.NKSIM_FIDELITY_PHYSICAL:
        SimulationFidelity.Physical;
      case NativeKitSimConstants.NKSIM_FIDELITY_IDEAL:
        SimulationFidelity.Ideal;
      case NativeKitSimConstants.NKSIM_FIDELITY_KINEMATIC:
        SimulationFidelity.Kinematic;
      case NativeKitSimConstants.NKSIM_FIDELITY_TEST:
        SimulationFidelity.Test;
      case _:
        owner.close();
        throw "Simulation world did not declare a concrete fidelity level";
    };
    modelLayers = SimulationModelLayers(profile.get_model_layers());
    try SimulationAcceptance.observe(fidelity) catch (error:Exception) {
      owner.close();
      throw error;
    }
  }

  /** Declare the minimum semantics before evaluating an acceptance property. */
  public function acceptance(name:String, minimum:SimulationFidelity):SimulationCheck {
    SimulationAcceptance.observe(fidelity);
    return SimulationCheck(name, minimum, fidelity);
  }

  public function nativeHandle():nksim_session {
    ensureLive();
    return owner.borrow();
  }

  /** Advances exactly one fixed tick and returns the new simulation time. */
  public function step(?ownerTimeNs:Int64):Float {
    ensureLive();
    final clock = clockScratch;
    clock.set_struct_size(nksim_clock.byteSize());
    final result = NativeKitSim.nksim_session_step(owner.borrow(),
      ownerTimeNs ?? std.Int64.ofInt(0),
      clock);
    SimWorld.check(result.status, "session.step");
    final time = clock.get_time();
    notifyStepObservers();
    return time;
  }

  function notifyStepObservers():Void {
    if (stepObservers.length == 0) return;
    for (entry in stepObservers.copy()) {
      var registered = false;
      for (current in stepObservers) {
        if (current.id == entry.id) registered = true;
      }
      if (registered) entry.callback();
    }
  }

  /**
   * Owner-paced realtime: adds `elapsedNs` of wall time and returns how many
   * fixed ticks are due, at most `maxTicks` (the excess is dropped, so a slow
   * owner slows simulation time). Run each with `stepPaced`, acting on the
   * session between them.
   */
  public function dueTicks(elapsedNs:Int64, maxTicks:Int):Int {
    ensureLive();
    final result = NativeKitSim.nksim_session_due_ticks(owner.borrow(), elapsedNs, maxTicks);
    SimWorld.check(result.status, "session.dueTicks");
    return result.out_ticks;
  }

  /** Like `step`, but participants see a realtime tick on the native monotonic clock. */
  public function stepPaced():Float {
    ensureLive();
    final clock = clockScratch;
    clock.set_struct_size(nksim_clock.byteSize());
    final result = NativeKitSim.nksim_session_step_paced(owner.borrow(), clock);
    SimWorld.check(result.status, "session.stepPaced");
    final time = clock.get_time();
    notifyStepObservers();
    return time;
  }

  /** Runs after each successful explicit step, once the shared contacts are available. */
  public function addStepObserver(callback:() -> Void):Int {
    ensureLive();
    if (callback == null) throw "Simulation session step observer is required";
    final id = nextStepObserverId++;
    stepObservers.push({id: id, callback: callback});
    return id;
  }

  public function removeStepObserver(id:Int):Void {
    for (index in 0...stepObservers.length) {
      if (stepObservers[index].id == id) {
        stepObservers.splice(index, 1);
        return;
      }
    }
  }

  public function start():Void {
    ensureLive();
    SimWorld.check(NativeKitSim.nksim_session_start(owner.borrow()), "session.start");
  }

  public function stop():Void {
    ensureLive();
    SimWorld.check(NativeKitSim.nksim_session_stop(owner.borrow()), "session.stop");
  }

  public function reset():Void {
    ensureLive();
    SimWorld.check(NativeKitSim.nksim_session_reset(owner.borrow()), "session.reset");
    if (resetObservers.length == 0) return;
    for (entry in resetObservers.copy()) {
      var registered = false;
      for (current in resetObservers) {
        if (current.id == entry.id) registered = true;
      }
      if (registered) entry.callback();
    }
  }

  /** Runs after a successful reset. Clock owners invalidate the preceding observation epoch. */
  public function addResetObserver(callback:() -> Void):Int {
    ensureLive();
    if (callback == null) throw "Simulation session reset observer is required";
    final id = nextStepObserverId++;
    resetObservers.push({id: id, callback: callback});
    return id;
  }

  public function removeResetObserver(id:Int):Void {
    for (index in 0...resetObservers.length) {
      if (resetObservers[index].id == id) {
        resetObservers.splice(index, 1);
        return;
      }
    }
  }

  public function isRunning():Bool return status().get_running() != 0;

  public function isSealed():Bool return status().get_sealed() != 0;

  public function stepIndex():Int64 return status().get_step_index();

  public function simulationTime():Float return status().get_simulation_time();

  public function fixedTimestep():Float return status().get_fixed_timestep();

  /** Batch topology changes after stop(), preserving the shared clock and other participants. */
  public function beginTopologyUpdate():Void {
    ensureLive();
    if (isRunning()) throw "Stop the session before changing topology";
    SimWorld.check(NativeKitSim.nksim_world_begin_topology_update(world), "session.beginTopologyUpdate");
    topologyOpen = true;
  }

  /** Ends the batch even when compiling it fails, which leaves the world as it was before the batch. */
  public function endTopologyUpdate():Void {
    ensureLive();
    topologyOpen = false;
    SimWorld.check(NativeKitSim.nksim_world_end_topology_update(world), "session.endTopologyUpdate");
  }

  /** Whether a batch begun here is open, so what it added is not compiled yet. */
  public function isUpdatingTopology():Bool return topologyOpen;

  public function createObject(motion:MotionType,
      shape:SimShape,
      pose:Transform3,
      mass:Float = 0.0,
      ?restContactGroup:Int64,
      ?surface:SimContactSurface,
      ?inertial:SimInertialProperties):SimObject {
    ensureLive();
    final configuration = SimObjectConfiguration(motion, shape, mass, restContactGroup, surface, inertial);
    final desc = objectDescription(motion, shape, pose, mass, restContactGroup, surface, inertial);
    var handle:nksim_object;
    if (shape.type == ShapeType.Compound) {
      final result = NativeKitSim.nksim_session_create_compound_convex_object(owner.borrow(),
        desc,
        shape.vertices,
        shape.pieceCounts);
      SimWorld.check(result.status, "session.createCompoundConvexObject");
      handle = result.out_object;
    } else if (shape.type == ShapeType.Convex) {
      final result = NativeKitSim.nksim_session_create_convex_object(owner.borrow(), desc, shape.vertices);
      SimWorld.check(result.status, "session.createConvexObject");
      handle = result.out_object;
    } else {
      final result = NativeKitSim.nksim_session_create_object(owner.borrow(), desc);
      SimWorld.check(result.status, "session.createObject");
      handle = result.out_object;
    }
    return SimObject(this, handle, configuration);
  }

  static function objectDescription(motion:MotionType, shape:SimShape, pose:Transform3, mass:Float,
      restContactGroup:Null<Int64>, surface:Null<SimContactSurface>,
      inertial:Null<SimInertialProperties>):nksim_object_desc {
    final desc = new nksim_object_desc();
    desc.set_struct_size(nksim_object_desc.byteSize());
    desc.set_motion_type(motion);
    desc.set_shape(shape.toNative());
    desc.set_pose(SimPoseNative.toNative(pose));
    desc.set_mass(mass);
    inertial?.writeNative(desc);
    if (restContactGroup != null) desc.set_rest_contact_group(restContactGroup);
    final nativeSurface = new nksim_surface();
    nativeSurface.set_struct_size(nksim_surface.byteSize());
    nativeSurface.set_contact_filter(NativeKitSimConstants.NKSIM_CONTACT_LAYERS);
    surface?.writeNative(nativeSurface);
    desc.set_surface(nativeSurface);
    return desc;
  }

  /** In-place native reconfiguration; other readers retain the same object,
      body and node handles. Requires a stopped session outside topology edits. */
  public function reconfigureObject(object:SimObject, motion:MotionType, shape:SimShape, mass:Float = 0.0,
      ?restContactGroup:Int64, ?surface:SimContactSurface, ?inertial:SimInertialProperties):Void {
    ensureLive();
    if (object == null || object.session != this) throw "Reconfiguration needs this session's object";
    final desc = objectDescription(motion, shape, Transform3.identity(), mass, restContactGroup, surface, inertial);
    final result = NativeKitSim.nksim_session_reconfigure_object(owner.borrow(), object.handle, desc,
      shape.vertices, shape.pieceCounts);
    SimWorld.check(result, "session.reconfigureObject");
    object.reconfigured(motion, shape);
  }

  /** Rigidly connect objects using their creation frames; the parent retains its motion. */
  public function createFixedJoint(parent:SimObject, child:SimObject):SimFixedJoint {
    ensureLive();
    if (parent == null || child == null || parent.session != this
      || child.session != this) {
      throw "A fixed connection needs two objects from this session";
    }
    final result = NativeKitSim.nksim_session_create_fixed_joint(owner.borrow(), parent.handle, child.handle);
    SimWorld.check(result.status, "session.createFixedJoint");
    return SimFixedJoint(this, result.out_joint);
  }

  /** Fasten at the current measured pose while stopped, retaining physical mass and motion.
   * The session removes this runtime connection on reset. */
  public function createMeasuredFixedJoint(parent:SimObject, child:SimObject):SimFixedJoint {
    ensureLive();
    if (parent == null || child == null || parent.session != this
      || child.session != this) {
      throw "A measured fixed connection needs two objects from this session";
    }
    final result = NativeKitSim.nksim_session_create_measured_fixed_joint(owner.borrow(), parent.handle, child.handle);
    SimWorld.check(result.status, "session.createMeasuredFixedJoint");
    return SimFixedJoint(this, result.out_joint);
  }

  /** Tests one free dynamic object against an oriented query box. */
  @:allow(nativekit.sim.SimObject) private function objectOverlapsVolume(object:SimObject,
      pose:Transform3, halfExtents:Array<Float>):Bool {
    ensureLive();
    if (object.session != this || halfExtents == null
      || halfExtents.length != 3) {
      throw "Object volume query needs this session's object and three half extents";
    }
    final result = NativeKitSim.nksim_session_object_overlaps_volume(owner.borrow(),
      object.handle,
      SimPoseNative.toNative(pose),
      halfExtents[0],
      halfExtents[1],
      halfExtents[2]);
    SimWorld.check(result.status, "session.objectOverlapsVolume");
    return result.out_overlaps != 0;
  }

  /** Tests one dynamic object against an oriented query box whether free or carried. */
  @:allow(nativekit.sim.SimObject) private function objectOverlapsVolumeIncludingCarried(object:SimObject,
      pose:Transform3, halfExtents:Array<Float>):Bool {
    ensureLive();
    if (object.session != this || halfExtents == null
      || halfExtents.length != 3) {
      throw "Object volume query needs this session's object and three half extents";
    }
    final result = NativeKitSim.nksim_session_object_overlaps_volume_any(owner.borrow(),
      object.handle,
      SimPoseNative.toNative(pose),
      halfExtents[0],
      halfExtents[1],
      halfExtents[2]);
    SimWorld.check(result.status, "session.objectOverlapsVolumeIncludingCarried");
    return result.out_overlaps != 0;
  }

  /** Updates a dynamic object's mass while preserving its current state. */
  @:allow(nativekit.sim.SimObject) private function setObjectMass(object:SimObject, mass:Float):Void {
    ensureLive();
    if (object.session != this || object.motion != MotionType.Dynamic || !Math.isFinite(mass)
      || mass <= 0.0) {
      throw "Object mass update needs this session's dynamic object and a positive finite mass";
    }
    SimWorld.check(NativeKitSim.nksim_session_set_object_mass(owner.borrow(), object.handle, mass),
      "session.setObjectMass");
  }

  /** Excludes contacts before the first tick, or during an explicit unhosted topology update. */
  public function excludeContactPair(first:nksim_body, second:nksim_body):Void {
    ensureLive();
    SimWorld.check(NativeKitSim.nksim_session_exclude_body_pair(owner.borrow(), first, second),
      "session.excludeContactPair");
  }

  /** Excludes a robot body from a session-owned object without exposing the object's body handle. */
  public function excludeObjectContactPair(body:nksim_body, object:SimObject):Void {
    ensureLive();
    if (object == null || object.session != this) throw "Contact exclusion needs this session's object";
    final found = NativeKitSim.nksim_session_get_object_body(owner.borrow(), object.handle);
    SimWorld.check(found.status, "session.objectBodyForContactExclusion");
    excludeContactPair(body, found.out_body);
  }

  /** Drive a dynamic object from a carrier body's frame on every tick. */
  public function holdObject(object:SimObject, carrier:nksim_body, ?offset:Transform3):Void {
    ensureLive();
    final local = offset ?? Transform3.identity();
    SimWorld.check(NativeKitSim.nksim_session_hold_object(owner.borrow(),
      object.handle,
      carrier,
      SimPoseNative.toNative(local)),
      "session.holdObject");
  }

  public function releaseObject(object:SimObject):Void {
    ensureLive();
    SimWorld.check(NativeKitSim.nksim_session_release_object(owner.borrow(), object.handle), "session.releaseObject");
  }

  /** Read this object's measured world pose, including while stopped. */
  public function objectPose(object:SimObject):Transform3 {
    ensureLive();
    if (object == null || object.session != this) throw "Pose observation needs this session's object";
    final found = NativeKitSim.nksim_session_get_object_body(owner.borrow(), object.handle);
    SimWorld.check(found.status, "session.objectPoseBody");
    return bodyPose(found.out_body);
  }

  /** Read a carrier's measured world pose from this shared world. */
  public function bodyPose(body:nksim_body):Transform3 {
    ensureLive();
    final pose = new nksim_pose();
    pose.set_struct_size(nksim_pose.byteSize());
    SimWorld.check(NativeKitSim.nksim_session_get_body_pose(owner.borrow(), body, pose).status, "session.bodyPose");
    return SimPoseNative.fromNative(pose);
  }

  /** Hold one session object from another's measured frame without exposing a body handle. */
  public function holdObjectFromObject(object:SimObject, carrier:SimObject, offset:Transform3):Void {
    ensureLive();
    if (object == null || carrier == null
      || object.session != this || carrier.session != this) {
      throw "Object hold needs two objects from this session";
    }
    final found = NativeKitSim.nksim_session_get_object_body(owner.borrow(), carrier.handle);
    SimWorld.check(found.status, "session.objectCarrierBody");
    holdObject(object, found.out_body, offset);
  }

  /** Retains a dynamic part relative to an explicitly identified environment object. */
  public function holdObjectOnObject(object:SimObject, carrier:SimObject, offset:Transform3):Void {
    ensureLive();
    if (object == null || carrier == null || object == carrier || object.session != this
      || carrier.session != this) {
      throw "Object holding needs two distinct objects from this session";
    }
    holdObject(object, objectBody(carrier), offset);
  }

  /** The physics body of this session's explicitly identified environment object. */
  public function objectBody(object:SimObject):nksim_body {
    ensureLive();
    if (object == null || object.session != this) throw "Object body needs this session's object";
    final found = NativeKitSim.nksim_session_get_object_body(owner.borrow(), object.handle);
    SimWorld.check(found.status, "session.objectBody");
    return found.out_body;
  }

  /** Initialises a free body's twist between ticks without changing its pose
      or reset frame. Velocities refer to the body origin, in world axes. */
  public function setObjectVelocity(object:SimObject, linear:Array<Float>, angular:Array<Float>):Void {
    ensureLive();
    if (isRunning() || object == null || object.session != this || object.motion != MotionType.Dynamic || linear == null
      || angular == null || linear.length != 3 || angular.length != 3
      || objectCarrier(object).rawValue != 0) {
      throw "Velocity changes need a stopped, free dynamic object and two three-vectors";
    }
    for (value in linear.concat(angular)) {
      if (!Math.isFinite(value)) throw "Object velocity must be finite";
    }
    var state = new nksim_body_state();
    state.set_struct_size(nksim_body_state.byteSize());
    final body = objectBody(object);
    final frame = capture();
    final read = NativeKitSim.nksim_frame_get_body_state(frame.nativeHandle(), body, state);
    frame.dispose();
    SimWorld.check(read.status, "session.velocityState");
    state = read.out_state;
    for (axis in 0...3) {
      state.set_linear_velocity(axis, linear[axis]);
      state.set_angular_velocity(axis, angular[axis]);
    }
    state.set_sleeping(0);
    SimWorld.check(NativeKitSim.nksim_session_set_body_states(owner.borrow(), [state]), "session.setObjectVelocity");
  }

  /**
   * Places a free dynamic object at the start of the next physics tick and clears its velocity.
   * Unlike teleport(), this is safe while the session is hosted and does not change the reset pose.
   */
  @:allow(nativekit.sim.SimObject) private function setObjectPoseForNextTick(object:SimObject, pose:Transform3):Void {
    ensureLive();
    if (object.session != this || object.motion
      != MotionType.Dynamic) {
      throw "Only this session's dynamic objects can be placed for the next tick";
    }
    // Releasing a free object reports INVALID_STATE; a held object stages its release before
    // the body-state write, so both commands take effect in order on the next physics tick.
    final releaseStatus = NativeKitSim.nksim_session_release_object(owner.borrow(), object.handle);
    if (releaseStatus != NativeKitSimConstants.NKSIM_ERROR_INVALID_STATE) {
      SimWorld.check(releaseStatus,
        "session.releaseObjectForPlacement");
    }
    final found = NativeKitSim.nksim_session_get_object_body(owner.borrow(), object.handle);
    SimWorld.check(found.status, "session.objectBody");
    final state = new nksim_body_state();
    state.set_struct_size(nksim_body_state.byteSize());
    state.set_body(found.out_body);
    state.set_position(0, pose.x);
    state.set_position(1, pose.y);
    state.set_position(2, pose.z);
    state.set_rotation(0, pose.qx);
    state.set_rotation(1, pose.qy);
    state.set_rotation(2, pose.qz);
    state.set_rotation(3, pose.qw);
    for (axis in 0...3) {
      state.set_linear_velocity(axis, 0.0);
      state.set_angular_velocity(axis, 0.0);
    }
    state.set_sleeping(0);
    SimWorld.check(NativeKitSim.nksim_session_set_body_states(owner.borrow(), [state]),
      "session.setObjectPoseForNextTick");
  }

  /**
   * Push a dynamic object for the next tick only: a world-frame force and torque at its centre of
   * mass, in newtons and newton-metres, on top of contacts and gravity. Repeat each tick to hold a load.
   */
  public function pushObject(object:SimObject, force:Array<Float>, torque:Array<Float>):Void {
    ensureLive();
    if (force == null || torque == null || force.length != 3
      || torque.length != 3) {
      throw "An object push needs a force and a torque of three components";
    }
    final found = NativeKitSim.nksim_session_get_object_body(owner.borrow(), object.handle);
    SimWorld.check(found.status, "session.objectBodyForPush");
    final push = new nksim_body_force();
    push.set_struct_size(nksim_body_force.byteSize());
    push.set_body(found.out_body);
    for (axis in 0...3) {
      push.set_force(axis, force[axis]);
      push.set_torque(axis, torque[axis]);
    }
    SimWorld.check(NativeKitSim.nksim_session_submit_forces(owner.borrow(), [push]), "session.pushObject");
  }

  /** Zero means the object is free. */
  public function objectCarrier(object:SimObject):nksim_body {
    ensureLive();
    final result = NativeKitSim.nksim_session_get_object_carrier(owner.borrow(), object.handle);
    SimWorld.check(result.status, "session.objectCarrier");
    return result.out_carrier;
  }

  /** Adds a group of kinematic parts, each starting at its pose. */
  public function createActor(shapes:Array<SimShape>, poses:Array<Transform3>):SimActor {
    ensureLive();
    if (shapes.length != poses.length) throw "Simulation actor needs one pose per shape";
    final parts:Array<nksim_actor_part> = [];
    for (index in 0...shapes.length) {
      final part = new nksim_actor_part();
      part.set_struct_size(nksim_actor_part.byteSize());
      part.set_shape(shapes[index].toNative());
      part.set_pose(SimPoseNative.toNative(poses[index]));
      parts.push(part);
    }
    final result = NativeKitSim.nksim_session_create_actor(owner.borrow(), parts);
    SimWorld.check(result.status, "session.createActor");
    return SimActor(this, result.out_actor, shapes.length);
  }

  /** Distance along a unit direction to the nearest object or actor, up to maxDistance. */
  public function raycast(origin:Transform3, dirX:Float, dirY:Float, dirZ:Float, maxDistance:Float):Float {
    ensureLive();
    final ray = new nksim_ray();
    ray.set_struct_size(nksim_ray.byteSize());
    ray.set_origin(0, origin.x);
    ray.set_origin(1, origin.y);
    ray.set_origin(2, origin.z);
    ray.set_direction(0, dirX);
    ray.set_direction(1, dirY);
    ray.set_direction(2, dirZ);
    ray.set_max_distance(maxDistance);
    final result = NativeKitSim.nksim_session_raycast(owner.borrow(), ray);
    SimWorld.check(result.status, "session.raycast");
    return result.out_distance;
  }

  /** Captures a consistent view of every body after the latest tick. */
  public function capture():SimFrame {
    ensureLive();
    final result = NativeKitSim.nksim_session_capture(owner.borrow());
    SimWorld.check(result.status, "session.capture");
    return SimFrame(result.out_frame);
  }

  /** Capture all world contacts, including workpiece/fixture pairs outside a robot's links. */
  public function contacts():Array<SimContact> {
    ensureLive();
    final frame = capture();
    defer frame.dispose();
    final count = NativeKitSim.nksim_frame_get_contact_count(frame.nativeHandle());
    SimWorld.check(count.status, "session.contactCount");
    final result:Array<SimContact> = [];
    for (i in 0...std.Int64.toInt(count.out_count)) {
      var value = new nksim_contact();
      value.set_struct_size(nksim_contact.byteSize());
      final fetched = NativeKitSim.nksim_frame_get_contact(frame.nativeHandle(), std.Int64.ofInt(i), value);
      SimWorld.check(fetched.status, "session.contact");
      value = fetched.out_contact;
      result.push(SimContact(bodyA: value.get_body_a().rawValue,
        bodyB: value.get_body_b().rawValue,
        distance: value.get_distance(),
        active: value.get_active() != 0,
        wrenchValid: value.get_wrench_valid() != 0,
        force: [for (axis in 0...3) value.get_force_on_body_a(axis)]));
    }
    return result;
  }

  public function dispose():Void {
    if (disposed) return;
    stepObservers.truncate(0);
    resetObservers.truncate(0);
    owner.close();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  function status():nksim_session_status {
    ensureLive();
    final value = statusScratch;
    value.set_struct_size(nksim_session_status.byteSize());
    SimWorld.check(NativeKitSim.nksim_session_get_status(owner.borrow(), value).status, "session.status");
    return value;
  }

  @:allow(nativekit.sim.SimObject, nativekit.sim.SimActor) function ensureLive():Void {
    if (disposed) throw "Simulation session has been disposed";
  }
}
