package simkit.assembly;

import nativekit.sim.MotionType;
import spatialkit.Transform3;
import std.collections.ReadonlyArray;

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

  /** Converts a joint value from assembly authoring units (deg or mm) to SI (rad or m). */
  public function authoringToSi(value:Float):Float {
    return switch kind {
      case Revolute, Continuous: value * AssemblyPoseMath.DEG_TO_RAD;
      case Prismatic: value * AssemblyPoseMath.MM_TO_M;
      case Fixed: 0.0;
    };
  }

  /** Converts a joint value from SI (rad or m) back to assembly authoring units (deg or mm). */
  public function siToAuthoring(value:Float):Float {
    return switch kind {
      case Revolute, Continuous: value * AssemblyPoseMath.RAD_TO_DEG;
      case Prismatic: value * AssemblyPoseMath.M_TO_MM;
      case Fixed: 0.0;
    };
  }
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
  /** Maximum estimated dynamic body mass in kg (default `500.0`). */
  ?maxMassKg:Float,
  /** Fallback proxy box half-extent in metres when a component exposes no size hints (default `0.04`). */
  ?defaultHalfExtentM:Float,
  /** Passive viscous damping in SI for actuated joints (default `0.05`). */
  ?defaultJointDamping:Float,
  /** Reflected rotor armature in SI for actuated joints (default `0.01`). */
  ?defaultJointArmature:Float,
  /** Actuator force/torque ceiling in SI; 0 means unlimited (default `0.0`). */
  ?defaultMaxForce:Float,
  /** Seed actuated joints at `mate.home` instead of `mate.value` (default `false`). */
  ?useHomeAsInitial:Bool
};

/** Pure-data compiled SI articulation ready for SimKit / MuJoCo instantiation or inspection. */
class AssemblySimModel {
  public final assemblyName:String;
  public final bodies:ReadonlyArray<AssemblyBodySpec>;
  public final joints:ReadonlyArray<AssemblyJointSpec>;
  public final actuatedJoints:ReadonlyArray<AssemblyJointSpec>;
  public final warnings:ReadonlyArray<String>;

  final bodiesById:Map<String, AssemblyBodySpec>;
  final jointsById:Map<String, AssemblyJointSpec>;
  final jointsByAlias:Map<String, AssemblyJointSpec>;

  public function new(assemblyName:String, bodies:Array<AssemblyBodySpec>, joints:Array<AssemblyJointSpec>,
      warnings:Array<String>) {
    this.assemblyName = assemblyName;
    this.bodies = bodies;
    this.joints = joints;
    this.actuatedJoints = [for (j in joints) if (j.isActuated()) j];
    this.warnings = warnings;
    bodiesById = new Map();
    for (b in bodies) bodiesById.set(b.id, b);
    jointsById = new Map();
    jointsByAlias = new Map();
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
}
