package componentkit.commands;

import projectkit.commands.CommandError;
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
  public final numeric_value:Null<Float>;
  public final type:String;
  public final unit:Null<String>;
  public final exported:Bool;
  public final formula:Bool;
  public final expression:Null<String>;
  public final min:Null<Float>;
  public final max:Null<Float>;
  public final step:Null<Float>;
}

/** One resolved occurrence entry returned by `blueprint.inspect`. */
@:wire struct BlueprintOccurrenceInfo {
  public final id:String;
  public final label:String;
  public final component:String;
  public final version:String;
  public final source_kind:String;
  public final pose:BlueprintPoseSummary;
  public final bounds:Null<BlueprintBounds>;
  public final ports:Array<String>;
}

/** One kinematic joint entry returned by `blueprint.inspect`. */
@:wire struct BlueprintJointInfo {
  public final id:String;
  public final label:String;
  public final type:String;
  public final parent:String;
  public final parent_port:String;
  public final child:String;
  public final child_port:String;
  public final axis:String;
  public final axis_vector:Array<Float>;
  public final min:Null<Float>;
  public final max:Null<Float>;
  public final value:Float;
  public final home:Float;
  public final unit:String;
}

/** One aggregated BOM line returned by `blueprint.inspect`. */
@:wire struct BlueprintBomRowInfo {
  public final part_number:String;
  public final description:String;
  public final quantity:Float;
  public final unit:String;
  public final bom_unit:String;
  public final category:String;
  public final manufacturer:Null<String>;
  public final component:Null<String>;
  public final version:Null<String>;
  public final sources:Array<String>;
}

/** One routed service connection entry returned by `blueprint.inspect`. */
@:wire struct BlueprintConnectionInfo {
  public final id:Null<String>;
  public final label:String;
  public final kind:String;
  public final from:String;
  public final to:String;
  public final spec:Null<String>;
  public final length_mm:Null<Float>;
}

/** Parameters for `blueprint.inspect`. Provide either `path` or `source`. */
@:wire struct BlueprintInspectRequest {
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  @:minLength(1) public final source_path:Null<String> = null;
  public final params:Null<Array<BlueprintParamOverride>> = null;
}

/** Structured inspection result returned by `blueprint.inspect`. */
@:wire struct BlueprintInspectResult {
  public final kind:String;
  public final path:Null<String>;
  public final id:String;
  public final name:String;
  public final length_unit:String;
  public final parameters:Array<BlueprintParamInfo>;
  public final occurrences:Array<BlueprintOccurrenceInfo>;
  public final joints:Array<BlueprintJointInfo>;
  public final fixed_mates:Int;
  public final bounds:Null<BlueprintBounds>;
  public final bom:Array<BlueprintBomRowInfo>;
  public final connections:Array<BlueprintConnectionInfo>;
  public final promoted_ports:Array<String>;
}

/** Metadata for one exported artifact file. */
@:wire struct BlueprintExportFileInfo {
  public final format:String;
  public final path:String;
  public final byte_size:Int;
  public final triangle_count:Int;
  public final bom_line_count:Int;
  public final body_count:Int;
  public final joint_count:Int;
}

/** Parameters for `blueprint.export`. Provide `path` or `source` and `format`. */
@:wire struct BlueprintExportRequest {
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  @:minLength(1) public final source_path:Null<String> = null;
  /** Export format: `step`, `stl`, `bom-json`, `bom-csv`, `mjcf`, `pdf`, `svg`, `dxf`, or `bundle`. */
  @:minLength(1) public final format:String;
  /** Destination file path (or bundle directory when `format == "bundle"`). Optional when `path` is given. */
  @:minLength(1) public final output_path:Null<String> = null;
  /** Destination directory (for `bundle` or default filename placement). */
  @:minLength(1) public final output_dir:Null<String> = null;
  public final params:Null<Array<BlueprintParamOverride>> = null;
  public final linear_deflection:Null<Float> = null;
  public final overwrite:Bool = true;
}

/** Structured result returned by `blueprint.export`. */
@:wire struct BlueprintExportResult {
  public final kind:String;
  public final format:String;
  public final assembly:String;
  public final slug:String;
  public final output_path:Null<String>;
  public final output_dir:Null<String>;
  public final occurrence_count:Int;
  public final byte_size:Int;
  public final triangle_count:Int;
  public final bom_line_count:Int;
  public final body_count:Int;
  public final joint_count:Int;
  public final files:Array<BlueprintExportFileInfo>;
}

/** Headless ADR-006 `ComponentAssembly` (`.assembly.hxon`) check, inspect, and export commands. */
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
   * Inspect an ADR-006 `.assembly.hxon` machine: assembly identity, typed parameters, resolved
   * occurrences with world poses and OCCT bounds, kinematic joints, overall bounding box, and BOM.
   */
  @:readOnly
  @:name("blueprint.inspect")
  public function inspect(request:BlueprintInspectRequest):Result<BlueprintInspectResult, CommandError>;

  /**
   * Export an ADR-006 `.assembly.hxon` machine to `step`, `stl`, `bom-json`, `bom-csv`, `mjcf`,
   * `pdf`, `svg`, `dxf`, or `bundle` (all 8 artifacts into an output directory).
   */
  @:name("blueprint.export")
  public function export(request:BlueprintExportRequest):Result<BlueprintExportResult, CommandError>;
}

function blueprintCommands(handler:BlueprintCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<BlueprintCommandService>(handler);
