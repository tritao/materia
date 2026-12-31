package materia.cad.blueprint.commands;

import haxeon.mcp.CommandError;
import std.rpc.ServiceDispatch;

/** Parameter override entry (`name` = top-level param or `<occurrenceId>.<inputName>`, `value` = HXON expression). */
@:wire struct BlueprintParamOverride {
  @:minLength(1) public final name:String;
  @:minLength(1) public final value:String;
}

/** 3D point or size vector in millimetres. */
@:wire struct BlueprintVec3 {
  public final x:Float;
  public final y:Float;
  public final z:Float;
}

/** Axis-aligned 3D bounding box in millimetres. */
@:wire struct BlueprintBounds {
  public final min:BlueprintVec3;
  public final max:BlueprintVec3;
  public final size:BlueprintVec3;
}

/** Rigid world-space placement frame of an occurrence (origin in mm + orthonormal axes). */
@:wire struct BlueprintPoseSummary {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final xx:Float;
  public final xy:Float;
  public final xz:Float;
  public final yx:Float;
  public final yy:Float;
  public final yz:Float;
  public final zx:Float;
  public final zy:Float;
  public final zz:Float;
}

/** Lockfile verification summary returned by `blueprint.check`. */
@:wire struct BlueprintLockfileSummary {
  public final status:String;
  public final path:Null<String>;
  public final ok:Bool;
  public final findings:Array<String>;
}

/** One detected overlap between two resolved occurrences. */
@:wire struct BlueprintOverlapSummary {
  public final a:String;
  public final b:String;
  public final volume_mm3:Float;
  public final allowed_volume_mm3:Float;
}

/** One diagnostic emitted by `BlueprintIntegrity`. */
@:wire struct BlueprintIntegrityFinding {
  public final code:String;
  public final subject:String;
  public final message:String;
}

/** Static rest-interference and fixed-mate support report from `BlueprintIntegrity.check`. */
@:wire struct BlueprintIntegritySummary {
  public final ok:Bool;
  public final occurrences_checked:Int;
  public final overlap_count:Int;
  public final overlaps:Array<BlueprintOverlapSummary>;
  public final mate_contact_count:Int;
  public final fixed_mates_touching:Bool;
  public final errors:Array<BlueprintIntegrityFinding>;
  public final warnings:Array<String>;
}

/** Full-stroke kinematic clearance report from `BlueprintIntegrity.checkSweep`. */
@:wire struct BlueprintSweepSummary {
  public final ran:Bool;
  public final ok:Bool;
  public final joints_swept:Int;
  public final samples_checked:Int;
  public final collision_count:Int;
  public final errors:Array<BlueprintIntegrityFinding>;
}

/** Parameters for `blueprint.check`. Provide either `path` or `source`. */
@:wire struct BlueprintCheckRequest {
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  @:minLength(1) public final source_path:Null<String> = null;
  public final params:Null<Array<BlueprintParamOverride>> = null;
  public final sweep_samples:Null<Int> = null;
  public final floor_z:Null<Float> = null;
}

/** Structured verification result returned by `blueprint.check`. */
@:wire struct BlueprintCheckResult {
  public final kind:String;
  public final path:Null<String>;
  public final assembly:String;
  public final valid:Bool;
  public final occurrences:Int;
  public final unresolved:Int;
  public final compiled:Int;
  public final lockfile:BlueprintLockfileSummary;
  public final integrity:BlueprintIntegritySummary;
  public final sweep:BlueprintSweepSummary;
  public final error:Null<String>;
}

/** One typed assembly-level parameter entry returned by `blueprint.inspect`. */
@:wire struct BlueprintParamInfo {
  public final name:String;
  public final id:Null<String>;
  public final value:String;
  public final numericValue:Null<Float>;
  public final type:String;
  public final unit:Null<String>;
  public final exported:Bool;
  public final formula:Bool;
  public final expression:Null<String>;
  public final min:Null<Float>;
  public final max:Null<Float>;
  public final step:Null<Float>;
}

/** One `variant` preset an assembly declares. */
@:wire struct BlueprintVariantInfo {
  public final id:String;
  public final label:String;
  /** The `use` alias the preset applies to. */
  public final of:String;
}

/** A component that could not be resolved. */
@:wire struct BlueprintUnresolvedInfo {
  public final id:String;
  public final component:String;
  public final message:String;
}

/** One routed service connection entry returned by `blueprint.inspect`. */
@:wire struct BlueprintConnectionInfo {
  public final id:Null<String>;
  public final label:String;
  public final kind:String;
  public final from:String;
  public final to:String;
  public final spec:Null<String>;
  public final lengthMm:Null<Float>;
}

/** The `summary` section of `blueprint.inspect`. */
@:wire struct BlueprintSummaryInfo {
  public final id:String;
  public final name:String;
  public final lengthUnit:String;
  public final resolvedCount:Int;
  public final unresolvedCount:Int;
  public final unresolved:Array<BlueprintUnresolvedInfo>;
  /** Evaluation errors and compile failures; empty for a sound assembly. */
  public final diagnostics:Array<String>;
  public final parameters:Array<BlueprintParamInfo>;
  public final variants:Array<BlueprintVariantInfo>;
  public final bounds:Null<BlueprintBounds>;
  public final fixedMates:Int;
  public final connections:Array<BlueprintConnectionInfo>;
  public final promotedPorts:Array<String>;
}

/** One resolved occurrence of the `poses` section of `blueprint.inspect`. */
@:wire struct BlueprintOccurrenceInfo {
  public final id:String;
  public final label:String;
  public final componentId:String;
  /** The body of a multi-body part this occurrence places, such as `lid`. */
  public final bodyName:Null<String>;
  public final version:String;
  public final sourceKind:String;
  public final positionMm:Array<Float>;
  /** World orientation `[x, y, z, w]`; for a mirrored instance, that of the rotation left after flipping local Z. */
  public final quaternion:Array<Float>;
  public final mirrored:Bool;
  public final bounds:Null<BlueprintBounds>;
  public final ports:Array<String>;
}

/** One end of a mate, with how its port's `TopologyAnchor` resolved. */
@:wire struct BlueprintMateEnd {
  public final occurrence:String;
  public final port:String;
  /** `ResolvedExact`, `ResolvedAlias`, `ResolvedRelative`, `ResolvedGeometric`, `Ambiguous` or `Missing`. */
  public final status:String;
  public final problem:Null<String>;
}

/** One entry of the `mates` section of `blueprint.inspect`. */
@:wire struct BlueprintMateInfo {
  public final id:Null<String>;
  public final label:String;
  public final kind:String;
  public final from:BlueprintMateEnd;
  public final to:BlueprintMateEnd;
  /** Relative degrees of freedom this mate alone leaves; null for an unknown kind. */
  public final dof:Null<Int>;
}

/** Mass of one occurrence, sub-assembly children included. */
@:wire struct BlueprintOccurrenceMass {
  public final id:String;
  public final componentId:String;
  /** The heaviest material in the occurrence; null when unspecified. */
  public final material:Null<String>;
  public final massKg:Float;
  public final volumeMm3:Float;
}

/** The `mass` section of `blueprint.inspect`. */
@:wire struct BlueprintMassInfo {
  public final totalMassKg:Float;
  public final totalVolumeMm3:Float;
  public final centerOfGravityMm:Array<Float>;
  /** Principal moments about the centre of gravity. */
  public final principalInertiaKgM2:Array<Float>;
  public final occurrences:Array<BlueprintOccurrenceMass>;
}

/** Identical occurrences of one component in one material. */
@:wire struct BlueprintBomLine {
  public final componentId:String;
  public final material:Null<String>;
  public final quantity:Int;
  public final unitMassKg:Float;
  public final totalMassKg:Float;
  public final occurrences:Array<String>;
}

/** One aggregated purchasing line, from component facets and `bomItem` blocks. */
@:wire struct BlueprintBomRowInfo {
  public final partNumber:String;
  public final description:String;
  public final quantity:Float;
  public final unit:String;
  public final bomUnit:String;
  public final category:String;
  public final manufacturer:Null<String>;
  public final componentId:Null<String>;
  public final version:Null<String>;
  public final sources:Array<String>;
}

/** The `bom` section of `blueprint.inspect`. */
@:wire struct BlueprintBomInfo {
  public final lines:Array<BlueprintBomLine>;
  public final purchasing:Array<BlueprintBomRowInfo>;
}

/** Contact between the two occurrences of a fixed mate. */
@:wire struct BlueprintContactInfo {
  public final mate:String;
  public final from:String;
  public final to:String;
  public final distanceMm:Float;
  public final touching:Bool;
}

/** The `clashes` section of `blueprint.inspect`: rest interference and clearance from `BlueprintIntegrity`. */
@:wire struct BlueprintClashInfo {
  public final ok:Bool;
  public final overlaps:Array<BlueprintOverlapSummary>;
  public final mateContacts:Array<BlueprintContactInfo>;
  public final errors:Array<BlueprintIntegrityFinding>;
  public final warnings:Array<String>;
}

/** One entry of the `joints` section of `blueprint.inspect`. */
@:wire struct BlueprintJointInfo {
  public final id:String;
  public final label:String;
  public final type:String;
  public final parent:String;
  public final parentPort:String;
  public final child:String;
  public final childPort:String;
  public final axis:String;
  public final axisVector:Array<Float>;
  public final min:Null<Float>;
  public final max:Null<Float>;
  public final value:Float;
  public final home:Float;
  public final unit:String;
}

/** Parameters for `blueprint.inspect`. Provide either `path` or `source`. */
@:wire struct BlueprintInspectRequest {
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  /** Where `source` would live, so that sibling parts and sub-assemblies resolve. */
  @:minLength(1) public final sourcePath:Null<String> = null;
  public final params:Null<Array<BlueprintParamOverride>> = null;
  /** `summary`, `poses`, `mates`, `mass`, `bom`, `clashes`, `joints`; `summary`, `poses`, `mates` when left out. */
  public final include:Null<Array<String>> = null;
  /** The `#id` or label of a `variant`, applied to every occurrence of its alias. */
  @:minLength(1) public final variant:Null<String> = null;
}

/** Result of `blueprint.inspect`; a section that was not asked for is null. */
@:wire struct BlueprintInspectResult {
  public final kind:String;
  public final path:Null<String>;
  public final summary:Null<BlueprintSummaryInfo>;
  public final poses:Null<Array<BlueprintOccurrenceInfo>>;
  public final mates:Null<Array<BlueprintMateInfo>>;
  public final mass:Null<BlueprintMassInfo>;
  public final bom:Null<BlueprintBomInfo>;
  public final clashes:Null<BlueprintClashInfo>;
  public final joints:Null<Array<BlueprintJointInfo>>;
}

/** Parameters for `blueprint.edit`. Provide either `path` or `source`; other fields belong to one `mode`. */
@:wire struct BlueprintEditRequest {
  @:pattern("^(insert|add_mate|add_pattern|set_param|set_material)$") public final mode:String;
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  @:minLength(1) public final sourcePath:Null<String> = null;
  /** Write the edited text to `path`, if it validates. */
  public final write:Bool = false;
  /** `insert`: the registry component to place. */
  @:minLength(1) public final componentId:Null<String> = null;
  /** `insert`, `add_mate`, `add_pattern`: the new block's `#id`. `set_material`: the occurrence to change. */
  @:minLength(1) public final id:Null<String> = null;
  /** `insert`, `add_mate`, `add_pattern`: the new block's label. */
  @:minLength(1) public final label:Null<String> = null;
  /** `insert`: placement. */
  public final positionMm:Null<Array<Float>> = null;
  /** `insert`: component inputs as HXON expressions, such as `600mm`. */
  public final inputs:Null<Array<BlueprintParamOverride>> = null;
  /**
   * `add_mate`: `fixed`, `coaxial`, `planar`, `parallel`, `perpendicular`, `distance`, `angle`, `revolute` or
   * `prismatic`. `add_pattern`: `linear`, `circular`, `grid` or `mirror`.
   */
  @:minLength(1) public final kind:Null<String> = null;
  @:minLength(1) public final fromInstance:Null<String> = null;
  @:minLength(1) public final fromPort:Null<String> = null;
  @:minLength(1) public final toInstance:Null<String> = null;
  @:minLength(1) public final toPort:Null<String> = null;
  /** `add_mate`: the distance of a `distance` mate, or else the offset along the port's Z. */
  public final offsetMm:Null<Float> = null;
  /** `add_mate`: the angle of an `angle` mate, or else the roll about the port's Z. */
  public final angleDeg:Null<Float> = null;
  /** `add_mate` `revolute` or `prismatic`: the joint axis. */
  @:pattern("^-?[xyz]$") public final mateAxis:Null<String> = null;
  /** `add_mate` `revolute` or `prismatic`: joint limits in degrees or millimetres. */
  public final min:Null<Float> = null;
  public final max:Null<Float> = null;
  /** `add_pattern`: the occurrence to repeat. */
  @:minLength(1) public final sourceOccurrence:Null<String> = null;
  /** `add_pattern` `linear`, `grid` and `circular`: instances, the original included. */
  @:min(2) public final count:Null<Int> = null;
  public final spacingMm:Null<Float> = null;
  /** `add_pattern` `linear`, `grid` and `circular`: direction or rotation axis. */
  public final axis:Null<Array<Float>> = null;
  /** `add_pattern` `grid`: the second direction. */
  @:min(2) public final count2:Null<Int> = null;
  public final spacing2Mm:Null<Float> = null;
  public final axis2:Null<Array<Float>> = null;
  /** `add_pattern` `circular`. */
  public final centerMm:Null<Array<Float>> = null;
  public final totalAngleDeg:Null<Float> = null;
  /** `add_pattern` `mirror`. */
  public final planeOriginMm:Null<Array<Float>> = null;
  public final planeNormal:Null<Array<Float>> = null;
  /** `set_param`: the assembly `param`. */
  @:minLength(1) public final name:Null<String> = null;
  /** `set_param`: its new value, as an HXON expression. */
  @:minLength(1) public final value:Null<String> = null;
  /** `set_material`: a material ID or alias of the built-in library. */
  @:minLength(1) public final material:Null<String> = null;
}

/** Result of `blueprint.edit`. When `ok` is false the edited `source` does not validate and nothing was written. */
@:wire struct BlueprintEditResult {
  public final ok:Bool;
  public final mode:String;
  /** The `#id` of the block added or changed. */
  public final id:Null<String>;
  public final source:String;
  public final wrotePath:Null<String>;
  public final resolvedCount:Int;
  public final unresolvedCount:Int;
  public final diagnostics:Array<String>;
}

/** Metadata for one exported artifact file. */
@:wire struct BlueprintExportFileInfo {
  public final format:String;
  public final path:String;
  public final byteSize:Int;
  public final triangleCount:Int;
  public final bomLineCount:Int;
  public final bodyCount:Int;
  public final jointCount:Int;
}

/** Parameters for `blueprint.export`. Provide `path` or `source`. */
@:wire struct BlueprintExportRequest {
  @:pattern("^(step|stl|bom_json|bom_csv|mjcf|drawing_pdf|drawing_svg|drawing_dxf|render_png|bundle)$") public final format:String;
  /** Destination file, or directory when `format` is `bundle`. */
  @:minLength(1) public final outputPath:String;
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  @:minLength(1) public final sourcePath:Null<String> = null;
  @:minLength(1) public final variant:Null<String> = null;
  public final params:Null<Array<BlueprintParamOverride>> = null;
  public final linearDeflection:Null<Float> = null;
  public final overwrite:Bool = true;
  /** `render_png`: image width in pixels (default 960). */
  @:min(160) @:max(4096) public final width:Null<Int> = null;
  /** `render_png`: image height in pixels (default 720). */
  @:min(120) @:max(4096) public final height:Null<Int> = null;
  /** `render_png`: view list (default `["front", "top", "right", "iso"]`). */
  public final views:Null<Array<String>> = null;
  /** `render_png`: custom single-view camera azimuth in degrees. */
  public final azimuthDeg:Null<Float> = null;
  /** `render_png`: custom single-view camera elevation in degrees. */
  public final elevationDeg:Null<Float> = null;
  /** `render_png`: optional section-cut axis (`x`, `y`, `z`, `-x`, `-y`, `-z`). */
  @:pattern("^-?[xyz]$") public final sectionAxis:Null<String> = null;
  /** `render_png`: optional section-plane offset along `sectionAxis` in mm (defaults to assembly centre). */
  public final sectionOffsetMm:Null<Float> = null;
  /** `render_png`: overlay crisp depth-buffered B-Rep edges (default true). */
  public final showEdges:Null<Bool> = null;
  /** `render_png`: draw RGB orientation triad axes in each panel corner (default true). */
  public final showAxes:Null<Bool> = null;
  /** `render_png`: draw view title labels in each panel corner (default true). */
  public final showLabels:Null<Bool> = null;
  /** `render_png`: backdrop theme (`light` or `dark`, default `light`). */
  @:pattern("^(light|dark)$") public final background:Null<String> = null;
  /** `render_png`: render backend (`auto`, `gpu`, or `cpu`, default `auto`). */
  @:pattern("^(auto|gpu|cpu)$") public final backend:Null<String> = null;
  /** `render_png`: use a 35 deg perspective camera instead of orthographic projection (default false). */
  public final perspective:Null<Bool> = null;
  /** `render_png`: show infinite z=0 workplane grid on perspective GPU views (default false). */
  public final showGrid:Null<Bool> = null;
  /** `render_png`, `drawing_*`, and `bundle`: exploded-view separation, 0 (assembled, default) to 1. */
  @:min(0) @:max(1) public final explode:Null<Float> = null;
  /** `render_png`, `drawing_*`, and `bundle`: how to explode (`radial` or `mate_axis`, default `mate_axis`). */
  @:pattern("^(radial|mate_axis)$") public final explodeMode:Null<String> = null;
  /** `drawing_*` and `bundle`: balloon the parts-list items (default true). */
  public final autoBalloons:Null<Bool> = null;
}

/** Structured result returned by `blueprint.export`. */
@:wire struct BlueprintExportResult {
  public final kind:String;
  public final format:String;
  public final assembly:String;
  public final slug:String;
  public final outputPath:String;
  public final occurrenceCount:Int;
  public final byteSize:Int;
  public final triangleCount:Int;
  public final bomLineCount:Int;
  public final bodyCount:Int;
  public final jointCount:Int;
  public final files:Array<BlueprintExportFileInfo>;
  public final width:Null<Int> = null;
  public final height:Null<Int> = null;
  public final views:Null<Array<String>> = null;
}

/** Travel to sweep for one joint instead of its declared limits, in mm or degrees. */
@:wire struct BlueprintJointRange {
  /** The mate `#id`, target occurrence or label. */
  @:minLength(1) public final joint:String;
  public final min:Float;
  public final max:Float;
}

/** One joint's coordinate in a sampled pose, in mm or degrees. */
@:wire struct BlueprintJointCoordinate {
  public final joint:String;
  public final value:Float;
}

/** Two occurrences that interfere in at least one sampled pose. */
@:wire struct BlueprintDynamicClash {
  public final a:String;
  public final b:String;
  /** The first colliding pose in sample order. */
  public final firstClashQ:Array<BlueprintJointCoordinate>;
  /** The sampled pose with the largest shared volume. */
  public final worstClashQ:Array<BlueprintJointCoordinate>;
  public final maxOverlapVolumeMm3:Float;
  public final clashSampleCount:Int;
  /** Clear at the home pose, colliding somewhere in the travel. */
  public final midStrokeOnly:Bool;
}

/** Quasi-static sizing of the actuator of one joint, over the sampled poses. */
@:wire struct BlueprintActuatorLoadInfo {
  public final jointId:String;
  public final kind:String;
  /** The joint coordinate's unit, `mm` or `deg`. */
  public final unit:String;
  public final movedMassKg:Float;
  public final movedOccurrences:Array<String>;
  /** Gravity (and, for a slide, friction) load in `loadUnit`. */
  public final staticLoad:Float;
  /** `staticLoad` plus the load of accelerating the moved mass, in `loadUnit`. */
  public final peakDynamicLoad:Float;
  /** `N` for a prismatic joint, `N*m` for a rotating one. */
  public final loadUnit:String;
  public final worstPoseQ:Array<BlueprintJointCoordinate>;
}

/** The space one occurrence covers over the sampled poses. */
@:wire struct BlueprintOccurrenceEnvelope {
  public final id:String;
  public final bounds:BlueprintBounds;
}

/** Parameters for `blueprint.sweep_motion`. Provide either `path` or `source`. */
@:wire struct BlueprintSweepMotionRequest {
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  /** Where `source` would live, so that sibling parts and sub-assemblies resolve. */
  @:minLength(1) public final sourcePath:Null<String> = null;
  @:minLength(1) public final variant:Null<String> = null;
  public final params:Null<Array<BlueprintParamOverride>> = null;
  /** Evenly spaced samples of each joint's travel, clamped to 2..25 (default 5). */
  public final stepsPerJoint:Null<Int> = null;
  /** With 2 to 4 joints, also sample every combination of travel ends (default true). */
  public final includeCorners:Null<Bool> = null;
  /** Upper bound on sampled poses (default 64). */
  @:min(1) @:max(4096) public final maxSamples:Null<Int> = null;
  /** Default 2. */
  @:min(0) public final linearAccelMs2:Null<Float> = null;
  /** Default 5. */
  @:min(0) public final angularAccelRadS2:Null<Float> = null;
  /** Default 0.15. */
  @:min(0) public final frictionCoeff:Null<Float> = null;
  public final jointRanges:Null<Array<BlueprintJointRange>> = null;
  /** Optional path to write a multi-keyframe horizontal filmstrip PNG of the motion sweep. */
  @:minLength(1) public final renderOutputPath:Null<String> = null;
  /** Filmstrip PNG width in pixels (default auto: 320 * renderFrames, clamped to 960..2048). */
  @:min(160) @:max(4096) public final renderWidth:Null<Int> = null;
  /** Filmstrip PNG height in pixels (default 480). */
  @:min(120) @:max(4096) public final renderHeight:Null<Int> = null;
  /** Number of keyframes in the filmstrip PNG, clamped to 2..8 (default 4). */
  public final renderFrames:Null<Int> = null;
  /** Use a 35 deg perspective camera for the filmstrip PNG (default false). */
  public final perspective:Null<Bool> = null;
  /** Render backend for the filmstrip PNG (`auto`, `gpu`, or `cpu`, default `auto`). */
  @:pattern("^(auto|gpu|cpu)$") public final backend:Null<String> = null;
}

/** Result of `blueprint.sweep_motion`. */
@:wire struct BlueprintSweepMotionResult {
  public final kind:String;
  public final path:Null<String>;
  /** True when no sampled pose has interference. */
  public final ok:Bool;
  public final assemblyName:String;
  public final sampleCount:Int;
  public final jointCount:Int;
  /** Union of every occurrence's bounds over the sampled poses; null for an empty assembly. */
  public final sweptEnvelope:Null<BlueprintBounds>;
  public final occurrenceEnvelopes:Array<BlueprintOccurrenceEnvelope>;
  public final dynamicClashes:Array<BlueprintDynamicClash>;
  public final midStrokeClashCount:Int;
  public final actuatorLoads:Array<BlueprintActuatorLoadInfo>;
  public final warnings:Array<String>;
  /** Written filmstrip PNG path when `renderOutputPath` was requested. */
  public final renderOutputPath:Null<String> = null;
}

/** One stop of a `blueprint.simulate_cycle` cycle. */
@:wire struct BlueprintCycleWaypoint {
  public final label:Null<String> = null;
  /** Targets in mm or degrees; an omitted joint holds its previous value (home at the first waypoint). */
  public final joints:Array<BlueprintJointCoordinate>;
  /** Pause after arriving, such as for a gripper (default 0). */
  @:min(0) public final dwellSeconds:Null<Float> = null;
  /** Scales the speed and acceleration limits of the move to this waypoint, in (0, 1] (default 1). */
  public final speedScale:Null<Float> = null;
}

/** Motion limits and load ratings of one joint. */
@:wire struct BlueprintJointMotionLimit {
  /** The mate `#id`, target occurrence or label. */
  @:minLength(1) public final joint:String;
  /** mm/s (default 500) or deg/s (default 180). */
  public final maxVelocity:Null<Float> = null;
  /** mm/s^2 (default 2000) or deg/s^2 (default 720). */
  public final maxAccel:Null<Float> = null;
  /** Continuous (RMS) force in N or torque in N*m. */
  @:min(0) public final ratedLoad:Null<Float> = null;
  /** Peak force in N or torque in N*m. */
  @:min(0) public final peakLoad:Null<Float> = null;
}

/** Parameters for `blueprint.simulate_cycle`. Provide either `path` or `source`. */
@:wire struct BlueprintSimulateCycleRequest {
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  /** Where `source` would live, so that sibling parts and sub-assemblies resolve. */
  @:minLength(1) public final sourcePath:Null<String> = null;
  @:minLength(1) public final variant:Null<String> = null;
  public final params:Null<Array<BlueprintParamOverride>> = null;
  /** At least two stops, visited in order. */
  @:minItems(2) public final waypoints:Array<BlueprintCycleWaypoint>;
  public final jointLimits:Null<Array<BlueprintJointMotionLimit>> = null;
  /** Default 0.15. */
  @:min(0) public final frictionCoeff:Null<Float> = null;
  /** Time between samples, clamped to 0.01..0.5 (default 0.05). */
  public final sampleIntervalSeconds:Null<Float> = null;
  /** Coarsens the interval so that no more poses are sampled (default 200). */
  @:min(2) @:max(4096) public final maxSamples:Null<Int> = null;
  /** Default true. */
  public final checkClashes:Null<Bool> = null;
  /** Optional path to write a multi-keyframe horizontal filmstrip PNG of the simulated cycle. */
  @:minLength(1) public final renderOutputPath:Null<String> = null;
  /** Filmstrip PNG width in pixels (default auto: 320 * renderFrames, clamped to 960..2048). */
  @:min(160) @:max(4096) public final renderWidth:Null<Int> = null;
  /** Filmstrip PNG height in pixels (default 480). */
  @:min(120) @:max(4096) public final renderHeight:Null<Int> = null;
  /** Number of keyframes in the filmstrip PNG, clamped to 2..8 (default 4). */
  public final renderFrames:Null<Int> = null;
  /** Use a 35 deg perspective camera for the filmstrip PNG (default false). */
  public final perspective:Null<Bool> = null;
  /** Render backend for the filmstrip PNG (`auto`, `gpu`, or `cpu`, default `auto`). */
  @:pattern("^(auto|gpu|cpu)$") public final backend:Null<String> = null;
}

/** One point-to-point move of a cycle. */
@:wire struct BlueprintCycleSegment {
  public final index:Int;
  public final fromLabel:Null<String>;
  public final toLabel:Null<String>;
  /** Motion time, without the dwell. */
  public final durationSeconds:Float;
  /** Pause after arriving. */
  public final dwellSeconds:Float;
  /** The joint that sets the duration; null when nothing moves. */
  public final limitingJoint:Null<String>;
}

/** Two occurrences that interfere somewhere along the trajectory. */
@:wire struct BlueprintTrajectoryClash {
  public final a:String;
  public final b:String;
  public final firstClashTimeSeconds:Float;
  /** The segment of the first colliding sample. */
  public final segmentIndex:Int;
  public final worstClashQ:Array<BlueprintJointCoordinate>;
  public final maxOverlapVolumeMm3:Float;
  public final clashSampleCount:Int;
}

/** A joint coordinate outside the joint's declared travel. */
@:wire struct BlueprintLimitViolation {
  public final joint:String;
  /** The waypoint, or for a coupled joint the waypoint being approached. */
  public final waypointIndex:Int;
  public final value:Float;
  public final min:Null<Float>;
  public final max:Null<Float>;
}

/** Duty-cycle loading of one joint's actuator over the whole cycle, dwells included. */
@:wire struct BlueprintActuatorCycleMetrics {
  public final jointId:String;
  public final kind:String;
  public final movedMassKg:Float;
  public final rmsLoad:Float;
  public final peakLoad:Float;
  /** Joint speed when the peak load occurs, in `speedUnit`. */
  public final speedAtPeakLoad:Float;
  public final peakPowerW:Float;
  public final averagePowerW:Float;
  /** `N` or `N*m`. */
  public final loadUnit:String;
  /** `mm/s` or `deg/s`. */
  public final speedUnit:String;
  public final ratedLoad:Null<Float>;
  public final peakLoadLimit:Null<Float>;
  public final thermalOverload:Bool;
  public final peakOverload:Bool;
}

/** Result of `blueprint.simulate_cycle`. */
@:wire struct BlueprintSimulateCycleResult {
  public final kind:String;
  public final path:Null<String>;
  /** True with no clash, travel violation or overload. */
  public final ok:Bool;
  public final assemblyName:String;
  public final totalCycleTimeSeconds:Float;
  public final motionTimeSeconds:Float;
  public final dwellTimeSeconds:Float;
  public final cyclesPerHour:Float;
  /** The joint that sets the duration of the largest share of the motion time. */
  public final bottleneckJoint:Null<String>;
  public final bottleneckSharePercent:Float;
  public final sampleCount:Int;
  public final segments:Array<BlueprintCycleSegment>;
  public final sweptEnvelope:Null<BlueprintBounds>;
  public final trajectoryClashes:Array<BlueprintTrajectoryClash>;
  public final limitViolations:Array<BlueprintLimitViolation>;
  public final actuatorMetrics:Array<BlueprintActuatorCycleMetrics>;
  public final warnings:Array<String>;
  /** Written filmstrip PNG path when `renderOutputPath` was requested. */
  public final renderOutputPath:Null<String> = null;
}

/** Parameters for `blueprint.populate_fasteners`. Provide either `path` or `source`. */
@:wire struct BlueprintPopulateFastenersRequest {
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  /** Where `source` would live, so that sibling parts and sub-assemblies resolve. */
  @:minLength(1) public final sourcePath:Null<String> = null;
  /** Where to write the updated assembly; nothing is written without it. */
  @:minLength(1) public final outputPath:Null<String> = null;
  public final overwrite:Bool = true;
  /** The head on a flat face; a counterbore or countersink decides by itself (default `auto`). */
  @:pattern("^(auto|shcs|hex|countersunk)$") public final headStyle:Null<String> = null;
  /** A flat washer under the head, and under the nut (default false). */
  public final includeWashers:Null<Bool> = null;
  /** A hex nut on a stack of clearance holes only (default true). */
  public final includeNuts:Null<Bool> = null;
  /** Mate the fasteners to the hole faces, so that they follow edits (default true). */
  public final parametricMates:Null<Bool> = null;
}

/** One screw added by `blueprint.populate_fasteners`. */
@:wire struct BlueprintFastenerMatchInfo {
  public final size:String;
  public final lengthMm:Float;
  public final headStyle:String;
  /** The occurrences whose holes the screw passes, from the head. */
  public final occurrences:Array<String>;
  /** True for clearance holes only, which a nut closes. */
  public final through:Bool;
  public final parametricMate:Bool;
}

/** Result of `blueprint.populate_fasteners`. */
@:wire struct BlueprintPopulateFastenersResult {
  public final ok:Bool;
  /** Screws, washers and nuts added. */
  public final insertedCount:Int;
  /** Hole stacks that already held a fastener. */
  public final skippedExisting:Int;
  public final matches:Array<BlueprintFastenerMatchInfo>;
  public final insertedOccurrences:Array<String>;
  public final warnings:Array<String>;
  /** The updated assembly source. */
  public final source:String;
  public final outputPath:Null<String>;
}

/** Headless ADR-006 `ComponentAssembly` (`.assembly.hxon`) check, inspect, edit, export, motion sweep and cycle simulation commands. */
interface BlueprintCommandService {
  /**
   * Evaluate an ADR-006 `.assembly.hxon` machine, verify its sibling `.lock.hxon` lockfile if present,
   * compile all occurrences via `BlueprintCompiler`, and run Layer 2 `BlueprintIntegrity.check` plus
   * full-stroke kinematic `checkSweep` when kinematic joints exist.
   */
  @:readOnly
  @:name("blueprint.check")
  public function check(request:BlueprintCheckRequest):Result<BlueprintCheckResult, CommandError>;

  /**
   * Inspect an ADR-006 `.assembly.hxon` machine from `path` or `source` in one call: any of `summary`, `poses`,
   * `mates`, `mass`, `bom`, `clashes` and `joints`.
   */
  @:readOnly
  @:name("blueprint.inspect")
  public function inspect(request:BlueprintInspectRequest):Result<BlueprintInspectResult, CommandError>;

  /**
   * Edit an ADR-006 `.assembly.hxon` from `path` or `source` (`insert`, `add_mate`, `add_pattern`, `set_param`,
   * `set_material`), recompile it, and with `write` save it to `path` only when it validates.
   */
  @:name("blueprint.edit")
  public function edit(request:BlueprintEditRequest):Result<BlueprintEditResult, CommandError>;

  /**
   * Export an ADR-006 `.assembly.hxon` machine to `step`, `stl`, `bom_json`, `bom_csv`, `mjcf`,
   * `drawing_pdf`, `drawing_svg`, `drawing_dxf`, `render_png` (zero-GPU shaded multi-angle PNG),
   * or `bundle` (all 8 manufacturing/drawing artifacts into a directory).
   */
  @:name("blueprint.export")
  public function export(request:BlueprintExportRequest):Result<BlueprintExportResult, CommandError>;

  /**
   * Add the ISO screws, washers and nuts that fasten the coaxial holes of an ADR-006 `.assembly.hxon` machine from `path`
   * or `source`, and write the result to `outputPath` when given.
   */
  @:name("blueprint.populate_fasteners")
  public function populateFasteners(request:BlueprintPopulateFastenersRequest):Result<BlueprintPopulateFastenersResult, CommandError>;

  /**
   * Sweep every kinematic joint of an ADR-006 `.assembly.hxon` machine through its travel: swept envelope,
   * interference in motion, and the force or torque each joint's actuator must supply.
   */
  @:readOnly
  @:name("blueprint.sweep_motion")
  public function sweepMotion(request:BlueprintSweepMotionRequest):Result<BlueprintSweepMotionResult, CommandError>;

  /**
   * Run an ADR-006 `.assembly.hxon` machine through timed waypoints with synchronized trapezoidal moves: cycle
   * time, interference along the trajectory, and the RMS and peak load and power of each actuator.
   */
  @:readOnly
  @:name("blueprint.simulate_cycle")
  public function simulateCycle(request:BlueprintSimulateCycleRequest):Result<BlueprintSimulateCycleResult, CommandError>;
}

function blueprintCommands(handler:BlueprintCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<BlueprintCommandService>(handler);
