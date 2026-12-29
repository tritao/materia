package materia.sim.assembly;

import materia.component.Blueprint.BlueprintPose;
import materia.spatial.Transform3;
import nativekit.sim.MotionType;
import std.collections.ReadonlyArray;
import std.units.Angle;
import std.units.Length;
import std.units.Mass;

/** Collision policy applied to compiled assembly bodies in SimKit / MuJoCo. */
enum AssemblyCollisionMode {
  /** Assembly links collide with layer-1 environment props, never with each other (layer 2, mask 1). */
  NoSelfCollision;
  /** Full layer-1 collision with rest-pose overlap filtering across the assembly (`restContactGroup = 1`). */
  RestFiltered;
  /** Disables contact generation on compiled assembly links (layer 0, mask 0). */
  Disabled;
}

/** Kinematic joint type extracted from an `AssemblyMate`. */
enum AssemblyJointKind {
  Fixed;
  Revolute;
  Continuous;
  Prismatic;
}

/** Physics backend instantiated by `AssemblySimBridge`. */
enum AssemblyBackend {
  Core;
  Mujoco;
}

/** Local box approximation in SI metres for collision proxy and inertia estimation. */
struct AssemblyProxyBox {
  public final centerX:Float;
  public final centerY:Float;
  public final centerZ:Float;
  public final halfX:Float;
  public final halfY:Float;
  public final halfZ:Float;

  public inline function halfExtentX():Length return Length.m(halfX);
  public inline function halfExtentY():Length return Length.m(halfY);
  public inline function halfExtentZ():Length return Length.m(halfZ);
  public inline function sizeX():Length return Length.m(halfX * 2.0);
  public inline function sizeY():Length return Length.m(halfY * 2.0);
  public inline function sizeZ():Length return Length.m(halfZ * 2.0);
}

/** Pure-data description of one rigid body compiled from an `EvaluatedAssembly` occurrence or sub-assembly child. */
struct AssemblyBodySpec {
  public final id:String;
  public final label:String;
  public final componentId:String;
  public final parentId:Null<String>;
  public final isSubAssemblyContainer:Bool;
  public final motionType:MotionType;
  public final restWorldPose:Transform3;
  public final massKg:Float;
  public final centerOfMassM:ReadonlyArray<Float>;
  public final inertiaTensorKgM2:ReadonlyArray<Float>;
  public final proxyBox:Null<AssemblyProxyBox>;

  /** Typed physical mass of this body (`Mass`, 0 kg for static bodies). */
  public inline function massQuantity():Mass return Mass.kg(massKg);
}

/** Pure-data description of one tree joint compiled from an `AssemblyMate` or sub-assembly weld, strictly in SI. */
struct AssemblyJointSpec {
  public final id:String;
  public final mateId:Null<String>;
  public final label:String;
  public final kind:AssemblyJointKind;
  public final parentBodyId:String;
  public final childBodyId:String;
  public final frameA:Transform3;
  public final frameB:Transform3;
  public final axisLocal:ReadonlyArray<Float>;
  public final axisInParent:ReadonlyArray<Float>;
  public final limited:Bool;
  public final lowerLimitSi:Float;
  public final upperLimitSi:Float;
  public final initialValueSi:Float;
  public final homeValueSi:Float;
  public final maxForceSi:Float;
  public final dampingSi:Float;
  public final armatureSi:Float;

  public function isActuated():Bool return kind != Fixed;

  /** True when this joint's coordinate is an `Angle` (revolute or continuous). */
  public inline function isAngular():Bool return kind == Revolute || kind == Continuous;

  /** True when this joint's coordinate is a `Length` (prismatic). */
  public inline function isLinear():Bool return kind == Prismatic;

  /** Lower angular limit when limited and angular; `null` otherwise. */
  public function lowerLimitAngle():Null<Angle> return (limited && isAngular()) ? Angle.rad(lowerLimitSi) : null;

  /** Upper angular limit when limited and angular; `null` otherwise. */
  public function upperLimitAngle():Null<Angle> return (limited && isAngular()) ? Angle.rad(upperLimitSi) : null;

  /** Lower linear travel limit when limited and prismatic; `null` otherwise. */
  public function lowerLimitLength():Null<Length> return (limited && isLinear()) ? Length.m(lowerLimitSi) : null;

  /** Upper linear travel limit when limited and prismatic; `null` otherwise. */
  public function upperLimitLength():Null<Length> return (limited && isLinear()) ? Length.m(upperLimitSi) : null;

  /** Initial coordinate as `Angle` for angular joints; `null` otherwise. */
  public function initialAngle():Null<Angle> return isAngular() ? Angle.rad(initialValueSi) : null;

  /** Initial coordinate as `Length` for prismatic joints; `null` otherwise. */
  public function initialLength():Null<Length> return isLinear() ? Length.m(initialValueSi) : null;

  /** Home coordinate as `Angle` for angular joints; `null` otherwise. */
  public function homeAngle():Null<Angle> return isAngular() ? Angle.rad(homeValueSi) : null;

  /** Home coordinate as `Length` for prismatic joints; `null` otherwise. */
  public function homeLength():Null<Length> return isLinear() ? Length.m(homeValueSi) : null;

  /** Converts a joint value from assembly authoring units (deg or mm) to SI (rad or m). */
  public function authoringToSi(value:Float):Float {
    return switch kind {
      case Revolute, Continuous: Angle.deg(value).toRad();
      case Prismatic: Length.mm(value).toM();
      case Fixed: 0.0;
    };
  }

  /** Converts a joint value from SI (rad or m) back to assembly authoring units (deg or mm). */
  public function siToAuthoring(value:Float):Float {
    return switch kind {
      case Revolute, Continuous: Angle.rad(value).toDeg();
      case Prismatic: Length.m(value).toMm();
      case Fixed: 0.0;
    };
  }
}

/** One SI driver term in a compiled linear joint coupling (`q_driven_si = Σ ratioSi_i * q_driver_si_i + offsetSi`). */
struct AssemblyCouplingTermSpec {
  public final driverJointId:String;
  public final ratioSi:Float;
}

/** Pure-data SI linear kinematic coupling compiled from an `AssemblyCoupling` (`block "couple"`). */
struct AssemblyCouplingSpec {
  public final id:String;
  public final label:String;
  public final drivenJointId:String;
  public final terms:ReadonlyArray<AssemblyCouplingTermSpec>;
  public final offsetSi:Float;
}

/** Configuration options for compiling and instantiating an `EvaluatedAssembly` in SimKit / MuJoCo. */
typedef AssemblySimOptions = {
  /** Recursively expand `BlueprintBody.SubAssembly` children into rigidly welded child links (default `true`). */
  ?expandSubAssemblies:Bool,
  /** Motion type assigned to unattached root bodies (default `MotionType.Static`). */
  ?rootMotionType:MotionType,
  /** Collision filtering policy for compiled links (default `NoSelfCollision`). */
  ?collisionMode:AssemblyCollisionMode,
  /** Fallback structural density in kg/m³ when no explicit mass facet/input exists (default `500.0`). */
  ?defaultDensityKgM3:Float,
  /** Minimum dynamic body mass in kg (default `0.25`). */
  ?minMassKg:Float,
  /** Typed minimum dynamic body mass; takes precedence over `minMassKg` when set. */
  ?minMass:Mass,
  /** Maximum estimated dynamic body mass in kg (default `500.0`). */
  ?maxMassKg:Float,
  /** Typed maximum estimated dynamic body mass; takes precedence over `maxMassKg` when set. */
  ?maxMass:Mass,
  /** Fallback proxy box half-extent in metres when a component exposes no size hints (default `0.04`). */
  ?defaultHalfExtentM:Float,
  /** Typed fallback proxy box half-extent; takes precedence over `defaultHalfExtentM` when set. */
  ?defaultHalfExtent:Length,
  /** Passive viscous damping in SI for actuated joints (default `0.05`). */
  ?defaultJointDamping:Float,
  /** Reflected rotor armature in SI for actuated joints (default `0.01`). */
  ?defaultJointArmature:Float,
  /** Actuator force/torque ceiling in SI; 0 means unlimited (default `0.0`). */
  ?defaultMaxForce:Float,
  /** Seed actuated joints at `mate.home` instead of `mate.value` (default `false`). */
  ?useHomeAsInitial:Bool,
  /** Optional CAD-resolved local port poses keyed by `"<occurrenceId>.<portName>"` (mm) for topology-anchored ports. */
  ?resolvedPortPoses:Map<String, BlueprintPose>
};

/** Pure-data compiled SI articulation ready for SimKit / MuJoCo instantiation or inspection. */
class AssemblySimModel {
  public final bodies:ReadonlyArray<AssemblyBodySpec>;
  public final joints:ReadonlyArray<AssemblyJointSpec>;
  public final actuatedJoints:ReadonlyArray<AssemblyJointSpec>;
  public final couplings:ReadonlyArray<AssemblyCouplingSpec>;
  public final warnings:ReadonlyArray<String>;

  final bodiesById:Map<String, AssemblyBodySpec>;
  final jointsById:Map<String, AssemblyJointSpec>;
  final jointsByAlias:Map<String, AssemblyJointSpec>;

  public function new(public final assemblyName:String, bodies:Array<AssemblyBodySpec>, joints:Array<AssemblyJointSpec>,
      warnings:Array<String>, ?couplings:Array<AssemblyCouplingSpec>) {
    this.bodies = bodies;
    this.joints = joints;
    this.actuatedJoints = [for (j in joints) if (j.isActuated()) j];
    this.couplings = couplings ?? [];
    this.warnings = warnings;
    bodiesById = Map();
    for (b in bodies) bodiesById.set(b.id, b);
    jointsById = Map();
    jointsByAlias = Map();
    for (j in joints) {
      jointsById.set(j.id, j);
      if (j.mateId != null && !jointsByAlias.exists(j.mateId)) jointsByAlias.set(j.mateId, j);
      if (!jointsByAlias.exists(j.childBodyId)) jointsByAlias.set(j.childBodyId, j);
      if (j.label.trim() != "" && !jointsByAlias.exists(j.label)) jointsByAlias.set(j.label, j);
    }
  }

  public function body(id:String):Null<AssemblyBodySpec> return bodiesById.get(id);

  /** Looks up a joint by its compiled ID, original mate `#id`, child occurrence ID, or mate label. */
  public function joint(idOrAlias:String):Null<AssemblyJointSpec> {
    return jointsById.get(idOrAlias) ?? jointsByAlias.get(idOrAlias);
  }

  /**
   * Validates all structural, physical, and kinematic invariants required for deterministic
   * MJCF export and live MuJoCo physics execution.
   */
  public function validate():Result<Void, String> {
    if (bodies.length == 0) return Err('AssemblySimModel "$assemblyName" has zero bodies');

    final seenBodies = Map<String, Bool>();
    for (b in bodies) {
      if (b.id.trim() == "") return Err('AssemblySimModel "$assemblyName" contains a body with empty ID');
      if (seenBodies.exists(b.id)) return Err('Duplicate body ID "${b.id}" in "$assemblyName"');
      seenBodies.set(b.id, true);

      if (!isFiniteTransform(b.restWorldPose))
        return Err('Body "${b.id}" in "$assemblyName" has non-finite or non-unit restWorldPose');
      if (!Math.isFinite(b.massKg))
        return Err('Body "${b.id}" in "$assemblyName" has non-finite mass');
      if (b.motionType == MotionType.Dynamic) {
        if (b.massKg <= 0.0)
          return Err('Dynamic body "${b.id}" in "$assemblyName" has non-positive mass (${b.massKg})');
        if (b.centerOfMassM.length != 3 || !Math.isFinite(b.centerOfMassM[0])
          || !Math.isFinite(b.centerOfMassM[1]) || !Math.isFinite(b.centerOfMassM[2])) {
          return Err('Dynamic body "${b.id}" in "$assemblyName" has invalid centerOfMassM');
        }
        if (b.inertiaTensorKgM2.length != 9)
          return Err('Dynamic body "${b.id}" in "$assemblyName" has invalid inertiaTensorKgM2 length');
        for (v in b.inertiaTensorKgM2) {
          if (!Math.isFinite(v))
            return Err('Dynamic body "${b.id}" in "$assemblyName" has non-finite inertia tensor entry');
        }
        final ixx = b.inertiaTensorKgM2[0];
        final iyy = b.inertiaTensorKgM2[4];
        final izz = b.inertiaTensorKgM2[8];
        if (ixx <= 0.0 || iyy <= 0.0 || izz <= 0.0)
          return Err('Dynamic body "${b.id}" in "$assemblyName" has non-positive diagonal inertia ($ixx, $iyy, $izz)');
        if (ixx + iyy < izz - 1e-9 || iyy + izz < ixx - 1e-9 || ixx + izz < iyy - 1e-9)
          return Err('Dynamic body "${b.id}" in "$assemblyName" violates inertia triangle inequality ($ixx, $iyy, $izz)');
      } else if (b.massKg < 0.0) {
        return Err('Static body "${b.id}" in "$assemblyName" has negative mass (${b.massKg})');
      }

      if (!b.isSubAssemblyContainer && b.proxyBox == null)
        return Err('Non-container body "${b.id}" in "$assemblyName" has no proxyBox collider');
      if (b.proxyBox != null) {
        final box = b.proxyBox;
        if (!Math.isFinite(box.centerX) || !Math.isFinite(box.centerY) || !Math.isFinite(box.centerZ)
          || !Math.isFinite(box.halfX) || !Math.isFinite(box.halfY) || !Math.isFinite(box.halfZ)
          || box.halfX <= 0.0 || box.halfY <= 0.0 || box.halfZ <= 0.0) {
          return Err('Body "${b.id}" in "$assemblyName" has degenerate or non-finite proxyBox');
        }
      }
    }

    final seenJoints = Map<String, Bool>();
    for (j in joints) {
      if (j.id.trim() == "") return Err('AssemblySimModel "$assemblyName" contains a joint with empty ID');
      if (seenJoints.exists(j.id)) return Err('Duplicate joint ID "${j.id}" in "$assemblyName"');
      seenJoints.set(j.id, true);

      if (!seenBodies.exists(j.parentBodyId) || !seenBodies.exists(j.childBodyId))
        return Err('Joint "${j.id}" references missing body (${j.parentBodyId} -> ${j.childBodyId})');
      if (j.parentBodyId == j.childBodyId)
        return Err('Joint "${j.id}" connects body "${j.parentBodyId}" to itself');
      if (!isFiniteTransform(j.frameA) || !isFiniteTransform(j.frameB))
        return Err('Joint "${j.id}" has non-finite or non-unit frameA/frameB');
      if (!isUnitVec3(j.axisLocal) || !isUnitVec3(j.axisInParent))
        return Err('Joint "${j.id}" has non-unit or non-finite axis');
      if (!Math.isFinite(j.initialValueSi) || !Math.isFinite(j.homeValueSi)
        || !Math.isFinite(j.dampingSi) || j.dampingSi < 0.0
        || !Math.isFinite(j.armatureSi) || j.armatureSi < 0.0
        || !Math.isFinite(j.maxForceSi) || j.maxForceSi < 0.0) {
        return Err('Joint "${j.id}" has invalid scalar dynamics parameters');
      }
      if (j.limited) {
        if (j.kind != Revolute && j.kind != Prismatic)
          return Err('Joint "${j.id}" (${j.kind}) cannot be marked limited');
        if (!Math.isFinite(j.lowerLimitSi) || !Math.isFinite(j.upperLimitSi) || j.lowerLimitSi >= j.upperLimitSi)
          return Err('Joint "${j.id}" has invalid limits [${j.lowerLimitSi}, ${j.upperLimitSi}]');
        if (j.homeValueSi < j.lowerLimitSi - 1e-9 || j.homeValueSi > j.upperLimitSi + 1e-9)
          return Err('Joint "${j.id}" home (${j.homeValueSi}) is outside [${j.lowerLimitSi}, ${j.upperLimitSi}]');
        if (j.initialValueSi < j.lowerLimitSi - 1e-9 || j.initialValueSi > j.upperLimitSi + 1e-9)
          return Err('Joint "${j.id}" initial value (${j.initialValueSi}) is outside [${j.lowerLimitSi}, ${j.upperLimitSi}]');
      }
    }

    final seenCoupledTargets = Map<String, Bool>();
    for (c in couplings) {
      if (c.id.trim() == "") return Err('AssemblySimModel "$assemblyName" contains a coupling with empty ID');
      final driven = jointsById.get(c.drivenJointId);
      if (driven == null || !driven.isActuated())
        return Err('Coupling "${c.id}" driven joint "${c.drivenJointId}" is missing or fixed');
      if (seenCoupledTargets.exists(c.drivenJointId))
        return Err('Joint "${c.drivenJointId}" is driven by multiple couplings');
      seenCoupledTargets.set(c.drivenJointId, true);
      if (!Math.isFinite(c.offsetSi))
        return Err('Coupling "${c.id}" has non-finite offsetSi');
      if (c.terms.length == 0)
        return Err('Coupling "${c.id}" has zero driver terms');
      final seenDrivers = Map<String, Bool>();
      for (t in c.terms) {
        if (t.driverJointId == c.drivenJointId)
          return Err('Coupling "${c.id}" cannot self-couple "${c.drivenJointId}"');
        final driver = jointsById.get(t.driverJointId);
        if (driver == null || !driver.isActuated())
          return Err('Coupling "${c.id}" driver joint "${t.driverJointId}" is missing or fixed');
        if (seenDrivers.exists(t.driverJointId))
          return Err('Coupling "${c.id}" lists duplicate driver "${t.driverJointId}"');
        seenDrivers.set(t.driverJointId, true);
        if (!Math.isFinite(t.ratioSi) || t.ratioSi == 0.0)
          return Err('Coupling "${c.id}" has invalid ratioSi (${t.ratioSi})');
      }
    }

    return Ok();
  }

  static function isFiniteTransform(t:Transform3):Bool {
    if (!Math.isFinite(t.x) || !Math.isFinite(t.y) || !Math.isFinite(t.z)
      || !Math.isFinite(t.qx) || !Math.isFinite(t.qy) || !Math.isFinite(t.qz) || !Math.isFinite(t.qw)) {
      return false;
    }
    final norm = Math.sqrt(t.qx * t.qx + t.qy * t.qy + t.qz * t.qz + t.qw * t.qw);
    return Math.isFinite(norm) && Math.abs(norm - 1.0) <= 1e-3;
  }

  static function isUnitVec3(v:ReadonlyArray<Float>):Bool {
    if (v.length != 3) return false;
    if (!Math.isFinite(v[0]) || !Math.isFinite(v[1]) || !Math.isFinite(v[2])) return false;
    final norm = Math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    return Math.isFinite(norm) && Math.abs(norm - 1.0) <= 1e-3;
  }
}
