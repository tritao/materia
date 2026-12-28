package projectkit.authoring;

import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintPattern;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentContract.ParameterSource;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.ComponentRegistry;
import componentkit.QuantityUnits;
import kinematicskit.AssemblyConstrainedDrag.AssemblyConstrainedDragOptions;
import kinematicskit.AssemblyMateInference.InferredMateJoint;
import kinematicskit.solve.ConstraintDiagnosis.DiagnosisReport;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.expression.Context;
import std.expression.Value;
import std.json.JsonValue;
import std.schema.BlockHeader;
import std.schema.Quantity;
import std.schema.Schema;
import std.schema.meta.Block;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity as QuantityMeta;

/** Typed schema contract for one `use` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyUseInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Canonical component ID resolved against the scoped ComponentRegistry.")
  public final component:Null<String>;
  @:rename("package")
  @:Doc("Optional alias for the component ID when referencing a package-qualified component.")
  public final pkg:Null<String>;
  @:Doc("Optional exact version pin.")
  public final version:Null<String>;
  @:Doc("Optional content digest pin.")
  public final sha256:Null<String>;
}

/** Typed schema contract for one `param` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyParamInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final value:Null<JsonValue>;
  public final export:Bool = false;
}

/** Typed schema contract for one `set` or `host` assignment block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyAssignInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final value:JsonValue;
}

/** Typed schema contract for one `variant` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyVariantInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("The alias declared by a `use` block.")
  public final of:String;
  public final set:Array<AssemblyAssignInput>;
}

/** Typed schema contract for one `component` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyComponentInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("The alias declared by a `use` block.")
  public final of:String;
  @:Doc("Optional #ID of a `variant` block supplying inherited parameter assignments.")
  public final variant:Null<String>;
  @:QuantityMeta("length")
  @:Default("0mm")
  public final x:Quantity;
  @:QuantityMeta("length")
  @:Default("0mm")
  public final y:Quantity;
  @:QuantityMeta("length")
  @:Default("0mm")
  public final z:Quantity;
  @:QuantityMeta("angle")
  @:Default("0deg")
  public final yaw:Quantity;
  @:QuantityMeta("angle")
  @:Default("0deg")
  public final pitch:Quantity;
  @:QuantityMeta("angle")
  @:Default("0deg")
  public final roll:Quantity;
  @:Doc("Explicitly fix this occurrence in world space; when omitted, explicit x/y/z/yaw/pitch/roll poses act as grounded seeds.")
  public final grounded:Null<Bool>;
  @:Doc("Mark a sub-assembly occurrence as flexible so its internal kinematic joints articulate independently per instance.")
  public final flexible:Bool = false;
  @:Doc("Optional per-instance joint coordinate overrides (map of joint/mate id -> mm or deg) for flexible sub-assemblies.")
  public final joint_overrides:Null<JsonValue>;
  public final set:Array<AssemblyAssignInput>;
  public final host:Array<AssemblyAssignInput>;
}

/** Typed schema contract for one declarative `pattern` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyPatternInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("linear,circular,mirror")
  public final kind:String = "linear";
  @:Doc("Source occurrence #id to replicate or reflect.")
  public final source:String;
  @:Doc("Instance count along primary axis (linear) or around circle (circular).")
  public final count:Int = 1;
  @:Doc("Step distance along primary axis (length quantity or mm) for linear patterns.")
  public final spacing:Null<JsonValue>;
  @:Doc("Primary axis ('x', 'y', 'z', '-x', '-y', '-z', or 3-vector [dx, dy, dz]).")
  public final axis:Null<JsonValue>;
  @:Doc("Instance count along secondary axis for 2D grid linear patterns.")
  public final count2:Int = 1;
  @:Doc("Step distance along secondary axis (length quantity or mm) for 2D grid linear patterns.")
  public final spacing2:Null<JsonValue>;
  @:Doc("Secondary axis ('x', 'y', 'z', or 3-vector) for 2D grid linear patterns.")
  public final axis2:Null<JsonValue>;
  @:Doc("Rotation center [x, y, z] (length quantities or mm) for circular patterns.")
  public final center:Null<JsonValue>;
  @:Doc("Angular step per instance (angle quantity or deg) for circular patterns.")
  public final angle_step:Null<JsonValue>;
  @:Doc("Total sweep angle (angle quantity or deg, default 360deg) for circular patterns.")
  public final total_angle:Null<JsonValue>;
  @:Doc("Whether circular pattern instances rotate with the sweep angle (default true).")
  public final rotate_instances:Bool = true;
  @:Doc("Mirror plane origin [x, y, z] (length quantities or mm).")
  public final plane_origin:Null<JsonValue>;
  @:Doc("Mirror plane normal [nx, ny, nz].")
  public final plane_normal:Null<JsonValue>;
  @:Doc("Optional list of 0-based instance indices to omit from expansion.")
  public final skip:Null<JsonValue>;
}

/** Typed schema contract for one `mate` block inside `.assembly.hxon`. */
struct AssemblyMateInput {
  public final header:BlockHeader;
  @:Doc("Source occurrence port in '<occurrenceId>.<portName>' form.")
  public final from:String;
  @:Doc("Target occurrence port in '<occurrenceId>.<portName>' form.")
  public final to:String;
  public final kind:String = "fixed";
  @:Doc("Optional mate frame alignment: 'coincident' (default, identity frame match) or 'face_to_face' (180deg flip around local X so outward +Z normals oppose).")
  public final align:Null<String>;
  @:Doc("Optional rotation around the mated port Z axis (angle quantity e.g. 90deg / 1.5708rad, or bare number in deg; default 0deg).")
  public final roll:Null<JsonValue>;
  @:Doc("Optional translation offset in parent port local frame: scalar length (along +Z) or 3-vector [dx, dy, dz] in mm (default [0, 0, 0]).")
  public final offset:Null<JsonValue>;
  @:Doc("Optional X translation offset in parent port local frame (length quantity or mm; default 0mm).")
  public final offsetX:Null<JsonValue>;
  @:Doc("Optional Y translation offset in parent port local frame (length quantity or mm; default 0mm).")
  public final offsetY:Null<JsonValue>;
  @:Doc("Optional Z translation offset in parent port local frame (length quantity or mm; default 0mm).")
  public final offsetZ:Null<JsonValue>;
  @:Doc("Optional kinematic joint axis ('x', 'y', 'z', '-x', '-y', '-z', or 3-vector; default 'z').")
  public final axis:Null<JsonValue>;
  @:Doc("Optional lower joint limit (mm for prismatic, deg for revolute).")
  public final min:Null<JsonValue>;
  @:Doc("Optional upper joint limit (mm for prismatic, deg for revolute).")
  public final max:Null<JsonValue>;
  @:Doc("Optional current joint coordinate (mm for prismatic, deg for revolute/continuous; default 0).")
  public final value:Null<JsonValue>;
  @:Doc("Optional home joint coordinate (mm for prismatic, deg for revolute/continuous; default 0).")
  public final home:Null<JsonValue>;
  @:Doc("Optional target distance for 'distance' or 'planar' mates (length quantity e.g. 25mm, or bare number in mm).")
  public final distance:Null<JsonValue>;
  @:Doc("Optional target angle for 'angle' mates (angle quantity e.g. 45deg / 0.785rad, or bare number in deg).")
  public final angle:Null<JsonValue>;
}

/** Typed schema contract for one `term` block inside a `couple` block. */
struct AssemblyCoupleTermInput {
  public final header:BlockHeader;
  @:Doc("Driver kinematic mate ID.")
  public final joint:String;
  @:Doc("Linear weight for this driver joint.")
  public final ratio:Float = 1.0;
}

/** Typed schema contract for one `couple` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyCoupleInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Target kinematic mate ID (e.g. '#j_z_right' or 'j_z_right').")
  public final driven:String;
  @:Doc("Single driver kinematic mate ID (shorthand for one 'term' child).")
  public final driver:Null<String>;
  @:Doc("Linear multiplier applied to 'driver' (e.g. -2.0 for 2:1 gear inversion, or 5.0/360.0 for leadscrew).")
  public final ratio:Float = 1.0;
  @:Doc("Optional constant offset in driven joint units (mm for prismatic, deg for revolute; default 0).")
  public final offset:Null<JsonValue>;
  public final term:Array<AssemblyCoupleTermInput>;
}

/** Typed schema contract for one `connection` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyConnectionInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Service domain kind (e.g. 'fluid.gas', 'electrical.power', 'pneumatic.air', 'signal.io', 'welding.wire').")
  public final kind:String;
  @:Doc("Source occurrence port in '<occurrenceId>.<portName>' form.")
  public final from:String;
  @:Doc("Target occurrence port in '<occurrenceId>.<portName>' form.")
  public final to:String;
  @:Doc("Optional cable, hose, or line specification (e.g. '6mm PU hose').")
  public final spec:Null<String>;
  @:QuantityMeta("length")
  @:Doc("Optional nominal routed line length.")
  public final length:Null<Quantity>;
}

/** Typed schema contract for one `bomItem` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyBomItemInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Supplier or internal part number for parts-list aggregation.")
  public final partNumber:String;
  public final quantity:Float = 1.0;
  public final unit:String = "ea";
  public final category:String = "consumable";
  public final manufacturer:Null<String>;
  @:Doc("Optional occurrence ID this non-geometric item belongs to.")
  public final forOccurrence:Null<String>;
}

/** Typed schema contract for one promoted `port` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyPortInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Child occurrence port in '<occurrenceId>.<portName>' form.")
  public final target:String;
}

/** Root typed schema contract for fixed-grammar ADR-006 `.assembly.hxon` files (`assembly.schema.hxon`). */
@:Block("assembly")
@:Labels(1)
struct AssemblySchemaInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("mm,cm,m,in,ft")
  public final length_unit:String = "mm";
  public final use:Array<AssemblyUseInput>;
  public final param:Array<AssemblyParamInput>;
  public final variant:Array<AssemblyVariantInput>;
  public final component:Array<AssemblyComponentInput>;
  public final mate:Array<AssemblyMateInput>;
  public final couple:Array<AssemblyCoupleInput>;
  public final connection:Array<AssemblyConnectionInput>;
  public final bomItem:Array<AssemblyBomItemInput>;
  public final port:Array<AssemblyPortInput>;
  public final pattern:Array<AssemblyPatternInput>;
}

/** One authored `set` or `host` assignment preserved with its original expression text. */
struct AuthoredAssignment {
  public final name:String;
  public final value:Value;
  public final expression:String;
  public final formula:Bool;
  public final offset:Int;
}

/** One `use` declaration binding a local alias to a component ID and optional version/digest pin. */
class AssemblyUse {

  public function new(public final alias:String, public final componentId:String, public final version:Null<String>,
      public final sha256:Null<String>,
      public final descriptor:Null<ComponentDescriptor>, public final offset:Int) {}
}

/** One assembly-level `param` declaration, optionally exported when the assembly is reused as a component. */
class AssemblyParam {
  public final id:Null<String>;

  public function new(public final name:String, public final value:Null<Value>, public final exported:Bool,
      public final formula:Bool, public final expression:Null<String>,
      public final offset:Int, ?id:String) {
    this.id = id;
  }
}

/** One reusable `variant` preset targeting a `use` alias. */
class AssemblyVariant {

  public function new(public final id:String, public final label:String, public final alias:String,
      public final authoredInputs:Map<String, AuthoredAssignment>,
      public final offset:Int) {}
}

/** Construction fields for a `ResolvedOccurrence`. */
typedef ResolvedOccurrenceSpec = {
  id:String,
  label:String,
  alias:String,
  componentId:String,
  version:String,
  sourceKind:ComponentSourceKind,
  variantId:Null<String>,
  pose:BlueprintPose,
  descriptor:ComponentDescriptor,
  authoredInputs:Map<String, AuthoredAssignment>,
  resolvedInputs:Map<String, Value>,
  hostInputs:Map<String, AuthoredAssignment>,
  resolvedHost:Map<String, Value>,
  interfaceState:InterfaceState,
  blueprint:Null<Blueprint>,
  hash:Null<String>,
  diagnostics:Array<ComponentDiagnostic>,
  ?hasExplicitPose:Bool,
  ?grounded:Null<Bool>,
  ?flexible:Bool,
  ?jointOverrides:Map<String, Float>,
  ?isPatternInstance:Bool,
  ?patternId:Null<String>,
  ?sourceOccurrenceId:Null<String>
}

/** One placed occurrence whose `use` package resolved against the scoped ComponentRegistry. */
class ResolvedOccurrence {
  public final id:String;
  public final label:String;
  public final alias:String;
  public final componentId:String;
  public final version:String;
  public final sourceKind:ComponentSourceKind;
  public final variantId:Null<String>;
  public final pose:BlueprintPose;
  public final descriptor:ComponentDescriptor;
  public final authoredInputs:Map<String, AuthoredAssignment>;
  public final resolvedInputs:Map<String, Value>;
  public final hostInputs:Map<String, AuthoredAssignment>;
  public final resolvedHost:Map<String, Value>;
  public final interfaceState:InterfaceState;
  public final blueprint:Null<Blueprint>;
  public final hash:Null<String>;
  public final diagnostics:ReadonlyArray<ComponentDiagnostic>;
  public final hasExplicitPose:Bool;
  public final grounded:Null<Bool>;
  public final flexible:Bool;
  public final jointOverrides:Map<String, Float>;
  public final isPatternInstance:Bool;
  public final patternId:Null<String>;
  public final sourceOccurrenceId:Null<String>;

  public function new(spec:ResolvedOccurrenceSpec) {
    id = spec.id;
    label = spec.label;
    alias = spec.alias;
    componentId = spec.componentId;
    version = spec.version;
    sourceKind = spec.sourceKind;
    variantId = spec.variantId;
    pose = spec.pose;
    descriptor = spec.descriptor;
    authoredInputs = spec.authoredInputs;
    resolvedInputs = spec.resolvedInputs;
    hostInputs = spec.hostInputs;
    resolvedHost = spec.resolvedHost;
    interfaceState = spec.interfaceState;
    blueprint = spec.blueprint;
    hash = spec.hash;
    diagnostics = spec.diagnostics;
    hasExplicitPose = spec.hasExplicitPose ?? true;
    grounded = spec.grounded;
    flexible = spec.flexible ?? false;
    final copiedOverrides = Map<String, Float>();
    final rawOverrides = spec.jointOverrides;
    if (rawOverrides != null) {
      for (k => v in rawOverrides) copiedOverrides.set(k, v);
    }
    jointOverrides = copiedOverrides;
    isPatternInstance = spec.isPatternInstance ?? false;
    patternId = spec.patternId;
    sourceOccurrenceId = spec.sourceOccurrenceId;
  }

  internal function withPose(nextPose:BlueprintPose):ResolvedOccurrence {
    return ResolvedOccurrence({
      id: id,
      label: label,
      alias: alias,
      componentId: componentId,
      version: version,
      sourceKind: sourceKind,
      variantId: variantId,
      pose: nextPose,
      descriptor: descriptor,
      authoredInputs: authoredInputs,
      resolvedInputs: resolvedInputs,
      hostInputs: hostInputs,
      resolvedHost: resolvedHost,
      interfaceState: interfaceState,
      blueprint: blueprint,
      hash: hash,
      diagnostics: [for (d in diagnostics) d],
      hasExplicitPose: hasExplicitPose,
      grounded: grounded,
      flexible: flexible,
      jointOverrides: jointOverrides,
      isPatternInstance: isPatternInstance,
      patternId: patternId,
      sourceOccurrenceId: sourceOccurrenceId
    });
  }

  internal function withDerivedPattern(nextId:String, nextLabel:String, nextPose:BlueprintPose,
      nextPatternId:String, nextSourceId:String):ResolvedOccurrence {
    return ResolvedOccurrence({
      id: nextId,
      label: nextLabel,
      alias: alias,
      componentId: componentId,
      version: version,
      sourceKind: sourceKind,
      variantId: variantId,
      pose: nextPose,
      descriptor: descriptor,
      authoredInputs: authoredInputs,
      resolvedInputs: resolvedInputs,
      hostInputs: hostInputs,
      resolvedHost: resolvedHost,
      interfaceState: interfaceState,
      blueprint: blueprint,
      hash: hash,
      diagnostics: [for (d in diagnostics) d],
      hasExplicitPose: true,
      grounded: true,
      flexible: flexible,
      jointOverrides: jointOverrides,
      isPatternInstance: true,
      patternId: nextPatternId,
      sourceOccurrenceId: nextSourceId
    });
  }

  internal function withJointOverrides(nextOverrides:Map<String, Float>, nextBp:Null<Blueprint>,
      nextHash:Null<String>):ResolvedOccurrence {
    return ResolvedOccurrence({
      id: id,
      label: label,
      alias: alias,
      componentId: componentId,
      version: version,
      sourceKind: sourceKind,
      variantId: variantId,
      pose: pose,
      descriptor: descriptor,
      authoredInputs: authoredInputs,
      resolvedInputs: resolvedInputs,
      hostInputs: hostInputs,
      resolvedHost: resolvedHost,
      interfaceState: interfaceState,
      blueprint: nextBp,
      hash: nextHash,
      diagnostics: [for (d in diagnostics) d],
      hasExplicitPose: hasExplicitPose,
      grounded: grounded,
      flexible: true,
      jointOverrides: nextOverrides,
      isPatternInstance: isPatternInstance,
      patternId: patternId,
      sourceOccurrenceId: sourceOccurrenceId
    });
  }
}

/** Construction fields for an `UnresolvedOccurrence`. */
typedef UnresolvedOccurrenceSpec = {
  id:String,
  label:String,
  alias:String,
  componentId:Null<String>,
  version:Null<String>,
  variantId:Null<String>,
  pose:BlueprintPose,
  authoredInputs:Map<String, AuthoredAssignment>,
  hostInputs:Map<String, AuthoredAssignment>,
  diagnostic:ComponentDiagnostic
}

/** One placed occurrence whose package is missing or unresolved, preserved intact for editing and retry. */
class UnresolvedOccurrence {
  public final id:String;
  public final label:String;
  public final alias:String;
  public final componentId:Null<String>;
  public final version:Null<String>;
  public final variantId:Null<String>;
  public final pose:BlueprintPose;
  public final authoredInputs:Map<String, AuthoredAssignment>;
  public final hostInputs:Map<String, AuthoredAssignment>;
  public final diagnostic:ComponentDiagnostic;

  public function new(spec:UnresolvedOccurrenceSpec) {
    id = spec.id;
    label = spec.label;
    alias = spec.alias;
    componentId = spec.componentId;
    version = spec.version;
    variantId = spec.variantId;
    pose = spec.pose;
    authoredInputs = spec.authoredInputs;
    hostInputs = spec.hostInputs;
    diagnostic = spec.diagnostic;
  }
}

/** One port-to-port mate connecting two occurrences (fixed or kinematic joint). */
struct AssemblyMate {
  public final id:Null<String>;
  public final label:String;
  public final from:String;
  public final to:String;
  public final kind:String;
  public final offset:Int;
  public final axis:String = "z";
  public final axisX:Float = 0.0;
  public final axisY:Float = 0.0;
  public final axisZ:Float = 1.0;
  public final min:Null<Float> = null;
  public final max:Null<Float> = null;
  public final value:Float = 0.0;
  public final home:Float = 0.0;
  public final align:String = "coincident";
  public final roll:Float = 0.0;
  public final offsetX:Float = 0.0;
  public final offsetY:Float = 0.0;
  public final offsetZ:Float = 0.0;
  public final distance:Null<Float> = null;
  public final angle:Null<Float> = null;
  public final explicitAlign:Bool = false;
  public final explicitValue:Bool = false;

  public function isKinematic():Bool {
    final k = kind.trim().toLowerCase();
    return k == "prismatic" || k == "revolute" || k == "continuous";
  }

  public function isGeometric():Bool {
    final k = kind.trim().toLowerCase();
    return k == "coincident" || k == "coaxial" || k == "planar" || k == "parallel" || k == "perpendicular"
      || k == "distance" || k == "angle" || k == "spherical";
  }

  public function hasLimits():Bool
    return min != null && max != null && Math.isFinite(min) && Math.isFinite(max) && max >= min;

  public function axisVector():Array<Float> return [axisX, axisY, axisZ];

  internal function withValue(nextValue:Float):AssemblyMate {
    return AssemblyMate(id, label, from, to, kind, offset, axis, axisX, axisY, axisZ, min, max, nextValue, home,
      align, roll, offsetX, offsetY, offsetZ, distance, angle, explicitAlign, true);
  }
}

/** One weighted driver term inside a linear kinematic coupling (`q_driven = Σ ratio_i * q_driver_i + offset`). */
struct AssemblyCouplingTerm {
  public final joint:String;
  public final ratio:Float;
}

/** One generic linear kinematic coupling (`block "couple"`) driving a kinematic mate from one or more drivers. */
struct AssemblyCoupling {
  public final id:Null<String>;
  public final label:String;
  public final driven:String;
  public final terms:ReadonlyArray<AssemblyCouplingTerm>;
  public final offset:Float;
  public final sourceOffset:Int;
}

/** One service connection (hose, cable, pneumatic line, signal bus) routed between two occurrence ports. */
struct AssemblyConnection {
  public final id:Null<String>;
  public final label:String;
  public final kind:String;
  public final from:String;
  public final to:String;
  public final spec:Null<String>;
  public final length:Null<Float>;
  public final offset:Int;
}

/** One parts-list-only item with no 3D geometry (e.g. wire spool, contact tips, shielding gas). */
struct AssemblyBomItem {
  public final id:Null<String>;
  public final description:String;
  public final partNumber:String;
  public final quantity:Float;
  public final unit:String;
  public final category:String;
  public final manufacturer:Null<String>;
  public final forOccurrence:Null<String>;
  public final offset:Int;
}

/** One aggregated line in the unified bill of materials (components + assembly-level bomItems). */
struct BomLine {
  public final partNumber:String;
  public final description:String;
  public final quantity:Float;
  public final unit:String;
  public final category:String;
  public final manufacturer:Null<String>;
  public final sources:ReadonlyArray<String>;
}

/** One child port promoted onto the assembly boundary so the assembly can be placed as a component. */
struct AssemblyPromotedPort {
  public final name:String;
  public final target:String;
  public final resolved:Null<BlueprintPort>;
  public final offset:Int;
}

/** Uniform inspector state for a single parameter on any component occurrence or variant. */
struct AssemblyParameterState {
  public final spec:InputSpec;
  public final value:Value;
  public final source:ParameterSource;
  public final formula:Bool;
  public final expression:Null<String>;
  public final canReset:Bool;
  public final control:FieldControl;
}

/** Optional placement, identity, variant and initial assignments for `ComponentAssembly.insertComponent`. */
struct InsertComponentOptions {
  public final id:Null<String> = null;
  public final alias:Null<String> = null;
  public final version:Null<String> = null;
  public final sha256:Null<String> = null;
  public final variantId:Null<String> = null;
  public final x:Float = 0.0;
  public final y:Float = 0.0;
  public final z:Float = 0.0;
  public final yaw:Float = 0.0;
  public final pitch:Float = 0.0;
  public final roll:Float = 0.0;
  public final inputs:Null<Map<String, Value>> = null;
  public final host:Null<Map<String, Value>> = null;
}

/** Optional variant, pose, label, and input bindings for `ComponentAssembly.addComponent`. */
typedef AssemblyComponentOptions = {
  ?variantName:String,
  ?inputs:Map<String, Value>,
  ?label:String,
  ?x:Float,
  ?y:Float,
  ?z:Float,
  ?yaw:Float,
  ?pitch:Float,
  ?roll:Float,
  ?host:Map<String, Value>
}

/** Optional Euler rotation angles in degrees for `ComponentAssembly.setPose`. */
typedef AssemblyPoseRotation = {
  ?yaw:Float,
  ?pitch:Float,
  ?roll:Float
}

/** Optional label, ID, pose clearing, alignment, roll, and offset for `ComponentAssembly.snapMate`. */
typedef AssemblySnapMateOptions = {
  ?label:String,
  ?id:String,
  ?autoClearPose:Bool,
  ?align:String,
  ?roll:Float,
  ?offset:Array<Float>
}

/** Optional kind, metadata, kinematic limits, and alignment for `ComponentAssembly.addMate`. */
typedef AssemblyMateOptions = {
  ?kind:String,
  ?label:String,
  ?id:String,
  ?axis:String,
  ?min:Float,
  ?max:Float,
  ?value:Float,
  ?home:Float,
  ?align:String,
  ?roll:Float,
  ?offset:Array<Float>
}

/** Source and target occurrence port endpoints for a service connection. */
typedef AssemblyConnectionEndpoints = {
  fromInstance:String,
  fromPort:String,
  toInstance:String,
  toPort:String
}

/** Optional length, specification, label, and ID for assembly connections. */
typedef AssemblyConnectionOptions = {
  ?length:String,
  ?lengthMm:Float,
  ?spec:String,
  ?label:String,
  ?id:String
}

/** Optional unit, description, category, occurrence scope, and ID for assembly BOM items. */
typedef AssemblyBomItemOptions = {
  ?unit:String,
  ?description:String,
  ?category:String,
  ?manufacturer:String,
  ?forOccurrence:String,
  ?id:String
}

/** Optional fields for adding a declarative `block "pattern"` into `.assembly.hxon`. */
typedef AssemblyPatternOptions = {
  ?id:String,
  ?label:String,
  ?count:Int,
  ?spacingMm:Float,
  ?axis:Array<Float>,
  ?count2:Int,
  ?spacing2Mm:Float,
  ?axis2:Array<Float>,
  ?centerMm:Array<Float>,
  ?angleStepDeg:Float,
  ?totalAngleDeg:Float,
  ?rotateInstances:Bool,
  ?planeOriginMm:Array<Float>,
  ?planeNormal:Array<Float>,
  ?skip:Array<Int>
}

/** Internal data bundle used to construct an `EvaluatedAssembly`. */
typedef EvaluatedAssemblyData = {
  name:String,
  lengthUnit:String,
  source:String,
  document:Document,
  uses:Array<AssemblyUse>,
  params:Array<AssemblyParam>,
  variants:Array<AssemblyVariant>,
  resolved:Array<ResolvedOccurrence>,
  unresolved:Array<UnresolvedOccurrence>,
  mates:Array<AssemblyMate>,
  ?couples:Array<AssemblyCoupling>,
  connections:Array<AssemblyConnection>,
  bomItems:Array<AssemblyBomItem>,
  ports:Array<AssemblyPromotedPort>,
  ?patterns:Array<BlueprintPattern>,
  diagnostics:Array<ComponentDiagnostic>,
  ?authoredPoses:Map<String, BlueprintPose>,
  ?restPoses:Map<String, BlueprintPose>,
  ?rigidChildren:Map<String, Array<String>>,
  ?resolvedPortFrames:Map<String, Map<String, BlueprintPose>>,
  ?constraintDiagnosis:Null<DiagnosisReport>,
  ?freeDofs:Int,
  ?movableOccurrences:Array<String>,
  ?pendingTopologyMates:Array<String>,
  ?inferredJoints:Array<InferredMateJoint>
}

/** Pure-data evaluated view of a fixed-grammar HXON assembly against a scoped ComponentRegistry. */
class EvaluatedAssembly {
  public final name:String;
  public final lengthUnit:String;
  public final source:String;
  public final document:Document;
  public final uses:ReadonlyArray<AssemblyUse>;
  public final params:ReadonlyArray<AssemblyParam>;
  public final variants:ReadonlyArray<AssemblyVariant>;
  public final resolved:ReadonlyArray<ResolvedOccurrence>;
  public final unresolved:ReadonlyArray<UnresolvedOccurrence>;
  public final mates:ReadonlyArray<AssemblyMate>;
  public final couples:ReadonlyArray<AssemblyCoupling>;
  public final connections:ReadonlyArray<AssemblyConnection>;
  public final bomItems:ReadonlyArray<AssemblyBomItem>;
  public final ports:ReadonlyArray<AssemblyPromotedPort>;
  public final patterns:ReadonlyArray<BlueprintPattern>;
  public final diagnostics:ReadonlyArray<ComponentDiagnostic>;
  public final constraintDiagnosis:Null<DiagnosisReport>;
  public final freeDofs:Int;
  public final movableOccurrences:ReadonlyArray<String>;
  public final pendingTopologyMates:ReadonlyArray<String>;
  public final inferredJoints:ReadonlyArray<InferredMateJoint>;

  final usesByAlias:Map<String, AssemblyUse>;
  final paramsByName:Map<String, AssemblyParam>;
  final paramsById:Map<String, AssemblyParam>;
  final variantsById:Map<String, AssemblyVariant>;
  final resolvedById:Map<String, ResolvedOccurrence>;
  final patternsById:Map<String, BlueprintPattern>;
  internal final unresolvedById:Map<String, UnresolvedOccurrence>;
  internal final authoredPosesById:Map<String, BlueprintPose>;
  internal final restPosesById:Map<String, BlueprintPose>;
  internal final rigidChildrenById:Map<String, Array<String>>;
  internal final resolvedPortFramesByOcc:Map<String, Map<String, BlueprintPose>>;

  internal function new(data:EvaluatedAssemblyData) {
    name = data.name;
    lengthUnit = data.lengthUnit;
    source = data.source;
    document = data.document;
    uses = data.uses;
    params = data.params;
    variants = data.variants;
    resolved = data.resolved;
    unresolved = data.unresolved;
    mates = data.mates;
    couples = data.couples ?? [];
    connections = data.connections;
    bomItems = data.bomItems;
    ports = data.ports;
    patterns = data.patterns ?? [];
    diagnostics = data.diagnostics;
    constraintDiagnosis = data.constraintDiagnosis;
    freeDofs = data.freeDofs ?? 0;
    movableOccurrences = data.movableOccurrences ?? [];
    pendingTopologyMates = data.pendingTopologyMates ?? [];
    inferredJoints = data.inferredJoints ?? [];
    usesByAlias = Map();
    for (u in data.uses) {
      if (!usesByAlias.exists(u.alias)) usesByAlias.set(u.alias, u);
    }
    paramsByName = Map();
    paramsById = Map();
    for (p in data.params) {
      if (!paramsByName.exists(p.name)) paramsByName.set(p.name, p);
      if (p.id != null && !paramsById.exists(p.id)) paramsById.set(p.id, p);
    }
    variantsById = Map();
    for (v in data.variants) {
      if (!variantsById.exists(v.id)) variantsById.set(v.id, v);
    }
    resolvedById = Map();
    for (r in data.resolved) {
      if (!resolvedById.exists(r.id)) resolvedById.set(r.id, r);
    }
    patternsById = Map();
    for (pat in patterns) {
      if (!patternsById.exists(pat.id)) patternsById.set(pat.id, pat);
    }
    unresolvedById = Map();
    for (u in data.unresolved) {
      if (!unresolvedById.exists(u.id)) unresolvedById.set(u.id, u);
    }
    authoredPosesById = Map();
    final authoredPoses = data.authoredPoses;
    if (authoredPoses != null) {
      for (k => p in authoredPoses) authoredPosesById.set(k, p);
    } else {
      for (r in data.resolved) authoredPosesById.set(r.id, r.pose);
    }
    restPosesById = Map();
    final restPoses = data.restPoses;
    if (restPoses != null) {
      for (k => p in restPoses) restPosesById.set(k, p);
    } else {
      for (r in data.resolved) restPosesById.set(r.id, r.pose);
    }
    rigidChildrenById = Map();
    final rigidChildren = data.rigidChildren;
    if (rigidChildren != null) {
      for (k => kids in rigidChildren) rigidChildrenById.set(k, kids.copy());
    }
    resolvedPortFramesByOcc = Map();
    final extraPorts = data.resolvedPortFrames;
    if (extraPorts != null) {
      for (occId => portMap in extraPorts) {
        final copy = Map<String, BlueprintPose>();
        for (portName => pose in portMap) copy.set(portName, pose);
        resolvedPortFramesByOcc.set(occId, copy);
      }
    }
  }

  public function useByAlias(alias:String):Null<AssemblyUse> return usesByAlias.get(alias);

  public function param(name:String):Null<AssemblyParam> return paramsByName.get(name);

  public function paramById(id:String):Null<AssemblyParam> return paramsById.get(id);

  public function variant(id:String):Null<AssemblyVariant> return variantsById.get(id);

  public function pattern(id:String):Null<BlueprintPattern> return patternsById.get(id);

  /** All non-pattern authored occurrences (source components before pattern expansion). */
  public function authoredOccurrences():Array<ResolvedOccurrence>
    return [for (occ in resolved) if (!occ.isPatternInstance) occ];

  /** Expanded pattern occurrences produced by `patternId`. */
  public function patternInstances(patternId:String):Array<ResolvedOccurrence>
    return [for (occ in resolved) if (occ.isPatternInstance && occ.patternId == patternId) occ];

  public function occurrence(id:String):Null<ResolvedOccurrence> return resolvedById.get(id);

  public function unresolvedOccurrence(id:String):Null<UnresolvedOccurrence> return unresolvedById.get(id);

  public function blueprint(id:String):Null<Blueprint> return resolvedById.get(id)?.blueprint;

  public function hash(id:String):Null<String> return resolvedById.get(id)?.hash;

  /** Look up a Stage-2 resolved local port pose (`DatumFrame` or OCCT-resolved `TopologyAnchor`) on `occId`. */
  public function resolvedPortPose(occId:String, portName:String):Null<BlueprintPose> {
    final occ = resolvedById.get(occId);
    if (occ != null) {
      final port = occ.blueprint?.port(portName);
      if (port != null) {
        if (port.anchor is DatumFrame(pose)) return pose;
      }
    }
    return resolvedPortFramesByOcc.get(occId)?.get(portName);
  }

  /**
   * Return a copy of this evaluated assembly with every occurrence placed at its solved all-joints-zero
   * rest pose (`restPosesById`), preserving Stage-2 resolved port frames, couplings, and mate metadata.
   */
  public function atRestPoses():EvaluatedAssembly {
    final restResolved = [for (occ in resolved) occ.withPose(restPosesById.get(occ.id) ?? occ.pose)];
    return EvaluatedAssembly({
      name: name,
      lengthUnit: lengthUnit,
      source: source,
      document: document,
      uses: [for (u in uses) u],
      params: [for (p in params) p],
      variants: [for (v in variants) v],
      resolved: restResolved,
      unresolved: [for (u in unresolved) u],
      mates: [for (m in mates) m],
      couples: [for (c in couples) c],
      connections: [for (c in connections) c],
      bomItems: [for (b in bomItems) b],
      ports: [for (p in ports) p],
      patterns: [for (pat in patterns) pat],
      diagnostics: [for (d in diagnostics) d],
      authoredPoses: authoredPosesById,
      restPoses: restPosesById,
      rigidChildren: rigidChildrenById,
      resolvedPortFrames: resolvedPortFramesByOcc,
      constraintDiagnosis: constraintDiagnosis,
      freeDofs: freeDofs,
      movableOccurrences: [for (id in movableOccurrences) id],
      pendingTopologyMates: [for (id in pendingTopologyMates) id],
      inferredJoints: [for (j in inferredJoints) j]
    });
  }

  /**
   * Begin a pure-data, warm-started constrained viewport drag on `#occId` grabbed at world-space
   * `grabPoint` (assembly length units), honoring all active geometric mates, loops, and joint limits.
   */
  public function beginConstrainedDrag(occId:String, grabPoint:Vec3,
      ?options:AssemblyConstrainedDragOptions):Result<ConstrainedAssemblyDrag, String> {
    return ConstrainedAssemblyDrag.begin(this, occId, grabPoint, options);
  }

  /** Convenience scalar-coordinate overload for `beginConstrainedDrag`. */
  public function beginConstrainedDragAt(occId:String, grabX:Float, grabY:Float, grabZ:Float,
      ?options:AssemblyConstrainedDragOptions):Result<ConstrainedAssemblyDrag, String> {
    return ConstrainedAssemblyDrag.begin(this, occId, Vec3(grabX, grabY, grabZ), options);
  }

  internal function withDragPoses(nextPoses:Map<String, BlueprintPose>,
      nextJointValues:Map<String, Float>):EvaluatedAssembly {
    final baseResolved:Array<ResolvedOccurrence> = [];
    for (occ in resolved) {
      if (occ.isPatternInstance) continue;
      final pose = nextPoses.get(occ.id) ?? occ.pose;
      baseResolved.push(occ.withPose(pose));
    }
    final expanded = if (patterns.length > 0) {
      final diagScratch:Array<ComponentDiagnostic> = [];
      ComponentAssemblyEval.expandPatterns(baseResolved, patterns, diagScratch).resolved;
    } else {
      baseResolved;
    };
    final updatedById = Map<String, ResolvedOccurrence>();
    for (occ in expanded) updatedById.set(occ.id, occ);
    final updatedMates:Array<AssemblyMate> = [];
    for (m in mates) {
      if (m.isKinematic()) {
        final key = ComponentAssemblyEval.mateCanonicalKey(m);
        final nextVal = nextJointValues.get(key);
        if (nextVal != null) {
          updatedMates.push(m.withValue(nextVal));
          continue;
        }
      }
      updatedMates.push(m);
    }
    final portDiagnostics:Array<ComponentDiagnostic> = [];
    final updatedPorts:Array<AssemblyPromotedPort> = [];
    for (p in ports) {
      final resolvedPort = ComponentAssemblyEval.resolvePromotedPort(p.name, p.target, p.offset, updatedById,
        unresolvedById, portDiagnostics, resolvedPortFramesByOcc);
      updatedPorts.push(AssemblyPromotedPort(p.name, p.target, resolvedPort, p.offset));
    }
    return EvaluatedAssembly({
      name: name,
      lengthUnit: lengthUnit,
      source: source,
      document: document,
      uses: [for (u in uses) u],
      params: [for (p in params) p],
      variants: [for (v in variants) v],
      resolved: expanded,
      unresolved: [for (u in unresolved) u],
      mates: updatedMates,
      couples: [for (c in couples) c],
      connections: [for (c in connections) c],
      bomItems: [for (b in bomItems) b],
      ports: updatedPorts,
      patterns: [for (pat in patterns) pat],
      diagnostics: [for (d in diagnostics) d],
      authoredPoses: authoredPosesById,
      restPoses: restPosesById,
      rigidChildren: rigidChildrenById,
      resolvedPortFrames: resolvedPortFramesByOcc,
      constraintDiagnosis: constraintDiagnosis,
      freeDofs: freeDofs,
      movableOccurrences: [for (id in movableOccurrences) id],
      pendingTopologyMates: [for (id in pendingTopologyMates) id],
      inferredJoints: [for (j in inferredJoints) j]
    });
  }

  /**
   * Stage-2 pure-data mate re-solve: merge OCCT-resolved `TopologyAnchor` local port frames
   * (`occId -> portName -> BlueprintPose`) with `DatumFrame` ports, re-run the unified assembly
   * solver from authored poses, clear satisfied `pendingTopologyMates`, and re-evaluate promoted ports.
   */
  public function resolveWithPortFrames(resolvedPortsByOcc:Map<String, Map<String, BlueprintPose>>):Result<EvaluatedAssembly, String> {
    return ComponentAssemblyEval.reSolveWithPortFrames(this, resolvedPortsByOcc);
  }

  public function hasErrors():Bool {
    return diagnostics.any(d -> d.severity == Error);
  }

  /**
   * Aggregate purchasing lines uniformly from BOTH resolved components' `"machinekit.purchasing"` /
   * `"supplykit.item"` facets AND assembly-level `bomItem` blocks, grouping identical part numbers
   * and summing their quantities.
   */
  public function billOfMaterials():Array<BomLine> {
    final byPartNumber = Map<String, {
      partNumber:String,
      description:String,
      quantity:Float,
      unit:String,
      category:String,
      manufacturer:Null<String>,
      sources:Array<String>
    }>();
    final orderedKeys:Array<String> = [];

    function addLine(partNumber:String, description:String, quantity:Float, unit:String, category:String,
        manufacturer:Null<String>, sourceTag:String):Void {
      final pn = partNumber.trim();
      if (pn == "" || !Math.isFinite(quantity) || quantity <= 0.0) return;
      final existing = byPartNumber.get(pn);
      if (existing != null) {
        existing.sources.push(sourceTag);
        final desc = existing.description == "" && description.trim() != "" ? description.trim() : existing.description;
        final mfg = existing.manufacturer == null && manufacturer != null && manufacturer.trim() != ""
          ? manufacturer.trim() : existing.manufacturer;
        byPartNumber.set(pn, {
          partNumber: existing.partNumber,
          description: desc,
          quantity: (existing.quantity + quantity).roundTo(6),
          unit: existing.unit,
          category: existing.category,
          manufacturer: mfg,
          sources: existing.sources
        });
      } else {
        orderedKeys.push(pn);
        final cleanMfg = (manufacturer != null && manufacturer.trim() != "") ? manufacturer.trim() : null;
        byPartNumber.set(pn, {
          partNumber: pn,
          description: description.trim() != "" ? description.trim() : pn,
          quantity: quantity.roundTo(6),
          unit: unit.trim() != "" ? unit.trim() : "ea",
          category: category.trim() != "" ? category.trim() : "component",
          manufacturer: cleanMfg,
          sources: [sourceTag]
        });
      }
    }

    for (occ in resolved) {
      final bp = occ.blueprint;
      if (bp == null) continue;
      for (facet in bp.facets) {
        if (facet.kind != "machinekit.purchasing" && facet.kind != "supplykit.item") continue;
        final pn = facetString(facet, "partNumber") ?? facetString(facet, "sku");
        if (pn == null || pn.trim() == "") continue;
        final desc = facetString(facet, "description")
          ?? (if (occ.label.trim() != "") occ.label else occ.descriptor.label);
        final qty = facetFloat(facet, "quantity") ?? 1.0;
        final unit = facetString(facet, "unit") ?? "ea";
        final cat = facetString(facet, "category") ?? facetString(facet, "policy") ?? "component";
        final mfg = facetString(facet, "manufacturer");
        addLine(pn, desc, qty, unit, cat, mfg, occ.id);
      }
    }

    for (item in bomItems) {
      final tag = item.id ?? item.description;
      addLine(item.partNumber, item.description, item.quantity, item.unit, item.category, item.manufacturer, tag);
    }

    final lines:Array<BomLine> = [];
    for (pn in orderedKeys) {
      final e = byPartNumber.get(pn);
      if (e != null) {
        lines.push(BomLine(e.partNumber, e.description, e.quantity, e.unit, e.category, e.manufacturer, e.sources));
      }
    }
    return lines;
  }

  static function facetString(facet:BlueprintFacet, key:String):Null<String> {
    return switch facet.fields.get(key) {
      case Text(s) if (s.trim() != ""): s.trim();
      default: null;
    };
  }

  static function facetFloat(facet:BlueprintFacet, key:String):Null<Float> {
    return switch facet.fields.get(key) {
      case Number(n, _) if (Math.isFinite(n)): n;
      default: null;
    };
  }

  /**
   * Build structured facets rolling up child purchasing/BOM lines, assembly-level `bomItem`s,
   * and `connection` declarations so parent assemblies automatically roll up BOMs and services.
   */
  public function rollupFacets():Array<BlueprintFacet> {
    final out:Array<BlueprintFacet> = [];
    for (line in billOfMaterials()) {
      final fields = Map<String, Value>();
      fields.set("partNumber", Text(line.partNumber));
      fields.set("description", Text(line.description));
      fields.set("quantity", Number(line.quantity, ""));
      fields.set("unit", Text(line.unit));
      fields.set("category", Text(line.category));
      if (line.manufacturer != null) fields.set("manufacturer", Text(line.manufacturer));
      out.push(BlueprintFacet("machinekit.purchasing", fields));
    }
    for (conn in connections) {
      final fields = Map<String, Value>();
      if (conn.id != null) fields.set("id", Text(conn.id));
      fields.set("label", Text(conn.label));
      fields.set("kind", Text(conn.kind));
      fields.set("from", Text(conn.from));
      fields.set("to", Text(conn.to));
      if (conn.spec != null) fields.set("spec", Text(conn.spec));
      if (conn.length != null) fields.set("length", Number(conn.length, "length"));
      out.push(BlueprintFacet("assembly.connection", fields));
    }
    for (item in bomItems) {
      final fields = Map<String, Value>();
      if (item.id != null) fields.set("id", Text(item.id));
      fields.set("description", Text(item.description));
      fields.set("partNumber", Text(item.partNumber));
      fields.set("quantity", Number(item.quantity, ""));
      fields.set("unit", Text(item.unit));
      fields.set("category", Text(item.category));
      if (item.manufacturer != null) fields.set("manufacturer", Text(item.manufacturer));
      if (item.forOccurrence != null) fields.set("forOccurrence", Text(item.forOccurrence));
      out.push(BlueprintFacet("assembly.bomItem", fields));
    }
    return out;
  }

  /** Project this evaluated assembly as a pure-data SubAssembly Blueprint with promoted ports and rolled-up BOM facets. */
  public function toBlueprint(componentId:String, version:String,
      ?facets:Array<BlueprintFacet>, includeFlexibleMetadata:Bool = false):Blueprint {
    final children:Array<BlueprintChild> = [];
    for (occ in resolved) {
      var hasOverrides = false;
      for (_ in occ.jointOverrides.keys()) {
        hasOverrides = true;
        break;
      }
      final jo:Null<Map<String, Float>> = hasOverrides ? occ.jointOverrides : null;
      children.push(BlueprintChild(occ.id, occ.componentId, occ.version, occ.resolvedInputs, occ.pose, occ.flexible,
        jo));
    }
    final promoted:Array<BlueprintPort> = [];
    for (p in ports) {
      if (p.resolved != null) promoted.push(p.resolved);
    }
    final combinedFacets = rollupFacets();
    if (includeFlexibleMetadata) {
      for (m in mates) {
        if (!m.isKinematic()) continue;
        final toRef = ComponentAssemblyEval.splitPortRef(m.to);
        if (toRef == null) continue;
        final fields = Map<String, Value>();
        fields.set("id", Text(ComponentAssemblyEval.mateCanonicalKey(m)));
        fields.set("label", Text(m.label));
        fields.set("kind", Text(m.kind.trim().toLowerCase()));
        fields.set("from", Text(m.from));
        fields.set("to", Text(m.to));
        fields.set("toOccurrence", Text(toRef.occId));
        fields.set("axis", Text(m.axis));
        fields.set("axisX", Number(m.axisX, ""));
        fields.set("axisY", Number(m.axisY, ""));
        fields.set("axisZ", Number(m.axisZ, ""));
        fields.set("value", Number(m.value, ""));
        fields.set("home", Number(m.home, ""));
        if (m.min != null) fields.set("min", Number(m.min, ""));
        if (m.max != null) fields.set("max", Number(m.max, ""));
        combinedFacets.push(BlueprintFacet("assembly.joint", fields));
      }
    }
    if (facets != null) {
      for (f in facets) combinedFacets.push(f);
    }
    return Blueprint(componentId, version, SubAssembly(children), promoted, combinedFacets, diagnostics, [],
      patterns);
  }

  /**
   * Evaluate a new pure-data `EvaluatedAssembly` with a flexible sub-assembly occurrence's internal
   * joint coordinates overridden independently per instance.
   */
  public function withSubAssemblyJointValues(occId:String, overrides:Map<String, Float>,
      registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
    return ComponentAssemblyEval.withSubAssemblyJointValues(this, occId, overrides, registry);
  }

  /**
   * Evaluate a new pure-data `EvaluatedAssembly` with kinematic joint coordinates overridden by `overrides`
   * (keyed by mate `#id`, target occurrence `toInstance`, or mate label), starting from authored rest poses
   * and propagating forward-kinematics transforms through all downstream occurrences and promoted ports.
   */
  public function withJointValues(overrides:Map<String, Float>,
      registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
    return ComponentAssemblyEval.withJointValues(this, overrides, registry);
  }

  /** Losslessly add a `component` occurrence referencing an existing `use` alias. */
  public function addComponent(id:String, alias:String, ?options:AssemblyComponentOptions):Result<String, String> {
    return ComponentAssembly.addComponent(source, id, alias, options);
  }

  /**
   * Losslessly remove component `#id`. When `pruneReferences` is true (default), also removes mates,
   * connections, promoted ports, and occurrence-scoped `bomItem`s referencing `#id` in one transaction.
   */
  public function removeComponent(id:String, pruneReferences:Bool = true):Result<String, String> {
    return ComponentAssembly.removeComponent(source, id, pruneReferences);
  }

  /** Losslessly update the pose fields (`x`, `y`, `z`, and optional rotation) of component `#occurrenceId`. */
  public function setPose(occurrenceId:String, x:Float, y:Float, z:Float, ?yaw:Float, ?pitch:Float,
      ?roll:Float):Result<String, String> {
    return ComponentAssembly.setPose(source, occurrenceId, x, y, z, {yaw: yaw, pitch: pitch, roll: roll});
  }

  /** Losslessly remove authored pose fields (`x`/`y`/`z`/`yaw`/`pitch`/`roll`) on `#occurrenceId` for auto-solving. */
  public function clearPose(occurrenceId:String):Result<String, String> {
    return ComponentAssembly.clearPose(source, occurrenceId);
  }

  /**
   * Atomically add a `fixed` mate `fromInstance.fromPort -> toInstance.toPort` and clear manual pose fields
   * on `#toInstance` (when `autoClearPose` is true and `#toInstance` is not otherwise constrained) so rigid
   * mate solving immediately snaps `#toInstance` flush onto `fromInstance.fromPort`.
   */
  public function snapMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      ?options:AssemblySnapMateOptions):Result<String, String> {
    return ComponentAssembly.snapMate(source, fromInstance, fromPort, toInstance, toPort, options)
      .map(result -> result.source);
  }

  /** Losslessly add a `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort`. */
  public function addMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      ?options:AssemblyMateOptions):Result<String, String> {
    return ComponentAssembly.addMate(source, fromInstance, fromPort, toInstance, toPort, options)
      .map(result -> result.source);
  }

  /** Losslessly remove the `mate` block at 0-based `index`. */
  public function removeMate(index:Int):Result<String, String> {
    return ComponentAssembly.removeMate(source, index);
  }

  /** Losslessly remove a `mate` block by its `#id`. */
  public function removeMateById(id:String):Result<String, String> {
    return ComponentAssembly.removeMateById(source, id);
  }

  /** Losslessly remove the first `mate` block matching `(fromInstance.fromPort, toInstance.toPort)`. */
  public function removeMateByEndpoints(fromInstance:String, fromPort:String, toInstance:String,
      toPort:String):Result<String, String> {
    return ComponentAssembly.removeMateByEndpoints(source, fromInstance, fromPort, toInstance, toPort);
  }

  /** Losslessly add a `connection` block routing a service between two occurrence ports. */
  public function addConnection(id:String, endpoints:AssemblyConnectionEndpoints, kind:String,
      ?options:AssemblyConnectionOptions):Result<String, String> {
    return ComponentAssembly.addConnectionBetween(source, id, endpoints, kind, options).map(result -> result.source);
  }

  /** Losslessly remove the `connection` block with `#id` (or matching label). */
  public function removeConnection(id:String):Result<String, String> {
    return ComponentAssembly.removeConnection(source, id);
  }

  /** Losslessly add a parts-list-only `bomItem` block (`sku` stored as `partNumber`). */
  public function addBomItem(id:String, sku:String, qty:Float,
      ?options:AssemblyBomItemOptions):Result<String, String> {
    return ComponentAssembly.addBomItem(source, options?.description ?? sku, sku, qty, {
      unit: options?.unit,
      category: options?.category,
      manufacturer: options?.manufacturer,
      forOccurrence: options?.forOccurrence,
      id: id
    }).map(result -> result.source);
  }

  /** Losslessly remove the `bomItem` block with `#id` (or matching label). */
  public function removeBomItem(id:String):Result<String, String> {
    return ComponentAssembly.removeBomItem(source, id);
  }
}

/**
 * Pure-data evaluator, uniform inspector, and source-preserving editor for the fixed ADR-006
 * HXON assembly grammar (`assembly.schema.hxon`). Has zero native CAD and zero MachineKit dependency.
 */
class ComponentAssembly {
  @:processWide("immutable compiled schema constant, never mutated")
  static final parsedSchema = switch Schema.fromType<AssemblySchemaInput>("assembly") {
    case Ok(s): s;
    case Err(error): throw Exception('Invalid AssemblySchemaInput: $error');
  };

  public static function schema():Schema return parsedSchema;

  /** Standard physical units supported in assembly expressions (canonical base units: mm, deg, W, Nm, kPa, rpm, ...). */
  public static function context():Context return QuantityUnits.populateContext(Context());

  /** Canonical suffix (factor = 1.0) for encoding a quantity dimension back to HXON source. */
  public static function canonicalUnit(dimension:String):Null<String> {
    final unit = QuantityUnits.displayUnit(dimension);
    return unit == "" ? null : unit;
  }

  /**
   * Parse, schema-validate and evaluate a fixed-grammar assembly against a scoped ComponentRegistry.
   * Missing packages and duplicate `use` aliases produce structured diagnostics rather than failing open().
   *
   * A `use` may name one body of a multi-body part, `component = "enclosure.part.hxon#lid"`. Each such body is
   * registered in `registry` as a component of its own, so everything that later looks up its ID finds it.
   */
  public static function open(source:String, registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
    registerBodyReferences(source, registry);
    return ComponentAssemblyEval.open(source, registry);
  }

  /** Register the bodies that `use` blocks of `source` name. One that cannot be found is left for `open` to report. */
  static function registerBodyReferences(source:String, registry:ComponentRegistry):Void {
    if (!source.contains("#")) return;
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(_): return;
    };
    for (root in doc.roots) {
      for (block in root.children) {
        if (block.kind != "use") continue;
        final reference = literalText(block, "component") ?? literalText(block, "package");
        if (reference == null || !reference.contains("#")) continue;
        final pin = literalText(block, "version");
        if (registry.has(reference, pin)) continue;
        if (PurePartComponent.resolveReference(registry, reference, pin) is Ok(descriptor))
          _ = registry.register(descriptor);
      }
    }
  }

  static function literalText(block:std.document.Block, field:String):Null<String> {
    return switch block.field(field)?.expression {
      case Text(text) if (text.trim() != ""): text;
      default: null;
    };
  }

  /**
   * Stage-2 pure-data mate re-solve merging OCCT-resolved local `TopologyAnchor` port frames
   * (`occId -> portName -> BlueprintPose`) with `DatumFrame` ports and re-running the mate solver.
   */
  public static function reSolveWithPortFrames(assembly:EvaluatedAssembly,
      extraPortFrames:Map<String, Map<String, BlueprintPose>>):Result<EvaluatedAssembly, String> {
    return ComponentAssemblyEval.reSolveWithPortFrames(assembly, extraPortFrames);
  }

  /**
   * Wrap any `.assembly.hxon` source string as a first-class, pure-data `ComponentDescriptor`
   * (`ComponentSourceKind.Assembly`) evaluated lazily against `registry`.
   *
   * Exported `param` blocks (or all top-level `param` blocks when none set `export = true`) become
   * the descriptor's public `InputSpec`s. `describe()` and `build()` override those parameters,
   * detect recursive cycles cleanly, emit `BlueprintBody.SubAssembly`, transform promoted `port`s
   * into sub-assembly root coordinates, and roll up child purchasing/BOM and connection facets.
   */
  public static function asDescriptor(id:String, version:String, source:String, registry:ComponentRegistry,
      ?label:String):Result<ComponentDescriptor, String> {
    registerBodyReferences(source, registry);
    return ComponentAssemblyEval.asDescriptor(id, version, source, registry, label);
  }

  /** Convenience helper that wraps `.assembly.hxon` via `asDescriptor` and registers it in `registry`. */
  public static function registerSubAssembly(registry:ComponentRegistry, id:String, version:String, source:String,
      ?label:String):Result<ComponentDescriptor, String> {
    registerBodyReferences(source, registry);
    return ComponentAssemblyEval.registerSubAssembly(registry, id, version, source, label);
  }

  /**
   * Apply parameter overrides to top-level `param` blocks in an `.assembly.hxon` source string,
   * preserving comments, formulas, and layout for non-overridden blocks.
   */
  public static function applyParams(source:String, params:Map<String, Value>):Result<String, String> {
    return ComponentAssemblyEdits.applyParams(source, params);
  }

  /**
   * Pure forward-kinematics solver over `prismatic`, `revolute`, and `continuous` mates.
   * Preserves exact authored poses for `fixed` mates and for kinematic mates with `value == 0`.
   */
  public static function applyKinematicMates(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, ?restPoses:Map<String, BlueprintPose>,
      ?jointOverrides:Map<String, Float>, ?rigidChildren:Map<String, Array<String>>):Map<String, BlueprintPose> {
    return ComponentAssemblyEval.applyKinematicMates(resolved, mates, restPoses, jointOverrides, rigidChildren);
  }

  /**
   * Unified insertion path for Code, HxonPart, PinnedAsset and Assembly components.
   * Reuses a matching `use` block if present (or inserts one), then inserts the `component` block losslessly.
   */
  public static function insertComponent(source:String, registry:ComponentRegistry, componentId:String, label:String,
      ?options:InsertComponentOptions):Result<{
        id:String,
        alias:String,
        source:String
      }, String> {
    return ComponentAssemblyEdits.insertComponent(source, registry, componentId, label, options);
  }

  /**
   * Losslessly add a `component` occurrence referencing an already-declared `use` alias,
   * preserving surrounding formatting and comments.
   */
  public static function addComponent(source:String, id:String, alias:String,
      ?options:AssemblyComponentOptions):Result<String, String> {
    return ComponentAssemblyEdits.addComponent(source, id, alias, options);
  }

  /** Losslessly add a declarative `pattern` block (`"linear"`, `"circular"`, or `"mirror"`). */
  public static function addPattern(source:String, kind:String, sourceOccId:String,
      ?options:AssemblyPatternOptions):Result<{
        id:String,
        source:String
      }, String> {
    return ComponentAssemblyEdits.addPattern(source, kind, sourceOccId, options);
  }

  /** Losslessly remove a declarative `pattern` block by its `#id` (or matching label). */
  public static function removePattern(source:String, id:String):Result<String, String> {
    return ComponentAssemblyEdits.removePattern(source, id);
  }

  /** Losslessly toggle `flexible = true|false` on a sub-assembly component occurrence. */
  public static function setFlexible(source:String, occurrenceId:String, flexible:Bool):Result<String, String> {
    return ComponentAssemblyEdits.setFlexible(source, occurrenceId, flexible);
  }

  /** Losslessly persist per-instance `joint_overrides` (and `flexible = true`) on a sub-assembly occurrence. */
  public static function setJointOverrides(source:String, occurrenceId:String,
      overrides:Map<String, Float>):Result<String, String> {
    return ComponentAssemblyEdits.setJointOverrides(source, occurrenceId, overrides);
  }

  /**
   * Losslessly remove component `#id` from `source`.
   * When `pruneReferences` is true (default), also removes any `mate`, `connection`, promoted `port`,
   * and occurrence-scoped `bomItem` blocks that reference `#id` in one atomic transaction so no
   * dangling references remain. Set `pruneReferences = false` to remove only the component block.
   */
  public static function removeComponent(source:String, id:String, pruneReferences:Bool = true):Result<String, String> {
    return ComponentAssemblyEdits.removeComponent(source, id, pruneReferences);
  }

  /**
   * Losslessly update the pose fields (`x`, `y`, `z`, and optional `yaw`/`pitch`/`roll`) on component `#occurrenceId`.
   */
  public static function setPose(source:String, occurrenceId:String, x:Float, y:Float, z:Float,
      ?rotation:AssemblyPoseRotation):Result<String, String> {
    return ComponentAssemblyEdits.setPose(source, occurrenceId, x, y, z, rotation);
  }

  /**
   * Losslessly remove authored `x`/`y`/`z`/`yaw`/`pitch`/`roll` fields from component `#occurrenceId`
   * so the rigid port-to-port mate solver (`solveRigidMates`) owns its placement.
   */
  public static function clearPose(source:String, occurrenceId:String):Result<String, String> {
    return ComponentAssemblyEdits.clearPose(source, occurrenceId);
  }

  /**
   * Atomically insert a `fixed` mate `fromInstance.fromPort -> toInstance.toPort` and clear manual pose fields
   * on `#toInstance` (when `autoClearPose` is true and `#toInstance` is not already constrained by another mate),
   * so `solveRigidMates` immediately snaps `#toInstance` flush onto `fromInstance.fromPort` with 0.000mm gap.
   */
  public static function snapMate(source:String, fromInstance:String, fromPort:String, toInstance:String,
      toPort:String, ?options:AssemblySnapMateOptions):Result<{
        id:String,
        source:String,
        poseCleared:Bool
      }, String> {
    return ComponentAssemblyEdits.snapMate(source, fromInstance, fromPort, toInstance, toPort, options);
  }

  /**
   * Losslessly persist kinematic joint `value` overrides (keyed by mate `#id`, target occurrence, or label)
   * into the `.assembly.hxon` source with canonical units (`mm` for prismatic, `deg` for revolute/continuous).
   */
  public static function setMateValues(source:String, overrides:Map<String, Float>):Result<String, String> {
    return ComponentAssemblyEdits.setMateValues(source, overrides);
  }

  /**
   * Losslessly insert a `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort`.
   */
  public static function addMate(source:String, fromInstance:String, fromPort:String, toInstance:String,
      toPort:String, ?options:AssemblyMateOptions):Result<{
        id:String,
        source:String
      }, String> {
    return ComponentAssemblyEdits.addMate(source, fromInstance, fromPort, toInstance, toPort, options);
  }

  /** Losslessly remove the `mate` block at 0-based `index` (matching `EvaluatedAssembly.mates[index]`). */
  public static function removeMate(source:String, index:Int):Result<String, String> {
    return ComponentAssemblyEdits.removeMate(source, index);
  }

  /** Losslessly remove the `mate` block with `#id`. */
  public static function removeMateById(source:String, id:String):Result<String, String> {
    return ComponentAssemblyEdits.removeMateById(source, id);
  }

  /** Losslessly remove the first `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort`. */
  public static function removeMateByEndpoints(source:String, fromInstance:String, fromPort:String,
      toInstance:String, toPort:String):Result<String, String> {
    return ComponentAssemblyEdits.removeMateByEndpoints(source, fromInstance, fromPort, toInstance, toPort);
  }

  /**
   * Losslessly add a `connection` block by explicit `(id, endpoints, kind, ?options)`.
   * Accepts physical length strings like `"3000mm"`, `"2.5m"`, `"12in"`, or plain numbers in mm.
   */
  public static function addConnectionBetween(source:String, id:String, endpoints:AssemblyConnectionEndpoints,
      kind:String, ?options:AssemblyConnectionOptions):Result<{
        id:String,
        source:String
      }, String> {
    return ComponentAssemblyEdits.addConnectionBetween(source, id, endpoints, kind, options);
  }

  /** Losslessly remove a `connection` block by `#id` (or matching label when un-ID'd). */
  public static function removeConnection(source:String, id:String):Result<String, String> {
    return ComponentAssemblyEdits.removeConnection(source, id);
  }

  /** Losslessly remove a `bomItem` block by `#id` (or matching label when un-ID'd). */
  public static function removeBomItem(source:String, id:String):Result<String, String> {
    return ComponentAssemblyEdits.removeBomItem(source, id);
  }

  /** Parse a positive length quantity string (`"3000mm"`, `"2.5m"`, `"15cm"`, `"12in"`, `"2ft"`, or `"500"`) into mm. */
  public static function parseLengthMm(text:String):Result<Float, String> {
    return ComponentAssemblyEdits.parseLengthMm(text);
  }

  /**
   * Edit or reset a parameter assignment (`set` block) on a `component` occurrence or `variant`.
   * - Passing `null` removes the local `set` block (resetting to inherited/default).
   * - Passing `Value.Nil` writes an explicit `value = null` pin.
   * - Equal-value pins are always preserved as authored `set` blocks.
   * - Refuses to overwrite or reset an existing formula expression.
   */
  public static function setInput(source:String, targetId:String, paramName:String,
      value:Null<Value>):Result<String, String> {
    return ComponentAssemblyEdits.setInput(source, targetId, paramName, value);
  }

  /** Edit or reset a `host` input binding on a `component` occurrence. */
  public static function setHostInput(source:String, occurrenceId:String, hostName:String,
      value:Null<Value>):Result<String, String> {
    return ComponentAssemblyEdits.setHostInput(source, occurrenceId, hostName, value);
  }

  /**
   * Losslessly insert a `connection` block routing a service (hose, cable, air line, signal)
   * between two occurrence ports in `<occurrenceId>.<portName>` form.
   */
  public static function addConnection(source:String, label:String, kind:String, from:String, to:String,
      ?options:AssemblyConnectionOptions):Result<{
        id:String,
        source:String
      }, String> {
    return ComponentAssemblyEdits.addConnection(source, label, kind, from, to, options);
  }

  /**
   * Losslessly insert a parts-list-only `bomItem` block (consumables, bulk items, spares with no 3D geometry).
   */
  public static function addBomItem(source:String, description:String, partNumber:String, quantity:Float = 1.0,
      ?options:AssemblyBomItemOptions):Result<{
        id:String,
        source:String
      }, String> {
    return ComponentAssemblyEdits.addBomItem(source, description, partNumber, quantity, options);
  }

  /**
   * Fork a shared `variant` referenced by `occurrenceId` into a new `variant` `#newVariantId`,
   * preserving all variant formulas verbatim and retaining all local overrides, hosts, mates and IDs on the occurrence.
   */
  public static function makeUnique(source:String, occurrenceId:String, newVariantId:String,
      label:String):Result<String, String> {
    return ComponentAssemblyEdits.makeUnique(source, occurrenceId, newVariantId, label);
  }

  /**
   * Uniform inspector view across all component kinds (`Code`, `HxonPart`, `PinnedAsset`, `Assembly`),
   * unresolved missing-package occurrences, and shared `variant` blocks.
   */
  public static function inspect(assembly:EvaluatedAssembly,
      targetId:String):Result<Array<AssemblyParameterState>, String> {
    final resolved = assembly.occurrence(targetId);
    if (resolved != null) return Ok(inspectResolvedOccurrence(assembly, resolved));

    final unresolved = assembly.unresolvedOccurrence(targetId);
    if (unresolved != null) return Ok(inspectUnresolvedOccurrence(assembly, unresolved));

    final variant = assembly.variant(targetId);
    if (variant != null) return Ok(inspectVariant(assembly, variant));

    return Err('Unknown component or variant #$targetId');
  }

  public static function inspectParam(assembly:EvaluatedAssembly, targetId:String,
      paramName:String):Result<AssemblyParameterState, String> {
    final states = try inspect(assembly, targetId);
    for (state in states) {
      if (state.spec.name == paramName) return Ok(state);
    }
    return Err('Unknown parameter "$paramName" on #$targetId');
  }

  static function inspectResolvedOccurrence(assembly:EvaluatedAssembly,
      occ:ResolvedOccurrence):Array<AssemblyParameterState> {
    final variant = occ.variantId == null ? null : assembly.variant(occ.variantId);
    final result:Array<AssemblyParameterState> = [];
    for (spec in occ.descriptor.inputs) {
      final local = occ.authoredInputs.get(spec.name);
      final inherited = local == null ? variant?.authoredInputs?.get(spec.name) : null;
      final source:ParameterSource = if (local != null) Authored
        else if (inherited != null && occ.variantId != null) Inherited(occ.variantId)
        else SchemaDefault;
      final formula = local?.formula ?? inherited?.formula ?? false;
      final expr:Null<String> = local?.expression ?? inherited?.expression;
      final variantHasFallback = variant != null && variant.authoredInputs.exists(spec.name);
      final resettable = variantHasFallback || spec.defaultValue != null || !spec.required;
      final canReset = local != null && !local.formula && resettable;
      final value = occ.resolvedInputs.get(spec.name) ?? spec.defaultValue ?? Value.Nil;
      final control = occ.interfaceState.controls.get(spec.name)
        ?? FieldControl(spec.hints, true, true, spec.defaultValue);
      result.push(AssemblyParameterState(spec, value, source, formula, expr, canReset, control));
    }
    return result;
  }

  static function inspectUnresolvedOccurrence(assembly:EvaluatedAssembly,
      occ:UnresolvedOccurrence):Array<AssemblyParameterState> {
    final variant = occ.variantId == null ? null : assembly.variant(occ.variantId);
    final names = Map<String, Bool>();
    for (k in occ.authoredInputs.keys()) names.set(k, true);
    if (variant != null) {
      for (k in variant.authoredInputs.keys()) names.set(k, true);
    }
    final sorted = [for (k in names.keys()) k];
    sorted.sort((a, b) -> std.Comparison.compare(a, b));
    final result:Array<AssemblyParameterState> = [];
    for (name in sorted) {
      final local = occ.authoredInputs.get(name);
      final inherited = local == null ? variant?.authoredInputs?.get(name) : null;
      final source:ParameterSource = if (local != null) Authored else if (occ.variantId != null)
        Inherited(occ.variantId) else SchemaDefault;
      final value = local?.value ?? inherited?.value ?? Value.Nil;
      final formula = local?.formula ?? inherited?.formula ?? false;
      final expr:Null<String> = local?.expression ?? inherited?.expression;
      final canReset = local != null && !local.formula;
      final spec = InputSpec(name, "Any");
      final control = FieldControl(ParameterHints(), true, true, null);
      result.push(AssemblyParameterState(spec, value, source, formula, expr, canReset, control));
    }
    return result;
  }

  static function inspectVariant(assembly:EvaluatedAssembly,
      variant:AssemblyVariant):Array<AssemblyParameterState> {
    final useEntry = assembly.useByAlias(variant.alias);
    final descriptor = useEntry?.descriptor;
    if (descriptor == null) {
      final sorted = ComponentAssemblyEdits.sortedKeys(variant.authoredInputs);
      final result:Array<AssemblyParameterState> = [];
      for (name in sorted) {
        final local = variant.authoredInputs.get(name);
        if (local == null) continue;
        final spec = InputSpec(name, "Any");
        final control = FieldControl(ParameterHints(), true, true, null);
        result.push(AssemblyParameterState(spec, local.value, Authored, local.formula, local.expression,
          !local.formula, control));
      }
      return result;
    }

    final resolvedInputs = Map<String, Value>();
    for (spec in descriptor.inputs) {
      final local = variant.authoredInputs.get(spec.name);
      if (local != null) resolvedInputs.set(spec.name, local.value);
      else if (spec.defaultValue != null) resolvedInputs.set(spec.name, spec.defaultValue);
    }
    final state = descriptor.describe(resolvedInputs, Map());
    final result:Array<AssemblyParameterState> = [];
    for (spec in descriptor.inputs) {
      final local = variant.authoredInputs.get(spec.name);
      final source:ParameterSource = local != null ? Authored : SchemaDefault;
      final value = resolvedInputs.get(spec.name) ?? spec.defaultValue ?? Value.Nil;
      final formula = local != null && local.formula;
      final expr = local?.expression;
      final resettable = spec.defaultValue != null || !spec.required;
      final canReset = local != null && !local.formula && resettable;
      final control = state.controls.get(spec.name) ?? FieldControl(spec.hints, true, true, spec.defaultValue);
      result.push(AssemblyParameterState(spec, value, source, formula, expr, canReset, control));
    }
    return result;
  }

  /** Encode any evaluated HXON Value (scalars, quantities, null, lists, records) as valid HXON source text. */
  public static function encodeValue(value:Value):Result<String, String> {
    return ComponentAssemblyEdits.encodeValue(value);
  }
}
