package nativekit.sim;

import NativeKitScene;
import NativeKitSim;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import spatialkit.Transform3;

/** Thin typed Haxeon façade over an explicitly stepped simulation world. */
class SimWorld implements std.Disposable {
  final owner:Ownednksim_world;
  final resources:Array<() -> Void> = [];
  var pendingJointTargets:Array<nksim_joint_target> = [];
  var disposed:Bool = false;

  /** Sets drive integration requirements before stepping. */
  public function configureIntegration(substeps:Int, integrator:Int):Void {
    check(NativeKitSim.nksim_world_configure_integration(nativeHandle(), substeps, integrator),
      "world.configureIntegration");
  }

  public function new(final scene:Scene, ?options:SimWorldOptions, ?nativeOwner:Ownednksim_world) {
    this.owner = if (nativeOwner != null) {
      nativeOwner;
    } else {
      final desc = makeDescription(scene, options);
      final result = NativeKitSim.nksim_world_create(desc);
      check(result.status, "world.create");
      // Successful core construction resolves to the diagnostic Test backend.
      try SimulationAcceptance.observe(SimulationFidelity.Test) catch (error:Exception) {
        result.out_world.close();
        throw error;
      }
      result.out_world;
    };
  }

  @:allow(nativekit.sim.MujocoSimWorld) static function makeDescription(scene:Scene,
      ?options:SimWorldOptions):nksim_world_desc {
    final desc = new nksim_world_desc();
    desc.set_struct_size(nksim_world_desc.byteSize());
    desc.set_scene(scene.nativeHandle());
    desc.set_fixed_timestep(options != null && options.timestep != null ? options.timestep : 0.001);
    desc.set_physics_substeps(options != null && options.physicsSubsteps != null ? options.physicsSubsteps : 1);
    final gravity = options != null && options.gravity != null ? options.gravity : [0.0, 0.0, -9.81];
    if (gravity.length != 3) throw "Simulation gravity must contain three values";
    for (index in 0...3) desc.set_gravity(index, gravity[index]);
    if (options != null) {
      if (options.fidelity != null) desc.set_fidelity(options.fidelity);
      if (options.integrator != null) desc.set_integrator(options.integrator);
      if (options.frictionCone != null) desc.set_friction_cone(options.frictionCone);
      if (options.solverIterations != null) desc.set_solver_iterations(options.solverIterations);
      if (options.lineSearchIterations != null) desc.set_line_search_iterations(options.lineSearchIterations);
      if (options.frictionImpedanceRatio != null) desc.set_friction_impedance_ratio(options.frictionImpedanceRatio);
      if (options.noslipIterations != null) desc.set_noslip_iterations(options.noslipIterations);
      if (options.solverTolerance != null) desc.set_solver_tolerance(options.solverTolerance);
      if (options.arenaMemoryBytes != null) {
        if (options.arenaMemoryBytes < 0) throw "Simulation arena memory must be nonnegative";
        desc.set_arena_memory_bytes(std.Int64.ofInt(options.arenaMemoryBytes));
      }
    }
    return desc;
  }

  @:allow(nativekit.sim.MujocoSimWorld) static function fromNativeOwner(scene:Scene,
      owner:Ownednksim_world):SimWorld return SimWorld(scene,
    null,
    owner);

  @:allow(nativekit.sim.MujocoSimWorld,
    nativekit.sim.SimSession, nativekit.sim.SimObject, nativekit.sim.SimActor, nativekit.sim.SimFrame,
    nativekit.sim.Body, nativekit.sim.Joint, nativekit.sim.SimFixedJoint,
    nativekit.sim.SimSnapshot) static function check(status:Int, operation:String):Void {
    if (status != NativeKitSimConstants.NKSIM_OK) throw '$operation failed with NativeKit simulation status $status';
  }

  public function nativeHandle():nksim_world {
    ensureLive();
    return owner.borrow();
  }

  public function createShapeBox(x:Float, y:Float, z:Float):Shape {
    ensureLive();
    final desc = new nksim_shape_desc();
    desc.set_struct_size(nksim_shape_desc.byteSize());
    desc.set_type(NativeKitSimConstants.NKSIM_SHAPE_BOX);
    desc.set_parameters(0, x);
    desc.set_parameters(1, y);
    desc.set_parameters(2, z);
    final result = NativeKitSim.nksim_shape_create(owner.borrow(), desc);
    check(result.status, "world.createShapeBox");
    final shape = Shape(this, result.out_shape);
    resources.push(shape.dispose);
    return shape;
  }

  public function createShapeSphere(radius:Float):Shape {
    ensureLive();
    final result = NativeKitSim.nksim_shape_create_sphere(owner.borrow(), radius);
    check(result.status, "world.createShapeSphere");
    final shape = Shape(this, result.out_shape);
    resources.push(shape.dispose);
    return shape;
  }

  public function createShapeCapsule(radius:Float, height:Float):Shape {
    ensureLive();
    final result = NativeKitSim.nksim_shape_create_capsule(owner.borrow(), radius, height);
    check(result.status, "world.createShapeCapsule");
    final shape = Shape(this, result.out_shape);
    resources.push(shape.dispose);
    return shape;
  }

  /** Creates a plane in the shape's local frame. */
  public function createShapePlane(normalX:Float, normalY:Float, normalZ:Float, offset:Float):Shape {
    ensureLive();
    final desc = new nksim_shape_desc();
    desc.set_struct_size(nksim_shape_desc.byteSize());
    desc.set_type(NativeKitSimConstants.NKSIM_SHAPE_PLANE);
    desc.set_parameters(0, normalX);
    desc.set_parameters(1, normalY);
    desc.set_parameters(2, normalZ);
    desc.set_parameters(3, offset);
    final result = NativeKitSim.nksim_shape_create(owner.borrow(), desc);
    check(result.status, "world.createShapePlane");
    final shape = Shape(this, result.out_shape);
    resources.push(shape.dispose);
    return shape;
  }

  /** Stages body and joint additions before the first world step. */
  public function beginTopologyUpdate():Void {
    ensureLive();
    check(NativeKitSim.nksim_world_begin_topology_update(owner.borrow()), "world.beginTopologyUpdate");
  }

  /** Commits a staged topology update with one backend rebuild. */
  public function endTopologyUpdate():Void {
    ensureLive();
    check(NativeKitSim.nksim_world_end_topology_update(owner.borrow()), "world.endTopologyUpdate");
  }

  /** Restores body state and the fixed-step clock to their initial values. */
  public function reset():Void {
    ensureLive();
    pendingJointTargets = [];
    check(NativeKitSim.nksim_world_reset(owner.borrow()), "world.reset");
  }

  public function createBody(node:NodeId, motion:MotionType, mass:Float, ?shape:Shape):Body {
    return createBodyWithOptions(node, motion, mass, shape, null);
  }

  public function createBodyWithOptions(node:NodeId, motion:MotionType, mass:Float, ?shape:Shape,
      ?options:SimBodyOptions):Body {
    ensureLive();
    final desc = new nksim_body_desc();
    desc.set_struct_size(nksim_body_desc.byteSize());
    final nodeValue = new nkscene_node_id();
    nodeValue.set_value(node.stableValue());
    desc.set_node(nodeValue);
    desc.set_motion_type(motion);
    desc.set_mass(mass);
    var shapeValue = new nksim_shape();
    if (shape != null) shapeValue = shape.nativeHandle();
    desc.set_shape(shapeValue);
    desc.set_collision_layer(options != null && options.collisionLayer != null ? options.collisionLayer : 1);
    desc.set_collision_mask(options != null && options.collisionMask != null ? options.collisionMask : 1);
    if (options != null && options.restContactGroup != null) {
      if (options.restContactGroup < 0) throw "Simulation restContactGroup must be nonnegative";
      desc.set_rest_contact_group(std.Int64.ofInt(options.restContactGroup));
    }
    if (options != null && options.inertial != null) options.inertial.writeBodyNative(desc);
    final result = NativeKitSim.nksim_body_create(owner.borrow(), desc);
    check(result.status, "world.createBody");
    final body = Body(this, result.out_body);
    resources.push(body.dispose);
    return body;
  }

  /** Joint frames in the two bodies' local rest coordinates must describe
   * the same world pivot. The hinge/slide axis is body A's local +Z. */
  public function createJoint(type:JointType, bodyA:Body, bodyB:Body, frameA:Transform3, frameB:Transform3):Joint {
    return createJointWithOptions(type, bodyA, bodyB, frameA, frameB, null);
  }

  /** Creates a joint with explicit local frames, axis in body A's frame, SI limits, and drive parameters. */
  public function createJointWithOptions(type:JointType, bodyA:Body, bodyB:Body, frameA:Transform3, frameB:Transform3,
      ?options:SimJointOptions):Joint {
    ensureLive();
    if (frameA == null || frameB == null) throw "Joint creation requires both local rest frames";
    final desc = new nksim_joint_desc();
    desc.set_struct_size(nksim_joint_desc.byteSize());
    desc.set_type(type);
    desc.set_body_a(bodyA.nativeHandle());
    desc.set_body_b(bodyB.nativeHandle());
    final a = SimPoseNative.toNative(frameA);
    final b = SimPoseNative.toNative(frameB);
    for (index in 0...3) {
      desc.set_anchor_a(index, a.get_position(index));
      desc.set_anchor_b(index, b.get_position(index));
    }
    for (index in 0...4) {
      desc.set_rotation_a(index, a.get_rotation(index));
      desc.set_rotation_b(index, b.get_rotation(index));
    }
    final axis = options != null && options.axisA != null ? options.axisA : [0.0, 0.0, 1.0];
    if (axis.length != 3) throw "Joint axisA requires three components";
    final axisLen = Math.sqrt(axis[0] * axis[0] + axis[1] * axis[1] + axis[2] * axis[2]);
    if (!Math.isFinite(axisLen) || axisLen <= 1e-12) throw "Joint axisA must be a finite nonzero vector";
    desc.set_axis_a(0, axis[0] / axisLen);
    desc.set_axis_a(1, axis[1] / axisLen);
    desc.set_axis_a(2, axis[2] / axisLen);
    if (options != null) {
      final lower = options.lowerLimit;
      final upper = options.upperLimit;
      if (lower != null && upper != null) {
        desc.set_lower_limit(lower);
        desc.set_upper_limit(upper);
      }
      final maxForce = options.maxForce;
      if (maxForce != null) desc.set_max_force(maxForce);
      final armature = options.armature;
      if (armature != null) desc.set_armature(armature);
      final damping = options.damping;
      if (damping != null) desc.set_damping(damping);
      final frictionLoss = options.frictionLoss;
      if (frictionLoss != null) desc.set_friction_loss(frictionLoss);
    }
    final result = NativeKitSim.nksim_joint_create(owner.borrow(), desc);
    check(result.status, "world.createJoint");
    final joint = Joint(this, result.out_joint);
    resources.push(joint.dispose);
    return joint;
  }

  /**
   * Couples `follower` linearly to `leader` in SI joint coordinates:
   * `follower = Σ (ratio_i * leader_i + offset_i)`.
   */
  public function coupleJoint(leader:Joint, follower:Joint, ratio:Float, offset:Float = 0.0,
      stiffness:Float = 0.0, dampingRatio:Float = 0.0):Void {
    ensureLive();
    final desc = nksim_joint_coupling_desc();
    desc.set_struct_size(nksim_joint_coupling_desc.byteSize());
    desc.set_leader(leader.nativeHandle());
    desc.set_follower(follower.nativeHandle());
    desc.set_ratio(ratio);
    desc.set_offset(offset);
    desc.set_stiffness(stiffness);
    desc.set_damping_ratio(dampingRatio);
    check(NativeKitSim.nksim_joint_couple(owner.borrow(), desc), "world.coupleJoint");
  }

  public function step():StepResult {
    ensureLive();
    if (pendingJointTargets.length > 0) {
      final targetStatus = NativeKitSim.nksim_world_set_joint_targets(owner.borrow(), pendingJointTargets);
      check(targetStatus, "world.setJointTargets");
      pendingJointTargets = [];
    }
    final value = new nksim_step_result();
    value.set_struct_size(nksim_step_result.byteSize());
    final result = NativeKitSim.nksim_world_step(owner.borrow(), value);
    check(result.status, "world.step");
    return StepResult(value);
  }

  public function snapshot():SimSnapshot {
    ensureLive();
    final result = NativeKitSim.nksim_world_snapshot(owner.borrow());
    check(result.status, "world.snapshot");
    return SimSnapshot(result.out_snapshot);
  }

  public function dispose():Void {
    if (disposed) return;
    for (index in 0...resources.length) resources[resources.length - index - 1]();
    owner.close();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  @:allow(nativekit.sim.Body, nativekit.sim.Joint, nativekit.sim.Shape,
    nativekit.sim.SimSnapshot) function ensureLive():Void {
    if (disposed) throw "Simulation world has been disposed";
  }

  @:allow(nativekit.sim.Joint) function stageJointTarget(joint:Joint, mode:JointTargetMode, target:Float,
      maxForce:Float):Void {
    ensureLive();
    final value = new nksim_joint_target();
    value.set_struct_size(nksim_joint_target.byteSize());
    value.set_joint(joint.nativeHandle());
    value.set_mode(mode);
    value.set_target(target);
    value.set_max_force(maxForce);
    pendingJointTargets.push(value);
  }
}
