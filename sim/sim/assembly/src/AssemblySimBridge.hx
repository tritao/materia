package materia.sim.assembly;

import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.sim.assembly.AssemblySimModel.AssemblyBackend;
import materia.sim.assembly.AssemblySimModel.AssemblyCollisionMode;
import materia.sim.assembly.AssemblySimModel.AssemblyJointKind;
import materia.sim.assembly.AssemblySimModel.AssemblyJointSpec;
import materia.sim.assembly.AssemblySimModel.AssemblyProxyBox;
import materia.sim.assembly.AssemblySimModel.AssemblySimOptions;
import materia.spatial.Transform3;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import nativekit.scene.Transform;
import nativekit.sim.Body;
import nativekit.sim.BodyState;
import nativekit.sim.Joint;
import nativekit.sim.JointState;
import nativekit.sim.JointType;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.Shape;
import nativekit.sim.SimBodyOptions;
import nativekit.sim.SimInertialProperties;
import nativekit.sim.SimJointOptions;
import nativekit.sim.SimWorld;
import nativekit.sim.SimWorldOptions;
import std.units.Angle;
import std.units.AngularVelocity;
import std.units.Length;
import std.units.Speed;
import std.units.Time;

private typedef AssemblySimHandles = {
  nodesByBodyId:Map<String, NodeId>,
  bodiesById:Map<String, Body>,
  jointsById:Map<String, Joint>,
  specsByJointId:Map<String, AssemblyJointSpec>,
  coupledDrivenIds:Map<String, Bool>,
  shapes:Array<Shape>
}

/**
 * Live SimKit / MuJoCo simulation bridge built directly from an `EvaluatedAssembly` or `AssemblySimModel`.
 *
 * Owns its `Scene`, `SimWorld` (Core or MuJoCo backend), rigid bodies, shapes, and kinematic joints;
 * supports commanding joints in SI or assembly authoring units, stepping headless physics, and querying
 * live body poses and joint states.
 */
class AssemblySimBridge implements std.Disposable {
  final nodesByBodyId:Map<String, NodeId>;
  // `world` disposes of the bodies, joints and shapes it made.
  @:borrowed final bodiesById:Map<String, Body>;
  @:borrowed final jointsById:Map<String, Joint>;
  final specsByJointId:Map<String, AssemblyJointSpec>;
  final coupledDrivenIds:Map<String, Bool>;
  @:borrowed final shapes:Array<Shape>;

  var totalSteps:Int = 0;
  var simTimeSec:Float = 0.0;
  var disposed:Bool = false;

  private function new(public final model:AssemblySimModel, public final backend:AssemblyBackend, final scene:Scene,
      final world:SimWorld, handles:AssemblySimHandles, final worldTimestepSec:Float) {
    nodesByBodyId = handles.nodesByBodyId;
    bodiesById = handles.bodiesById;
    jointsById = handles.jointsById;
    specsByJointId = handles.specsByJointId;
    coupledDrivenIds = handles.coupledDrivenIds;
    shapes = handles.shapes;
  }

  /** Compiles an `EvaluatedAssembly` and instantiates a live headless SimKit / MuJoCo simulation. */
  public static function fromEvaluated(assembly:EvaluatedAssembly, ?registry:ComponentRegistry,
      ?backend:AssemblyBackend, ?options:AssemblySimOptions,
      ?worldOptions:SimWorldOptions,
      ?compiledBoundsByOccId:Map<String, AssemblyProxyBox>):Result<AssemblySimBridge, String> {
    final compiled = try AssemblyArticulationCompiler.compile(assembly, registry, options, compiledBoundsByOccId);
    return fromModel(compiled, backend, options, worldOptions);
  }

  /** Instantiates a live headless SimKit / MuJoCo simulation from a pre-compiled `AssemblySimModel`. */
  public static function fromModel(model:AssemblySimModel, ?backend:AssemblyBackend, ?options:AssemblySimOptions,
      ?worldOptions:SimWorldOptions):Result<AssemblySimBridge, String> {
    final chosenBackend = backend ?? AssemblyBackend.Mujoco;
    final collisionMode = options?.collisionMode ?? AssemblyCollisionMode.NoSelfCollision;
    final effectiveWorldOpts:SimWorldOptions = worldOptions ?? {
      timestep: 0.005,
      physicsSubsteps: 2,
      gravity: [0.0, 0.0, -9.81]
    };

    var scene:Null<Scene> = null;
    var world:Null<SimWorld> = null;
    try {
      final liveScene = Scene.create();
      scene = liveScene;
      final nodesByBodyId = Map<String, NodeId>();
      final tx = liveScene.beginTransaction();
      defer tx.dispose();
      for (bodySpec in model.bodies) {
        final node = tx.createNode();
        tx.setTransform(node, Transform.fromRigidTransform(bodySpec.restWorldPose));
        nodesByBodyId.set(bodySpec.id, node);
      }
      final initChanges = tx.commitWithChanges();
      initChanges.dispose();

      final liveWorld:SimWorld = switch chosenBackend {
        case Core: SimWorld(liveScene, effectiveWorldOpts);
        case Mujoco: MujocoSimWorld.create(liveScene, effectiveWorldOpts).asSimWorld();
      };
      world = liveWorld;

      final bodiesById = Map<String, Body>();
      final jointsById = Map<String, Joint>();
      final specsByJointId = Map<String, AssemblyJointSpec>();
      final shapes:Array<Shape> = [];

      final layer = switch collisionMode {
        case NoSelfCollision: 2;
        case RestFiltered: 1;
        case Disabled: 0;
      };
      final mask = switch collisionMode {
        case NoSelfCollision, RestFiltered: 1;
        case Disabled: 0;
      };
      final restGroup:Null<Int> = collisionMode == RestFiltered ? 1 : null;

      liveWorld.beginTopologyUpdate();
      for (bodySpec in model.bodies) {
        final node = nodesByBodyId.get(bodySpec.id);
        if (node == null) throw 'Missing scene node for body "${bodySpec.id}"';
        var shape:Null<Shape> = null;
        if (bodySpec.proxyBox != null) {
          final box = bodySpec.proxyBox;
          shape = liveWorld.createShapeBox(box.halfX, box.halfY, box.halfZ);
          shapes.push(shape);
        }
        final inertial:Null<SimInertialProperties> = bodySpec.motionType == MotionType.Dynamic
          ? SimInertialProperties([for (v in bodySpec.centerOfMassM) v],
          [for (v in bodySpec.inertiaTensorKgM2) v])
          : null;
        final bodyOpts:SimBodyOptions = {
          collisionLayer: layer,
          collisionMask: mask,
          restContactGroup: restGroup,
          inertial: inertial
        };
        final body = liveWorld.createBodyWithOptions(node, bodySpec.motionType, bodySpec.massKg, shape, bodyOpts);
        bodiesById.set(bodySpec.id, body);
      }

      for (jointSpec in model.joints) {
        final bodyA = bodiesById.get(jointSpec.parentBodyId);
        final bodyB = bodiesById.get(jointSpec.childBodyId);
        if (bodyA == null || bodyB == null)
          throw 'Joint "${jointSpec.id}" references missing body (${jointSpec.parentBodyId} -> ${jointSpec.childBodyId})';

        final simType:JointType = switch jointSpec.kind {
          case Fixed: JointType.Fixed;
          case Revolute, Continuous: JointType.Revolute;
          case Prismatic: JointType.Prismatic;
        };
        final jointOpts:SimJointOptions = {
          axisA: [for (v in jointSpec.axisInParent) v],
          lowerLimit: jointSpec.limited ? jointSpec.lowerLimitSi : null,
          upperLimit: jointSpec.limited ? jointSpec.upperLimitSi : null,
          maxForce: jointSpec.maxForceSi,
          damping: jointSpec.dampingSi,
          armature: jointSpec.armatureSi
        };
        final joint = liveWorld.createJointWithOptions(simType, bodyA, bodyB, jointSpec.frameA, jointSpec.frameB,
          jointOpts);
        jointsById.set(jointSpec.id, joint);
        specsByJointId.set(jointSpec.id, jointSpec);
      }

      final coupledDrivenIds = Map<String, Bool>();
      for (coupling in model.couplings) {
        final follower = jointsById.get(coupling.drivenJointId);
        if (follower == null) continue;
        coupledDrivenIds.set(coupling.drivenJointId, true);
        for (i in 0...coupling.terms.length) {
          final term = coupling.terms[i];
          final leader = jointsById.get(term.driverJointId);
          if (leader == null) continue;
          liveWorld.coupleJoint(leader, follower, term.ratioSi, i == 0 ? coupling.offsetSi : 0.0);
        }
      }
      liveWorld.endTopologyUpdate();

      // Seed initial joint coordinates and hold targets on independent actuated joints.
      for (jointSpec in model.actuatedJoints) {
        final joint = jointsById.get(jointSpec.id);
        if (joint == null) continue;
        if (jointSpec.initialValueSi != 0.0) {
          joint.setState(jointSpec.initialValueSi, 0.0);
        }
        if (!coupledDrivenIds.exists(jointSpec.id)) {
          joint.setTargetPosition(jointSpec.initialValueSi, jointSpec.maxForceSi);
        }
      }

      final timestepSec = (effectiveWorldOpts.timestep != null && Math.isFinite(effectiveWorldOpts.timestep)
        && effectiveWorldOpts.timestep > 0.0) ? effectiveWorldOpts.timestep : 0.005;
      return Ok(AssemblySimBridge(model, chosenBackend, liveScene, liveWorld, {
        nodesByBodyId: nodesByBodyId,
        bodiesById: bodiesById,
        jointsById: jointsById,
        specsByJointId: specsByJointId,
        coupledDrivenIds: coupledDrivenIds,
        shapes: shapes
      }, timestepSec));
    } catch (error:Exception) {
      if (world != null && !world.isDisposed()) world.dispose();
      if (scene != null && !scene.isDisposed()) scene.dispose();
      return Err('Failed to initialize SimKit assembly bridge for "${model.assemblyName}": ${error.message}');
    }
  }

  /** Returns all compiled body IDs in topological order. */
  public function bodyIds():Array<String> return [for (b in model.bodies) b.id];

  /** Returns all actuated (non-fixed) joint IDs. */
  public function actuatedJointIds():Array<String> return [for (j in model.actuatedJoints) j.id];

  /** Stages a position target in SI (radians for revolute/continuous, metres for prismatic). */
  public function setJointTarget(jointId:String, targetSi:Float, ?maxForceSi:Float):Void {
    ensureLive();
    final resolved = resolveActuatedJoint(jointId);
    resolved.joint.setTargetPosition(targetSi, maxForceSi ?? resolved.spec.maxForceSi);
  }

  /**
   * Stages a typed angular target (`Angle`) for a revolute or continuous joint.
   * Rejects prismatic, fixed, or unknown joints without throwing.
   */
  public function setJointTargetAngle(jointId:String, target:Angle, ?maxForceSi:Float):Result<Void, String> {
    if (!target.isFinite()) return Err('Joint "$jointId" angular target must be finite');
    final resolved = try resolveAngularJoint(jointId);
    resolved.joint.setTargetPosition(target.toRad(), maxForceSi ?? resolved.spec.maxForceSi);
    return Ok();
  }

  /**
   * Stages a typed linear travel target (`Length`) for a prismatic joint.
   * Rejects revolute, continuous, fixed, or unknown joints without throwing.
   */
  public function setJointTargetLength(jointId:String, target:Length, ?maxForceSi:Float):Result<Void, String> {
    if (!target.isFinite()) return Err('Joint "$jointId" linear target must be finite');
    final resolved = try resolveLinearJoint(jointId);
    resolved.joint.setTargetPosition(target.toM(), maxForceSi ?? resolved.spec.maxForceSi);
    return Ok();
  }

  /** Stages a position target in assembly authoring units (degrees or millimetres). */
  public function setJointTargetAuthoring(jointId:String, targetAuthoring:Float, ?maxForceSi:Float):Void {
    ensureLive();
    final resolved = resolveActuatedJoint(jointId);
    resolved.joint.setTargetPosition(resolved.spec.authoringToSi(targetAuthoring),
      maxForceSi ?? resolved.spec.maxForceSi);
  }

  /** Stages multiple joint position targets in SI (rad or m). */
  public function setJointTargets(targetsSi:Map<String, Float>):Void {
    ensureLive();
    for (id => val in targetsSi) setJointTarget(id, val);
  }

  /** Stages multiple joint position targets in assembly authoring units (deg or mm). */
  public function setJointTargetsAuthoring(targetsAuthoring:Map<String, Float>):Void {
    ensureLive();
    for (id => val in targetsAuthoring) setJointTargetAuthoring(id, val);
  }

  /** Directly places an actuated joint at `positionSi` and `velocitySi`, immediately updating downstream body poses. */
  public function setJointState(jointId:String, positionSi:Float, velocitySi:Float = 0.0):Void {
    ensureLive();
    final resolved = resolveActuatedJoint(jointId);
    resolved.joint.setState(positionSi, velocitySi);
  }

  /** Directly places an angular (revolute/continuous) joint at `position`, immediately updating downstream body poses. */
  public function setJointStateAngle(jointId:String, position:Angle,
      velocityRadPerSec:Float = 0.0):Result<Void, String> {
    if (!position.isFinite() || !Math.isFinite(velocityRadPerSec))
      return Err('Joint "$jointId" angular state must be finite');
    final resolved = try resolveAngularJoint(jointId);
    resolved.joint.setState(position.toRad(), velocityRadPerSec);
    return Ok();
  }

  /** Directly places a prismatic joint at `position`, immediately updating downstream body poses. */
  public function setJointStateLength(jointId:String, position:Length,
      velocityMPerSec:Float = 0.0):Result<Void, String> {
    if (!position.isFinite() || !Math.isFinite(velocityMPerSec))
      return Err('Joint "$jointId" linear state must be finite');
    final resolved = try resolveLinearJoint(jointId);
    resolved.joint.setState(position.toM(), velocityMPerSec);
    return Ok();
  }

  /** Stages a typed angular velocity target (`AngularVelocity`) for a revolute or continuous joint. */
  public function setJointAngularVelocity(jointId:String, velocity:AngularVelocity,
      ?maxForceSi:Float):Result<Void, String> {
    if (!velocity.isFinite()) return Err('Joint "$jointId" angular velocity target must be finite');
    final resolved = try resolveAngularJoint(jointId);
    resolved.joint.setTargetVelocity(velocity.toRadPerSec(), maxForceSi ?? resolved.spec.maxForceSi);
    return Ok();
  }

  /** Stages a typed linear velocity target (`Speed`) for a prismatic joint. */
  public function setJointLinearVelocity(jointId:String, velocity:Speed,
      ?maxForceSi:Float):Result<Void, String> {
    if (!velocity.isFinite()) return Err('Joint "$jointId" linear velocity target must be finite');
    final resolved = try resolveLinearJoint(jointId);
    resolved.joint.setTargetVelocity(velocity.toMps(), maxForceSi ?? resolved.spec.maxForceSi);
    return Ok();
  }

  /** Directly places an actuated joint in authoring units (deg or mm), immediately updating downstream body poses. */
  public function setJointStateAuthoring(jointId:String, positionAuthoring:Float,
      velocityAuthoring:Float = 0.0):Void {
    ensureLive();
    final resolved = resolveActuatedJoint(jointId);
    resolved.joint.setState(resolved.spec.authoringToSi(positionAuthoring),
      resolved.spec.authoringToSi(velocityAuthoring));
  }

  /** Stages a velocity target in SI (rad/s or m/s). */
  public function setJointVelocity(jointId:String, velocitySi:Float, ?maxForceSi:Float):Void {
    ensureLive();
    final resolved = resolveActuatedJoint(jointId);
    resolved.joint.setTargetVelocity(velocitySi, maxForceSi ?? resolved.spec.maxForceSi);
  }

  /** Stages an effort (torque/force) target in SI (N m or N). */
  public function setJointEffort(jointId:String, effortSi:Float, ?maxForceSi:Float):Void {
    ensureLive();
    final resolved = resolveActuatedJoint(jointId);
    resolved.joint.setTargetEffort(effortSi, maxForceSi ?? resolved.spec.maxForceSi);
  }

  /** Advances the simulation by `steps` fixed ticks, disposing intermediate scene change sets cleanly. */
  public function step(steps:Int = 1):Void {
    ensureLive();
    if (steps < 0) throw "Step count must be nonnegative";
    for (_ in 0...steps) {
      final res = world.step();
      simTimeSec = res.simulationTime;
      totalSteps++;
      res.sceneChanges.dispose();
    }
  }

  /**
   * Advances the simulation by at least `dt` simulated time using the world's fixed timestep
   * (or at least `substeps` fixed ticks when `dt > 0s`).
   */
  public function stepDuration(dt:Time, substeps:Int = 1):Void {
    ensureLive();
    final sec = dt.toS();
    if (!Math.isFinite(sec) || sec < 0.0) throw "Simulation step duration must be finite and non-negative";
    if (substeps < 1) throw "Simulation step substeps must be at least 1";
    if (sec == 0.0) return;
    final byTime = Math.ceil(sec / worldTimestepSec - 1e-12);
    final ticks = byTime > substeps ? byTime : substeps;
    step(ticks);
  }

  /**
   * Commands an angular joint to `target` and steps up to `maxSteps` iterations until settled within `tol`
   * (default `0.5deg`). Returns the settled `Angle`, or `Err` on kind mismatch, invalid input, or timeout.
   */
  public function driveToJointAngle(jointId:String, target:Angle, maxSteps:Int = 400, ?dt:Time,
      ?tol:Angle):Result<Angle, String> {
    if (maxSteps < 0) return Err('maxSteps must be non-negative (got $maxSteps)');
    if (!target.isFinite()) return Err('Joint "$jointId" angular target must be finite');
    final effectiveTol = tol ?? 0.5deg;
    if (!effectiveTol.isFinite() || effectiveTol.toRad() <= 0.0)
      return Err('Joint "$jointId" angular tolerance must be finite and positive');
    if (dt != null && (!dt.isFinite() || dt.toS() <= 0.0))
      return Err('Step duration dt must be finite and positive');
    final resolved = try resolveAngularJoint(jointId);
    resolved.joint.setTargetPosition(target.toRad(), resolved.spec.maxForceSi);
    final tolRad = effectiveTol.toRad();
    var lastPos = Angle.rad(resolved.joint.state().position);
    for (_ in 0...maxSteps) {
      if (dt != null) stepDuration(dt);
      else step(1);
      final st = resolved.joint.state();
      lastPos = Angle.rad(st.position);
      if ((lastPos - target).abs().toRad() <= tolRad && Math.abs(st.velocity) <= tolRad * 10.0) {
        return Ok(lastPos);
      }
    }
    return Err('Joint "${resolved.spec.id}" did not converge to ${target.toDeg()}deg within $maxSteps steps (last=${lastPos.toDeg()}deg)');
  }

  /**
   * Commands a prismatic joint to `target` and steps up to `maxSteps` iterations until settled within `tol`
   * (default `1mm`). Returns the settled `Length`, or `Err` on kind mismatch, invalid input, or timeout.
   */
  public function driveToJointLength(jointId:String, target:Length, maxSteps:Int = 400, ?dt:Time,
      ?tol:Length):Result<Length, String> {
    if (maxSteps < 0) return Err('maxSteps must be non-negative (got $maxSteps)');
    if (!target.isFinite()) return Err('Joint "$jointId" linear target must be finite');
    final effectiveTol = tol ?? 1mm;
    if (!effectiveTol.isFinite() || effectiveTol.toM() <= 0.0)
      return Err('Joint "$jointId" linear tolerance must be finite and positive');
    if (dt != null && (!dt.isFinite() || dt.toS() <= 0.0))
      return Err('Step duration dt must be finite and positive');
    final resolved = try resolveLinearJoint(jointId);
    resolved.joint.setTargetPosition(target.toM(), resolved.spec.maxForceSi);
    final tolM = effectiveTol.toM();
    var lastPos = Length.m(resolved.joint.state().position);
    for (_ in 0...maxSteps) {
      if (dt != null) stepDuration(dt);
      else step(1);
      final st = resolved.joint.state();
      lastPos = Length.m(st.position);
      if ((lastPos - target).abs().toM() <= tolM && Math.abs(st.velocity) <= tolM * 10.0) {
        return Ok(lastPos);
      }
    }
    return Err('Joint "${resolved.spec.id}" did not converge to ${target.toMm()}mm within $maxSteps steps (last=${lastPos.toMm()}mm)');
  }

  /**
   * Commands `targetsAuthoring` (deg / mm) and steps up to `maxSteps` until every commanded joint
   * settles within `toleranceSi` (rad / m) and low velocity. Returns `true` if converged.
   */
  public function driveToTargetsAuthoring(targetsAuthoring:Map<String, Float>, maxSteps:Int = 300,
      toleranceSi:Float = 1e-3):Bool {
    ensureLive();
    final targetsSi = Map<String, Float>();
    for (key => val in targetsAuthoring) {
      final resolved = resolveActuatedJoint(key);
      final targetSi = resolved.spec.authoringToSi(val);
      resolved.joint.setTargetPosition(targetSi, resolved.spec.maxForceSi);
      targetsSi.set(resolved.spec.id, targetSi);
    }
    for (_ in 0...maxSteps) {
      step(1);
      var settled = true;
      for (jointId => targetSi in targetsSi) {
        final st = jointState(jointId);
        if (Math.abs(st.position - targetSi) > toleranceSi || Math.abs(st.velocity) > toleranceSi * 10.0) {
          settled = false;
          break;
        }
      }
      if (settled) return true;
    }
    return false;
  }

  /** Reads the live SI state (position, velocity, effort) of an actuated joint. */
  public function jointState(jointId:String):JointState {
    ensureLive();
    return resolveActuatedJoint(jointId).joint.state();
  }

  /** Reads the live angular position (`Angle`) of a revolute or continuous joint. */
  public function jointAngle(jointId:String):Result<Angle, String> {
    final resolved = try resolveAngularJoint(jointId);
    return Ok(Angle.rad(resolved.joint.state().position));
  }

  /** Reads the live linear position (`Length`) of a prismatic joint. */
  public function jointLength(jointId:String):Result<Length, String> {
    final resolved = try resolveLinearJoint(jointId);
    return Ok(Length.m(resolved.joint.state().position));
  }

  /** Reads the live position of an actuated joint in assembly authoring units (deg or mm). */
  public function jointPositionAuthoring(jointId:String):Float {
    ensureLive();
    final resolved = resolveActuatedJoint(jointId);
    return resolved.spec.siToAuthoring(resolved.joint.state().position);
  }

  /** Reads the full live physics state of body `bodyId`. */
  public function bodyState(bodyId:String):BodyState {
    ensureLive();
    final body = bodiesById.get(bodyId);
    if (body == null) throw 'Unknown simulation body "$bodyId"';
    return body.state();
  }

  /** Reads the live world pose of body `bodyId` in SI metres + xyzw unit quaternion. */
  public function bodyPose(bodyId:String):Transform3 return bodyState(bodyId).pose;

  /** Reads the live world pose of body `bodyId` converted to millimetre `BlueprintPose` for direct comparison with `EvaluatedAssembly`. */
  public function bodyPoseMm(bodyId:String):BlueprintPose {
    return AssemblyPoseMath.transform3ToBlueprintPose(bodyPose(bodyId));
  }

  /** Snapshot of all compiled bodies' live world poses in SI metres. */
  public function allBodyPoses():Map<String, Transform3> {
    ensureLive();
    final out = Map<String, Transform3>();
    for (b in model.bodies) out.set(b.id, bodyPose(b.id));
    return out;
  }

  public function simulationTime():Float return simTimeSec;

  /** Elapsed simulation time as a typed `Time` quantity. */
  public function simulationTimeQuantity():Time return Time.s(simTimeSec);

  /** Fixed world timestep as a typed `Time` quantity. */
  public function timestep():Time return Time.s(worldTimestepSec);

  public function stepCount():Int return totalSteps;

  /** Resets the simulation world to initial poses and re-applies initial joint states & hold targets. */
  public function reset():Void {
    ensureLive();
    world.reset();
    totalSteps = 0;
    simTimeSec = 0.0;
    for (jointSpec in model.actuatedJoints) {
      final joint = jointsById.get(jointSpec.id);
      if (joint == null) continue;
      if (jointSpec.initialValueSi != 0.0) joint.setState(jointSpec.initialValueSi, 0.0);
      if (!coupledDrivenIds.exists(jointSpec.id)) {
        joint.setTargetPosition(jointSpec.initialValueSi, jointSpec.maxForceSi);
      }
    }
  }

  /** Returns `true` iff every body pose/velocity and every actuated joint state is finite (no NaN/Inf). */
  public function isFinite():Bool {
    ensureLive();
    for (b in model.bodies) {
      final st = bodyState(b.id);
      final p = st.pose;
      if (!Math.isFinite(p.x) || !Math.isFinite(p.y) || !Math.isFinite(p.z) || !Math.isFinite(p.qx)
        || !Math.isFinite(p.qy) || !Math.isFinite(p.qz) || !Math.isFinite(p.qw)
        || !Math.isFinite(st.linearVelocityX) || !Math.isFinite(st.linearVelocityY)
        || !Math.isFinite(st.linearVelocityZ) || !Math.isFinite(st.angularVelocityX)
        || !Math.isFinite(st.angularVelocityY) || !Math.isFinite(st.angularVelocityZ)) {
        return false;
      }
    }
    for (j in model.actuatedJoints) {
      final st = jointState(j.id);
      if (!Math.isFinite(st.position) || !Math.isFinite(st.velocity) || !Math.isFinite(st.effort)) return false;
    }
    return true;
  }

  public function dispose():Void {
    if (disposed) return;
    if (!world.isDisposed()) world.dispose();
    if (!scene.isDisposed()) scene.dispose();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  function resolveActuatedJoint(jointId:String):{joint:Joint, spec:AssemblyJointSpec} {
    final spec = model.joint(jointId);
    if (spec == null) throw 'Unknown assembly joint "$jointId"';
    if (!spec.isActuated()) throw 'Joint "${spec.id}" is fixed and cannot be actuated';
    final joint = jointsById.get(spec.id);
    if (joint == null) throw 'Missing simulation handle for joint "${spec.id}"';
    return {joint: joint, spec: spec};
  }

  function resolveAngularJoint(jointId:String):Result<{joint:Joint, spec:AssemblyJointSpec}, String> {
    if (disposed) return Err("AssemblySimBridge has been disposed");
    final spec = model.joint(jointId);
    if (spec == null) return Err('Unknown assembly joint "$jointId"');
    if (!spec.isAngular()) return Err('Joint "${spec.id}" (${spec.kind}) is not angular (revolute/continuous)');
    final joint = jointsById.get(spec.id);
    if (joint == null) return Err('Missing simulation handle for joint "${spec.id}"');
    return Ok({joint: joint, spec: spec});
  }

  function resolveLinearJoint(jointId:String):Result<{joint:Joint, spec:AssemblyJointSpec}, String> {
    if (disposed) return Err("AssemblySimBridge has been disposed");
    final spec = model.joint(jointId);
    if (spec == null) return Err('Unknown assembly joint "$jointId"');
    if (!spec.isLinear()) return Err('Joint "${spec.id}" (${spec.kind}) is not linear (prismatic)');
    final joint = jointsById.get(spec.id);
    if (joint == null) return Err('Missing simulation handle for joint "${spec.id}"');
    return Ok({joint: joint, spec: spec});
  }

  function ensureLive():Void {
    if (disposed) throw "AssemblySimBridge has been disposed";
  }
}
