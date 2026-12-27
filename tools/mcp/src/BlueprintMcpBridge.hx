import McpSession.absolute;
import archkit.AecComponentRegistry;
import cabinetrykit.KitchenCabinetBlueprint;
import cadkit.Mesh;
import cadkit.Shape;
import cadkit.commands.CadExportHelpers;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.BlueprintIntegrity;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import cadkit.parametric.CompiledBlueprintCache;
import cadkit.parametric.PlacementFrames;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentDescriptor.ComponentSourceKind;
import componentkit.ComponentRegistry;
import componentkit.QuantityUnits;
import drawingkit.Sheet;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ComponentProjectDiscovery;
import projectkit.commands.CommandError;
import projectkit.drawing.DrawingProjection;
import projectkit.drawing.DrawingProjection.ProjectedDrawingView;
import projectkit.drawing.DrawingSvgExporter;
import projectkit.drawing.DrawingSvgExporter.DrawingBomRow;
import projectkit.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import simkit.assembly.AssemblyArticulationCompiler;
import simkit.assembly.AssemblyMjcf;
import simkit.assembly.AssemblySimModel.AssemblyProxyBox;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.rpc.ServiceDispatch;
import std.text.StringBuilder;
import std.units.Length;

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

private typedef LoadedBlueprint = {
  final assembly:EvaluatedAssembly;
  final registry:ComponentRegistry;
  final filePath:Null<String>;
  final hadParamOverrides:Bool;
}

private typedef CompiledAssemblyContext = {
  final assembly:EvaluatedAssembly;
  final registry:ComponentRegistry;
  final cache:CompiledBlueprintCache;
  final compiledByOcc:Map<String, CompiledBlueprint>;
  final compileErrors:Array<String>;
}

private typedef ComposedSheet = {
  final sheet:Sheet;
  final bomLineCount:Int;
  final viewCount:Int;
}

/**
 * Cohesive ADR-006 `ComponentAssembly` bridge shared by `MateriaCli` (direct headless CLI)
 * and `McpSession` (`blueprint.*` MCP tools).
 *
 * Guarantees deterministic native OCCT cleanup (`CompiledBlueprintCache.close()` and `Shape.close()`
 * via `defer`) on every check, inspect, and export path with zero handle leaks.
 */
class BlueprintMcpBridge implements BlueprintCommandService {
  static inline final DEFAULT_SWEEP_SAMPLES:Int = 5;
  static inline final DEFAULT_STL_LINEAR_DEFLECTION_MM:Float = 0.1;
  static inline final DEFAULT_STL_ANGULAR_DEFLECTION_RAD:Float = 0.5;
  static inline final DEFAULT_DRAWING_LINEAR_DEFLECTION_MM:Float = 0.25;
  static inline final DEFAULT_DRAWING_ANGULAR_DEFLECTION_RAD:Float = 0.5;
  static inline final MAX_DRAWING_BOM_DESC_CHARS:Int = 42;
  static inline final MIN_PROXY_THICKNESS_MM:Float = 1.0;
  static inline final DEFAULT_DENSITY_KG_M3:Float = 2700.0;
  static inline final DEFAULT_SOURCE_COMMIT:String = "workspace";
  static inline final DEFAULT_GENERATED_AT:String = "1970-01-01T00:00:00Z";

  public function new() {}

  /** True when the `.assembly.hxon` file at `path` uses the ADR-006 `ComponentAssembly` grammar. */
  public static function isBlueprintAssemblyFile(path:String):Bool {
    return switch Files.readText(path) {
      case Ok(source): ComponentProjectDiscovery.isBlueprintAssembly(source);
      case Err(_): false;
    };
  }

  /** True when `source` uses the ADR-006 `ComponentAssembly` grammar. */
  public static function isBlueprintAssemblySource(source:String):Bool
    return ComponentProjectDiscovery.isBlueprintAssembly(source);

  /** Parse CLI `--param name=value` entries into typed `BlueprintParamOverride` records. */
  public static function parseCliParams(rawParams:Array<String>):Result<Array<BlueprintParamOverride>, String> {
    final out:Array<BlueprintParamOverride> = [];
    for (raw in rawParams) {
      final split = raw.splitOnce("=");
      if (split == null) {
        return Err('Invalid --param "$raw" (expected name=value)');
      }
      final name = split.before.trim();
      final value = split.after.trim();
      if (name == "" || value == "") {
        return Err('Invalid --param "$raw" (both name and value must be non-empty)');
      }
      out.push(new BlueprintParamOverride(name, value));
    }
    return Ok(out);
  }

  /** Normalize an export format token or infer it from an output path extension. */
  public static function resolveExportFormat(rawFormat:Null<String>,
      outputPath:Null<String>):Result<String, String> {
    if (rawFormat != null && rawFormat.trim() != "") {
      return normalizeFormat(rawFormat);
    }
    if (outputPath != null && outputPath.trim() != "") {
      final lower = outputPath.trim().toLowerCase();
      if (lower.endsWith(".step") || lower.endsWith(".stp")) return Ok("step");
      if (lower.endsWith(".stl")) return Ok("stl");
      if (lower.endsWith(".bom.json") || lower.endsWith(".json")) return Ok("bom-json");
      if (lower.endsWith(".bom.csv") || lower.endsWith(".csv")) return Ok("bom-csv");
      if (lower.endsWith(".mjcf.xml") || lower.endsWith(".mjcf") || lower.endsWith(".xml")) return Ok("mjcf");
      if (lower.endsWith(".pdf")) return Ok("pdf");
      if (lower.endsWith(".svg")) return Ok("svg");
      if (lower.endsWith(".dxf")) return Ok("dxf");
      return Err('Cannot infer ADR-006 export format from "$outputPath"; pass --format <step|stl|bom-json|bom-csv|mjcf|pdf|svg|dxf|bundle>');
    }
    return Err("Specify --format <step|stl|bom-json|bom-csv|mjcf|pdf|svg|dxf|bundle> or an --out path with extension");
  }

  /** Human-readable summary of a `BlueprintCheckResult` for `--human` CLI output. */
  public static function formatCheckHuman(res:BlueprintCheckResult):String {
    final lines:Array<String> = [
      '${res.valid ? "PASS" : "FAIL"} ${res.assembly} (${res.occurrences} occurrences, ${res.compiled} compiled)',
      '  lockfile: ${res.lockfile.status}' + (res.lockfile.path != null ? ' (${res.lockfile.path})' : ''),
      '  integrity: ${res.integrity.ok ? "ok" : "FAIL"} (${res.integrity.overlap_count} overlaps, ${res.integrity.mate_contact_count} fixed mates)'
    ];
    if (res.sweep.ran) {
      lines.push('  sweep: ${res.sweep.ok ? "ok" : "FAIL"} (${res.sweep.joints_swept} joints, ${res.sweep.samples_checked} samples, ${res.sweep.collision_count} collisions)');
    } else {
      lines.push('  sweep: skipped (no bounded kinematic joints)');
    }
    if (res.error != null) lines.push('  error: ${res.error}');
    return lines.join("\n");
  }

  /** Human-readable summary of a `BlueprintInspectResult` for `--human` CLI output. */
  public static function formatInspectHuman(res:BlueprintInspectResult):String {
    final lines:Array<String> = [
      'Assembly: ${res.name} (id=${res.id}, unit=${res.length_unit})',
      '  parameters: ${res.parameters.length}, occurrences: ${res.occurrences.length}, joints: ${res.joints.length}, bom: ${res.bom.length}'
    ];
    if (res.bounds != null) {
      final s = res.bounds.size;
      lines.push('  size: ${s.x} x ${s.y} x ${s.z} mm');
    }
    for (p in res.parameters) {
      lines.push('  param ${p.name} = ${p.value}' + (p.unit != null ? ' (${p.unit})' : ''));
    }
    for (j in res.joints) {
      final lim = (j.min != null && j.max != null) ? ' [${j.min}..${j.max} ${j.unit}]' : '';
      lines.push('  joint ${j.id} (${j.type}): ${j.parent} -> ${j.child} axis=${j.axis} value=${j.value}${lim}');
    }
    return lines.join("\n");
  }

  public function check(request:BlueprintCheckRequest):Result<BlueprintCheckResult, CommandError> {
    final loaded = try loadAssembly(request.path, request.source, request.source_path, request.params);
    final assembly = loaded.assembly;
    final registry = loaded.registry;

    final errors:Array<String> = [];
    for (diag in assembly.diagnostics) {
      if (diag.severity == Error) errors.push(diag.describe());
    }
    for (u in assembly.unresolved) {
      errors.push('Unresolved occurrence #${u.id} (${u.componentId ?? u.alias}): ${u.diagnostic.message}');
    }

    // 1. Verify sibling lockfile (if present).
    final lockSummary = verifySiblingLockfile(loaded.filePath, assembly, loaded.hadParamOverrides);
    if (!lockSummary.ok) {
      for (f in lockSummary.findings) errors.push('Lockfile: $f');
    }

    // 2. Compile every resolved occurrence via BlueprintCompiler (owning cache freed via defer).
    final ctx = compileAllOccurrences(assembly, registry);
    defer ctx.cache.close();
    for (err in ctx.compileErrors) errors.push(err);

    // 3. Run Layer 2 BlueprintIntegrity.checkCompiled + full-stroke checkSweepCompiled.
    final integrityOpts:BlueprintIntegrityOptions = request.floor_z == null ? {} : {floorZ: request.floor_z};
    final report = BlueprintIntegrity.checkCompiled(assembly, ctx.compiledByOcc, integrityOpts);
    final reportErrors = report.errors();
    for (err in reportErrors) errors.push('${err.code}: ${err.message}');
    final allFixedTouching = !report.mateContacts.any(c -> !c.touching);
    final integritySummary = new BlueprintIntegritySummary(report.isOk(), report.occurrencesChecked,
      report.overlaps.length, [
        for (ov in report.overlaps)
          new BlueprintOverlapSummary(ov.a, ov.b, round3(ov.volume),
          Math.isFinite(ov.allowedVolume) ? round3(ov.allowedVolume) : 0.0)
      ],
      report.mateContacts.length, allFixedTouching, [
        for (err in reportErrors) new BlueprintIntegrityFinding(err.code, err.subject, err.message)
      ],
      report.diagnostics.warnings());

    final hasBoundedKinematic = assembly.mates.any(m -> m.isKinematic() && m.hasLimits());
    final samplesPerJoint = request.sweep_samples ?? DEFAULT_SWEEP_SAMPLES;
    if (samplesPerJoint < 1 || samplesPerJoint > 25) {
      return Err(CommandError("invalid_sweep_samples",
        'sweep_samples must be between 1 and 25 (got $samplesPerJoint)'));
    }
    final sweepSummary = if (hasBoundedKinematic) {
      switch BlueprintIntegrity.checkSweepCompiled(assembly, registry, ctx.compiledByOcc, samplesPerJoint,
        integrityOpts) {
        case Ok(sweep):
          final sweepErrors = sweep.errors();
          for (err in sweepErrors) errors.push('${err.code}: ${err.message}');
          new BlueprintSweepSummary(true, sweep.isOk(), sweep.jointsSwept, sweep.samplesChecked,
            sweep.collisionSamples.length, [
              for (err in sweepErrors) new BlueprintIntegrityFinding(err.code, err.subject, err.message)
            ]);
        case Err(reason):
          errors.push('Kinematic sweep failed: $reason');
          new BlueprintSweepSummary(true, false, 0, 0, 0,
            [new BlueprintIntegrityFinding("integrity.sweep.failed", assembly.name, reason)]);
      }
    } else {
      new BlueprintSweepSummary(false, true, 0, 0, 0, []);
    };

    final valid = errors.length == 0 && lockSummary.ok && integritySummary.ok && sweepSummary.ok
      && assembly.unresolved.length == 0 && ctx.compileErrors.length == 0;
    return Ok(new BlueprintCheckResult("component_assembly", request.path ?? request.source_path, assembly.name,
      valid, assembly.resolved.length, assembly.unresolved.length, countMap(ctx.compiledByOcc), lockSummary,
      integritySummary, sweepSummary, errors.length == 0 ? null : errors.join("; ")));
  }

  public function inspect(request:BlueprintInspectRequest):Result<BlueprintInspectResult, CommandError> {
    final loaded = try loadAssembly(request.path, request.source, request.source_path, request.params);
    final assembly = loaded.assembly;
    final registry = loaded.registry;

    if (assembly.hasErrors()) {
      final msgs = [for (d in assembly.diagnostics) if (d.severity == Error) d.describe()];
      return Err(CommandError("assembly_error", msgs.join("; ")));
    }
    if (assembly.unresolved.length > 0) {
      final missing = [for (u in assembly.unresolved) '#${u.id} (${u.componentId ?? u.alias})'];
      return Err(CommandError("unresolved_occurrence", 'Unresolved occurrences: ${missing.join(", ")}'));
    }

    final ctx = compileAllOccurrences(assembly, registry);
    defer ctx.cache.close();
    if (ctx.compileErrors.length > 0) {
      return Err(CommandError("compile_failed", ctx.compileErrors.join("; ")));
    }

    // Compute per-occurrence world bounds & overall bounding box.
    var hasBounds = false;
    var minX = 0.0;
    var minY = 0.0;
    var minZ = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;
    var maxZ = 0.0;

    final occInfos:Array<BlueprintOccurrenceInfo> = [];
    for (occ in assembly.resolved) {
      final compiled = ctx.compiledByOcc.get(occ.id);
      var occBounds:Null<BlueprintBounds> = null;
      final portNames:Array<String> = [];
      if (compiled != null) {
        for (pName in compiled.ports.keys()) portNames.push(pName);
        portNames.sort((a, b) -> std.Comparison.compare(a, b));
        occBounds = computeWorldBounds(compiled.part.shape, occ.pose);
        if (occBounds != null) {
          if (!hasBounds) {
            hasBounds = true;
            minX = occBounds.min.x;
            minY = occBounds.min.y;
            minZ = occBounds.min.z;
            maxX = occBounds.max.x;
            maxY = occBounds.max.y;
            maxZ = occBounds.max.z;
          } else {
            if (occBounds.min.x < minX) minX = occBounds.min.x;
            if (occBounds.min.y < minY) minY = occBounds.min.y;
            if (occBounds.min.z < minZ) minZ = occBounds.min.z;
            if (occBounds.max.x > maxX) maxX = occBounds.max.x;
            if (occBounds.max.y > maxY) maxY = occBounds.max.y;
            if (occBounds.max.z > maxZ) maxZ = occBounds.max.z;
          }
        }
      }
      final p = occ.pose;
      occInfos.push(new BlueprintOccurrenceInfo(occ.id, occ.label, occ.componentId, occ.version,
        sourceKindLabel(occ.sourceKind),
        new BlueprintPoseSummary(round3(p.ox), round3(p.oy), round3(p.oz), round4(p.xx), round4(p.xy), round4(p.xz),
        round4(p.yx), round4(p.yy), round4(p.yz), round4(p.zx), round4(p.zy), round4(p.zz)),
        occBounds, portNames));
    }

    final overallBounds:Null<BlueprintBounds> = hasBounds
      ? new BlueprintBounds(new BlueprintVec3(round3(minX), round3(minY), round3(minZ)),
      new BlueprintVec3(round3(maxX), round3(maxY), round3(maxZ)),
      new BlueprintVec3(round3(maxX - minX), round3(maxY - minY), round3(maxZ - minZ)))
      : null;

    final paramInfos = collectParamInfos(assembly);

    final joints:Array<BlueprintJointInfo> = [];
    var fixedMates = 0;
    for (mate in assembly.mates) {
      if (mate.isKinematic()) {
        final jId = mate.id ?? (mate.label.trim() != "" ? mate.label.trim() : '${mate.from}->${mate.to}');
        final parentOcc = parseOccurrenceId(mate.from) ?? mate.from;
        final childOcc = parseOccurrenceId(mate.to) ?? mate.to;
        final unit = mate.kind.trim().toLowerCase() == "prismatic" ? "mm" : "deg";
        joints.push(new BlueprintJointInfo(jId, mate.label, mate.kind, parentOcc, mate.from, childOcc, mate.to,
          mate.axis, [round4(mate.axisX), round4(mate.axisY), round4(mate.axisZ)], mate.min, mate.max,
          round3(mate.value), round3(mate.home), unit));
      } else {
        fixedMates++;
      }
    }

    final bomRows = collectBomRows(assembly);
    final connections = [
      for (c in assembly.connections)
        new BlueprintConnectionInfo(c.id, c.label, c.kind, c.from, c.to, c.spec,
        c.length == null ? null : round3(c.length))
    ];
    final promotedPorts = [for (p in assembly.ports) p.name];

    final rootId = assembly.document.roots.length == 1 ? assembly.document.roots[0].id : null;
    final assemblyId = (rootId != null && rootId.trim() != "") ? rootId.trim() : slugForName(assembly.name);

    return Ok(new BlueprintInspectResult("component_assembly", request.path ?? request.source_path, assemblyId,
      assembly.name, assembly.lengthUnit, paramInfos, occInfos, joints, fixedMates, overallBounds, bomRows,
      connections, promotedPorts));
  }

  public function export(request:BlueprintExportRequest):Result<BlueprintExportResult, CommandError> {
    final fmt = try normalizeFormat(request.format).mapErr(msg -> CommandError("invalid_format", msg));
    final loaded = try loadAssembly(request.path, request.source, request.source_path, request.params);
    final assembly = loaded.assembly;
    final registry = loaded.registry;

    if (assembly.hasErrors()) {
      final msgs = [for (d in assembly.diagnostics) if (d.severity == Error) d.describe()];
      return Err(CommandError("assembly_error", msgs.join("; ")));
    }
    if (assembly.unresolved.length > 0) {
      final missing = [for (u in assembly.unresolved) '#${u.id} (${u.componentId ?? u.alias})'];
      return Err(CommandError("unresolved_occurrence", 'Unresolved occurrences: ${missing.join(", ")}'));
    }

    final slug = slugForName(assembly.name);
    final needsOcct = fmt != "bom-json" && fmt != "bom-csv";
    final ctx = needsOcct ? compileAllOccurrences(assembly, registry) : null;
    defer {
      ctx?.cache?.close();
    }
    if (ctx != null && ctx.compileErrors.length > 0) {
      return Err(CommandError("compile_failed", ctx.compileErrors.join("; ")));
    }

    if (fmt == "bundle") {
      final outDir = resolveBundleDir(request.output_dir ?? request.output_path, loaded.filePath, slug);
      _ = try ensureDirectory(outDir).mapErr(msg -> CommandError("io_failed", msg));
      if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing for bundle export"));
      final dir = Path.of(outDir);
      final files:Array<BlueprintExportFileInfo> = [];
      final stepInfo = try exportStepFile(assembly, ctx.compiledByOcc, dir.join(slug + ".step").toString(),
        request.overwrite);
      final stlInfo = try exportStlFile(assembly, ctx.compiledByOcc, dir.join(slug + ".stl").toString(),
        request.linear_deflection, request.overwrite);
      final bomJsonInfo = try exportBomJsonFile(assembly, slug, dir.join(slug + ".bom.json").toString(),
        request.overwrite);
      final bomCsvInfo = try exportBomCsvFile(assembly, dir.join(slug + ".bom.csv").toString(), request.overwrite);
      final mjcfInfo = try exportMjcfFile(assembly, registry, ctx.compiledByOcc, slug,
        dir.join(slug + ".mjcf.xml").toString(), request.overwrite);
      final composed = try composeDrawingSheet(assembly, ctx.compiledByOcc, slug)
        .mapErr(msg -> CommandError("export_failed", msg));
      final pdfInfo = try writeDrawingFile(composed, dir.join(slug + ".drawing.pdf").toString(), "pdf",
        request.overwrite, (sheet, p) -> SheetPdf.write([sheet], p));
      final svgInfo = try writeDrawingFile(composed, dir.join(slug + ".drawing.svg").toString(), "svg",
        request.overwrite, SheetSvg.write);
      final dxfInfo = try writeDrawingFile(composed, dir.join(slug + ".drawing.dxf").toString(), "dxf",
        request.overwrite, SheetDxf.write);
      files.push(stepInfo);
      files.push(stlInfo);
      files.push(bomJsonInfo);
      files.push(bomCsvInfo);
      files.push(mjcfInfo);
      files.push(pdfInfo);
      files.push(svgInfo);
      files.push(dxfInfo);
      var totalBytes = 0;
      for (f in files) totalBytes += f.byte_size;
      return Ok(new BlueprintExportResult("component_assembly", "bundle", assembly.name, slug, null, outDir,
        assembly.resolved.length, totalBytes, stlInfo.triangle_count, bomJsonInfo.bom_line_count,
        mjcfInfo.body_count, mjcfInfo.joint_count, files));
    }

    final dest = resolveSingleOutputPath(request.output_path, request.output_dir, loaded.filePath, slug, fmt);
    final info = switch fmt {
      case "step":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        try exportStepFile(assembly, ctx.compiledByOcc, dest, request.overwrite);
      case "stl":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        try exportStlFile(assembly, ctx.compiledByOcc, dest, request.linear_deflection, request.overwrite);
      case "bom-json":
        try exportBomJsonFile(assembly, slug, dest, request.overwrite);
      case "bom-csv":
        try exportBomCsvFile(assembly, dest, request.overwrite);
      case "mjcf":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        try exportMjcfFile(assembly, registry, ctx.compiledByOcc, slug, dest, request.overwrite);
      case "pdf":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        final composed = try composeDrawingSheet(assembly, ctx.compiledByOcc, slug)
          .mapErr(msg -> CommandError("export_failed", msg));
        try writeDrawingFile(composed, dest, "pdf", request.overwrite, (sheet, p) -> SheetPdf.write([sheet], p));
      case "svg":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        final composed = try composeDrawingSheet(assembly, ctx.compiledByOcc, slug)
          .mapErr(msg -> CommandError("export_failed", msg));
        try writeDrawingFile(composed, dest, "svg", request.overwrite, SheetSvg.write);
      case "dxf":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        final composed = try composeDrawingSheet(assembly, ctx.compiledByOcc, slug)
          .mapErr(msg -> CommandError("export_failed", msg));
        try writeDrawingFile(composed, dest, "dxf", request.overwrite, SheetDxf.write);
      default:
        return Err(CommandError("invalid_format", 'Unsupported format "$fmt"'));
    };

    return Ok(new BlueprintExportResult("component_assembly", fmt, assembly.name, slug, info.path, null,
      assembly.resolved.length, info.byte_size, info.triangle_count, info.bom_line_count, info.body_count,
      info.joint_count, [info]));
  }

  // ---- Loading, Registry Discovery & Parameter Overrides ----

  static function loadAssembly(path:Null<String>, source:Null<String>, sourcePath:Null<String>,
      params:Null<Array<BlueprintParamOverride>>):Result<LoadedBlueprint, CommandError> {
    if (path == null && source == null) {
      return Err(CommandError("missing_input", 'Provide either "path" or "source"'));
    }
    if (path != null && source != null) {
      return Err(CommandError("ambiguous_input", 'Provide either "path" or "source", not both'));
    }
    final resolvedPath = path != null ? absolute(path) : (sourcePath != null ? absolute(sourcePath) : null);
    final rawSource = if (path != null) {
      switch Files.readText(resolvedPath ?? path) {
        case Ok(text): text;
        case Err(error): return Err(CommandError("io_failed", 'Cannot read "$path": ${error.describe()}'));
      }
    } else {
      source ?? "";
    };
    if (!ComponentProjectDiscovery.isBlueprintAssembly(rawSource)) {
      return Err(CommandError("not_blueprint_assembly",
        'Document is not an ADR-006 ComponentAssembly (.assembly.hxon)'));
    }

    final registry = try buildRegistry(resolvedPath, rawSource)
      .mapErr(msg -> CommandError("registry_failed", msg));

    final hadOverrides = params != null && params.length > 0;
    final effectiveSource = if (params != null && params.length > 0) {
      try applyParamOverrides(rawSource, registry, params)
        .mapErr(msg -> CommandError("param_override_failed", msg));
    } else {
      rawSource;
    };

    final evaluated = try ComponentAssembly.open(effectiveSource, registry)
      .mapErr(msg -> CommandError("load_failed", msg));
    return Ok({
      assembly: evaluated,
      registry: registry,
      filePath: resolvedPath,
      hadParamOverrides: hadOverrides
    });
  }

  static function buildRegistry(resolvedPath:Null<String>, source:String):Result<ComponentRegistry, String> {
    final registry = new ComponentRegistry();
    _ = try MachineKitBlueprints.registerAll(registry);
    for (descriptor in AecComponentRegistry.descriptors()) {
      if (!registry.has(descriptor.id, descriptor.version)) {
        _ = try registry.register(descriptor);
      }
    }
    final cabinet = KitchenCabinetBlueprint.descriptor();
    if (!registry.has(cabinet.id, cabinet.version)) {
      _ = try registry.register(cabinet);
    }
    if (resolvedPath != null && resolvedPath.trim() != "") {
      final parent = Path.of(resolvedPath).parent();
      if (parent != null) {
        _ = try ComponentProjectDiscovery.registerProjectContext(registry, parent.toString(), source, resolvedPath);
      }
    }
    return Ok(registry);
  }

  static function applyParamOverrides(source:String, registry:ComponentRegistry,
      overrides:Array<BlueprintParamOverride>):Result<String, String> {
    final baseline = try ComponentAssembly.open(source, registry);
    var currentSource = source;
    final topParams = new Map<String, Value>();
    final inputEdits:Array<{occId:String, inputName:String, value:Value}> = [];

    for (entry in overrides) {
      final rawName = entry.name.trim();
      final rawVal = entry.value.trim();
      if (rawName == "" || rawVal == "") {
        return Err('Invalid parameter override "${entry.name}=${entry.value}"');
      }
      final parsedVal = try parseOverrideValue(rawVal);

      final dot = rawName.splitOnce(".");
      if (dot != null) {
        final occId = dot.before.trim();
        final inputName = dot.after.trim();
        final occ = baseline.occurrence(occId);
        if (occ == null) return Err('Unknown occurrence "#$occId" in parameter override "$rawName"');
        final coerced = coerceForInput(parsedVal, occ, inputName);
        inputEdits.push({occId: occId, inputName: inputName, value: coerced});
      } else {
        final existing = baseline.param(rawName);
        if (existing == null) return Err('Unknown assembly parameter "$rawName"');
        final coerced = switch [parsedVal, existing.value] {
          case [Number(n, ""), Number(_, dim)] if (dim != ""): Value.Number(n, dim);
          default: parsedVal;
        };
        topParams.set(rawName, coerced);
      }
    }

    if (countMap(topParams) > 0) {
      currentSource = try ComponentAssembly.applyParams(currentSource, topParams);
    }
    for (edit in inputEdits) {
      currentSource = try ComponentAssembly.setInput(currentSource, edit.occId, edit.inputName, edit.value);
    }
    return Ok(currentSource);
  }

  static function coerceForInput(val:Value, occ:projectkit.authoring.ComponentAssembly.ResolvedOccurrence,
      inputName:String):Value {
    final existing = occ.resolvedInputs.get(inputName);
    return switch [val, existing] {
      case [Number(n, ""), Number(_, dim)] if (dim != ""): Value.Number(n, dim);
      default: val;
    };
  }

  static function parseOverrideValue(raw:String):Result<Value, String> {
    final probe = 'assembly "p" { param "v" { value = $raw } }';
    final doc = switch Document.parse(probe) {
      case Ok(d): d;
      case Err(_): return Ok(Value.Text(raw));
    };
    final expr = doc.roots[0].children[0].field("value")?.expression;
    if (expr == null) return Ok(Value.Text(raw));
    final eval = new Evaluator(ComponentAssembly.context(), ["v" => expr]);
    return switch eval.resolve("v") {
      case Ok(v): Ok(v);
      case Err(_): Ok(Value.Text(raw));
    };
  }

  // ---- Lockfile Verification ----

  static function verifySiblingLockfile(filePath:Null<String>, assembly:EvaluatedAssembly,
      hadParamOverrides:Bool):BlueprintLockfileSummary {
    if (filePath == null || filePath.trim() == "") {
      return new BlueprintLockfileSummary("missing", null, true, []);
    }
    final lockPath = findSiblingLockfile(filePath);
    if (lockPath == null) {
      return new BlueprintLockfileSummary("missing", null, true, []);
    }
    final lockSource = switch Files.readText(lockPath) {
      case Ok(text): text;
      case Err(error):
        return new BlueprintLockfileSummary("corrupted", lockPath, false,
          ['Cannot read lockfile "$lockPath": ${error.describe()}']);
    };
    if (hadParamOverrides) {
      return switch ComponentLockfile.parse(lockSource) {
        case Ok(_): new BlueprintLockfileSummary("skipped_param_override", lockPath, true, []);
        case Err(reason): new BlueprintLockfileSummary("corrupted", lockPath, false, [reason]);
      };
    }
    return switch ComponentLockfile.verify(assembly, lockSource) {
      case Ok(verification):
        if (verification.clean) {
          new BlueprintLockfileSummary("pinned", lockPath, true, []);
        } else {
          new BlueprintLockfileSummary("drifted", lockPath, false, [for (f in verification.findings) f.message]);
        }
      case Err(reason):
        new BlueprintLockfileSummary("corrupted", lockPath, false, [reason]);
    };
  }

  static function findSiblingLockfile(assemblyPath:String):Null<String> {
    final p = Path.of(assemblyPath);
    final parent = p.parent();
    if (parent == null) return null;
    final canonical = parent.join("materia.lock.hxon").toString();
    if (Files.metadata(canonical).isOk()) return canonical;
    final stem = p.name().removeSuffix(".assembly.hxon");
    if (stem != "") {
      final named = parent.join('$stem.lock.hxon').toString();
      if (Files.metadata(named).isOk()) return named;
    }
    return null;
  }

  // ---- OCCT Compilation & Bounds ----

  static function compileAllOccurrences(assembly:EvaluatedAssembly,
      registry:ComponentRegistry):CompiledAssemblyContext {
    final cache = new CompiledBlueprintCache();
    final compiledByOcc = new Map<String, CompiledBlueprint>();
    final compileErrors:Array<String> = [];
    for (occ in assembly.resolved) {
      final bp = occ.blueprint;
      if (bp == null) {
        compileErrors.push('Occurrence #${occ.id} (${occ.componentId}) has no evaluated blueprint');
        continue;
      }
      switch cache.getOrCompile(bp, null, registry) {
        case Ok(cached):
          compiledByOcc.set(occ.id, cached.borrowCompiled());
        case Err(reason):
          compileErrors.push('Occurrence #${occ.id} (${occ.componentId}) compile failed: $reason');
      }
    }
    return {
      assembly: assembly,
      registry: registry,
      cache: cache,
      compiledByOcc: compiledByOcc,
      compileErrors: compileErrors
    };
  }

  static function computeWorldBounds(shape:Shape, pose:BlueprintPose):Null<BlueprintBounds> {
    if (!pose.isValid()) return null;
    final frame = BlueprintCompiler.poseToFrame(pose);
    final placed = PlacementFrames.fromAssemblyFrame(frame).location.apply(shape);
    defer placed.close();
    final box = placed.bounds();
    final low = box.get_min();
    final high = box.get_max();
    final minX = low.get_x();
    final minY = low.get_y();
    final minZ = low.get_z();
    final maxX = high.get_x();
    final maxY = high.get_y();
    final maxZ = high.get_z();
    return new BlueprintBounds(new BlueprintVec3(round3(minX), round3(minY), round3(minZ)),
      new BlueprintVec3(round3(maxX), round3(maxY), round3(maxZ)),
      new BlueprintVec3(round3(maxX - minX), round3(maxY - minY), round3(maxZ - minZ)));
  }

  static function withWorldCompound<T>(assembly:EvaluatedAssembly, compiledByOcc:Map<String, CompiledBlueprint>,
      action:(Shape) -> Result<T, String>):Result<T, String> {
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to export');
    }
    final placedShapes:Array<Shape> = [];
    var compound:Null<Shape> = null;
    defer {
      compound?.close();
      for (shape in placedShapes) shape.close();
    }
    try {
      for (occ in assembly.resolved) {
        final compiled = compiledByOcc.get(occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        final frame = BlueprintCompiler.poseToFrame(occ.pose);
        final placed = PlacementFrames.fromAssemblyFrame(frame).location.apply(compiled.part.shape);
        placedShapes.push(placed);
      }
      compound = Shape.compound(placedShapes);
    } catch (error:Exception) {
      return Err('Failed to assemble world-space OCCT compound: ${error.message}');
    }
    final built = compound;
    return built == null ? Err("Failed to assemble world-space OCCT compound") : action(built);
  }

  // ---- Individual Artifact Exporters ----

  static function checkOverwrite(path:String, overwrite:Bool):Result<Void, CommandError> {
    if (!overwrite && Files.metadata(path).isOk()) {
      return Err(CommandError("file_exists", 'Output file "$path" already exists (pass overwrite=true to replace)'));
    }
    return Ok();
  }

  static function exportStepFile(assembly:EvaluatedAssembly, compiledByOcc:Map<String, CompiledBlueprint>,
      outputPath:String, overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    _ = try ensureParentDirectory(outputPath).mapErr(msg -> CommandError("io_failed", msg));
    _ = try withWorldCompound(assembly, compiledByOcc, compound -> {
      try {
        if (compound.tryExportStep(outputPath) is Err(error)) {
          return Err('STEP export to "$outputPath" failed: ${error.toString()}');
        }
        return Ok(true);
      } catch (error:Exception) {
        return Err('STEP export to "$outputPath" failed: ${error.message}');
      }
    }).mapErr(msg -> CommandError("export_failed", msg));
    final size = fileSizeBytes(outputPath);
    if (size <= 0) return Err(CommandError("export_failed", 'STEP export wrote empty file at "$outputPath"'));
    return Ok(new BlueprintExportFileInfo("step", outputPath, size, 0, 0, 0, 0));
  }

  static function exportStlFile(assembly:EvaluatedAssembly, compiledByOcc:Map<String, CompiledBlueprint>,
      outputPath:String, linearDeflection:Null<Float>,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    final deflection = linearDeflection ?? DEFAULT_STL_LINEAR_DEFLECTION_MM;
    if (!Math.isFinite(deflection) || deflection <= 0.0) {
      return Err(CommandError("invalid_deflection", 'STL deflection must be finite and positive (got $deflection)'));
    }
    _ = try ensureParentDirectory(outputPath).mapErr(msg -> CommandError("io_failed", msg));

    final tessByHash = new Map<String, Mesh>();
    final meshItems:Array<{
      mesh:Mesh,
      ox:Float,
      oy:Float,
      oz:Float,
      xx:Float,
      xy:Float,
      xz:Float,
      yx:Float,
      yy:Float,
      yz:Float,
      zx:Float,
      zy:Float,
      zz:Float
    }> = [];
    var totalTriangles = 0;
    try {
      for (occ in assembly.resolved) {
        final compiled = compiledByOcc.get(occ.id);
        if (compiled == null) {
          return Err(CommandError("export_failed", 'Occurrence #${occ.id} has no compiled OCCT shape'));
        }
        var mesh = tessByHash.get(compiled.blueprintHash);
        if (mesh == null) {
          mesh = compiled.part.shape.tessellate(deflection, DEFAULT_STL_ANGULAR_DEFLECTION_RAD);
          if (mesh.vertexCount <= 0 || mesh.vertices.length != mesh.vertexCount * 24 || mesh.indexCount < 3
            || mesh.indexCount % 3 != 0) {
            return Err(CommandError("export_failed", 'Occurrence #${occ.id} produced invalid tessellation'));
          }
          tessByHash.set(compiled.blueprintHash, mesh);
        }
        final p = occ.pose;
        meshItems.push({
          mesh: mesh,
          ox: p.ox,
          oy: p.oy,
          oz: p.oz,
          xx: p.xx,
          xy: p.xy,
          xz: p.xz,
          yx: p.yx,
          yy: p.yy,
          yz: p.yz,
          zx: p.zx,
          zy: p.zy,
          zz: p.zz
        });
        totalTriangles += (mesh.indexCount / 3).toInt();
      }
    } catch (error:Exception) {
      return Err(CommandError("export_failed", 'STL tessellation failed: ${error.message}'));
    }

    if (totalTriangles <= 0) {
      return Err(CommandError("export_failed", 'Assembly "${assembly.name}" produced 0 STL triangles'));
    }
    final out = try {
      final merged = Mesh.mergeTransformed(meshItems);
      CadExportHelpers.writeBinaryStl(merged.mesh, 'Materia Binary STL: ${assembly.name}');
    } catch (error:Exception) {
      return Err(CommandError("export_failed", 'STL encoding failed: ${error.message}'));
    };
    if (Files.writeAtomic(outputPath, out) is Err(error)) {
      return Err(CommandError("io_failed", 'Could not write STL "$outputPath": ${error.describe()}'));
    }
    return Ok(new BlueprintExportFileInfo("stl", outputPath, out.length, totalTriangles, 0, 0, 0));
  }

  static function exportBomJsonFile(assembly:EvaluatedAssembly, slug:String, outputPath:String,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    _ = try ensureParentDirectory(outputPath).mapErr(msg -> CommandError("io_failed", msg));
    final lines = assembly.billOfMaterials();
    final docLines:Array<JsonValue> = [];
    for (line in lines) {
      final firstOcc = line.sources.length > 0 ? assembly.occurrence(line.sources[0]) : null;
      final kind = firstOcc != null ? "member" : "inventory";
      final usePath = firstOcc != null
        ? line.sources.join(",")
        : "@inventory/" + (line.sources.length > 0 ? line.sources[0] : line.partNumber);
      final unit = normalizeBomUnit(line.unit);
      final fingerprint = (firstOcc != null && line.sources.length == 1 && firstOcc.hash != null)
        ? firstOcc.hash
        : Sha256.digest(Bytes.ofString([
          "blueprint",
          line.partNumber,
          line.description,
          line.unit,
          line.category,
          line.manufacturer ?? ""
        ].join("|"))).toHex().toLowerCase();
      final qtyObj = jObj([JsonField("value", Number(line.quantity)), JsonField("unit", Text(unit))]);
      final procurement = jObj([
        JsonField("kind", Text("Buy")),
        JsonField("supplier", line.manufacturer == null ? Null : Text(line.manufacturer)),
        JsonField("sku", Null),
        JsonField("leadTimeDays", Null)
      ]);
      final itemObj = jObj([
        JsonField("partNumber", Text(line.partNumber)),
        JsonField("description", Text(line.description)),
        JsonField("quantity", qtyObj),
        JsonField("material", Null),
        JsonField("typeId", firstOcc == null ? Null : Text(firstOcc.descriptor.id)),
        JsonField("valuesKey", Null),
        JsonField("familyId", Null),
        JsonField("manufacturingVariant", Null),
        JsonField("manufacturingProcess", Null),
        JsonField("properties", Null),
        JsonField("cuts", List([])),
        JsonField("includedIn", Null),
        JsonField("procurement", procurement),
        JsonField("maturity", Text("Stated")),
        JsonField("requirements", List([])),
        JsonField("fingerprint", Text(fingerprint)),
        JsonField("releasedRevision", Null),
        JsonField("releaseCurrent", Null)
      ]);
      final useObj = jObj([
        JsonField("kind", Text(kind)),
        JsonField("path", Text(usePath)),
        JsonField("quantity", qtyObj)
      ]);
      docLines.push(jObj([JsonField("item", itemObj), JsonField("uses", List([useObj]))]));
    }
    final rootDoc = jObj([
      JsonField("schema", Text("machinekit.bom")),
      JsonField("version", Integer(1)),
      JsonField("machineId", Text(slug)),
      JsonField("sourceCommit", Text(DEFAULT_SOURCE_COMMIT)),
      JsonField("generatedAt", Text(DEFAULT_GENERATED_AT)),
      JsonField("assembly", jObj([
        JsonField("path", Text("")),
        JsonField("lines", List(docLines)),
        JsonField("children", List([]))
      ])),
      JsonField("procurement", List(docLines))
    ]);
    final jsonText = Json.print(rootDoc, "  ") + "\n";
    if (Files.writeAtomicText(outputPath, jsonText) is Err(error)) {
      return Err(CommandError("io_failed", 'Could not write BOM JSON "$outputPath": ${error.describe()}'));
    }
    return Ok(new BlueprintExportFileInfo("bom-json", outputPath, jsonText.byteLength(), 0, lines.length, 0, 0));
  }

  static function exportBomCsvFile(assembly:EvaluatedAssembly, outputPath:String,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    _ = try ensureParentDirectory(outputPath).mapErr(msg -> CommandError("io_failed", msg));
    final lines = assembly.billOfMaterials();
    final out = new StringBuilder();
    out.append("sku,description,quantity,unit,component,version,occurrences,category,manufacturer\n");
    for (line in lines) {
      var componentId = "";
      var componentVersion = "";
      for (src in line.sources) {
        final occ = assembly.occurrence(src);
        if (occ != null) {
          componentId = occ.componentId;
          componentVersion = occ.version;
          break;
        }
      }
      out.append([
        csvCell(line.partNumber),
        csvCell(line.description),
        csvCell(formatQuantity(line.quantity)),
        csvCell(line.unit),
        csvCell(componentId),
        csvCell(componentVersion),
        csvCell(line.sources.join(";")),
        csvCell(line.category),
        csvCell(line.manufacturer ?? "")
      ].join(","));
      out.append("\n");
    }
    final csvText = out.toString();
    if (Files.writeAtomicText(outputPath, csvText) is Err(error)) {
      return Err(CommandError("io_failed", 'Could not write BOM CSV "$outputPath": ${error.describe()}'));
    }
    return Ok(new BlueprintExportFileInfo("bom-csv", outputPath, csvText.byteLength(), 0, lines.length, 0, 0));
  }

  static function exportMjcfFile(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledByOcc:Map<String, CompiledBlueprint>, slug:String, outputPath:String,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    _ = try ensureParentDirectory(outputPath).mapErr(msg -> CommandError("io_failed", msg));

    final proxyBoxByHash = new Map<String, AssemblyProxyBox>();
    final compiledBoundsByOccId = new Map<String, AssemblyProxyBox>();
    final resolvedPortPoses = new Map<String, BlueprintPose>();
    final portsByBodyId = new Map<String, Map<String, BlueprintPose>>();

    for (occ in assembly.resolved) {
      final compiled = compiledByOcc.get(occ.id);
      if (compiled == null) continue;
      var proxyBox = proxyBoxByHash.get(compiled.blueprintHash);
      if (proxyBox == null) {
        final bounds = compiled.part.shape.bounds();
        final low = bounds.get_min();
        final high = bounds.get_max();
        final cx = (low.get_x() + high.get_x()) * 0.5;
        final cy = (low.get_y() + high.get_y()) * 0.5;
        final cz = (low.get_z() + high.get_z()) * 0.5;
        final dx = Math.max(MIN_PROXY_THICKNESS_MM, high.get_x() - low.get_x());
        final dy = Math.max(MIN_PROXY_THICKNESS_MM, high.get_y() - low.get_y());
        final dz = Math.max(MIN_PROXY_THICKNESS_MM, high.get_z() - low.get_z());
        proxyBox = new AssemblyProxyBox(Length.mm(cx).toM(), Length.mm(cy).toM(), Length.mm(cz).toM(),
          Length.mm(dx * 0.5).toM(), Length.mm(dy * 0.5).toM(), Length.mm(dz * 0.5).toM());
        proxyBoxByHash.set(compiled.blueprintHash, proxyBox);
      }
      compiledBoundsByOccId.set(occ.id, proxyBox);

      final bodyPorts = new Map<String, BlueprintPose>();
      for (portName => resolvedPort in compiled.ports) {
        resolvedPortPoses.set('${occ.id}.$portName', resolvedPort.pose);
        bodyPorts.set(portName, resolvedPort.pose);
      }
      portsByBodyId.set(occ.id, bodyPorts);
    }

    final simModel = try AssemblyArticulationCompiler.compile(assembly, registry, {
      expandSubAssemblies: false,
      defaultDensityKgM3: DEFAULT_DENSITY_KG_M3,
      minMassKg: 1e-3,
      maxMassKg: 1e6,
      resolvedPortPoses: resolvedPortPoses
    }, compiledBoundsByOccId).mapErr(msg -> CommandError("export_failed", msg));

    final xml = try AssemblyMjcf.emit(simModel, {
      modelName: slug,
      portsByBodyId: portsByBodyId
    }).mapErr(msg -> CommandError("export_failed", msg));
    _ = try AssemblyMjcf.validate(simModel, xml).mapErr(msg -> CommandError("export_failed", msg));

    if (Files.writeAtomicText(outputPath, xml) is Err(error)) {
      return Err(CommandError("io_failed", 'Could not write MJCF "$outputPath": ${error.describe()}'));
    }
    return Ok(new BlueprintExportFileInfo("mjcf", outputPath, xml.byteLength(), 0, 0, simModel.bodies.length,
      simModel.joints.length));
  }

  static function composeDrawingSheet(assembly:EvaluatedAssembly, compiledByOcc:Map<String, CompiledBlueprint>,
      slug:String):Result<ComposedSheet, String> {
    final extracted = try withWorldCompound(assembly, compiledByOcc, compound -> {
      try {
        return Ok(CadExportHelpers.shapeToSceneArtifactPart(slug, assembly.name, compound,
          DEFAULT_DRAWING_LINEAR_DEFLECTION_MM, DEFAULT_DRAWING_ANGULAR_DEFLECTION_RAD));
      } catch (error:Exception) {
        return Err('Drawing tessellation failed: ${error.message}');
      }
    });

    final specs = DrawingProjection.standardViewSpecs(extracted.boundsCenter, true, true, true, true, false, 1, true);
    final orthoViews:Array<ProjectedDrawingView> = [];
    final allViews:Array<ProjectedDrawingView> = [];
    var firstError:Null<String> = null;
    for (spec in specs) {
      try {
        final projected = DrawingProjection.project(extracted.part, 0.001, spec);
        allViews.push(projected);
        if (spec.id != "Isometric") orthoViews.push(projected);
      } catch (error:Exception) {
        if (spec.id != "Isometric" && firstError == null) firstError = error.message;
      }
    }
    if (allViews.length == 0) {
      return Err('Drawing HLR projection failed: ${firstError ?? "no projected views"}');
    }

    final bomRows = buildDrawingBomRows(assembly);
    final attempts:Array<{views:Array<ProjectedDrawingView>, format:String}> = [{views: allViews, format: "A3"}];
    if (orthoViews.length > 0 && orthoViews.length < allViews.length) {
      attempts.push({views: orthoViews, format: "A3"});
    }
    attempts.push({views: allViews, format: "A2"});

    var lastErr = "Drawing sheet layout failed";
    for (attempt in attempts) {
      final opts = new MechanicalSheetOptions(sheetId: "M101", project: "Materia", title: assembly.name,
        number: "M101", format: attempt.format, portrait: false, bomTitle: "PARTS LIST",
        bomRows: bomRows.length > 0 ? bomRows : null, showDimensions: true);
      switch DrawingSvgExporter.toSheetWithScale(attempt.views, opts) {
        case Ok(res):
          return Ok({sheet: res.sheet, bomLineCount: bomRows.length, viewCount: attempt.views.length});
        case Err(reason):
          lastErr = reason;
      }
    }
    return Err('Drawing sheet composition failed: $lastErr');
  }

  static function writeDrawingFile(composed:ComposedSheet, outputPath:String, format:String, overwrite:Bool,
      write:(Sheet, String) -> Result<Void, String>):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    _ = try ensureParentDirectory(outputPath).mapErr(msg -> CommandError("io_failed", msg));
    if (write(composed.sheet, outputPath) is Err(reason)) {
      return Err(CommandError("export_failed", 'Drawing $format export failed for "$outputPath": $reason'));
    }
    final size = fileSizeBytes(outputPath);
    if (size <= 0) {
      return Err(CommandError("export_failed", 'Drawing $format export wrote empty file at "$outputPath"'));
    }
    return Ok(new BlueprintExportFileInfo(format, outputPath, size, 0, composed.bomLineCount, 0, 0));
  }

  static function buildDrawingBomRows(assembly:EvaluatedAssembly):Array<DrawingBomRow> {
    final rows:Array<DrawingBomRow> = [];
    final bomLines = assembly.billOfMaterials();
    if (bomLines.length > 0) {
      for (i in 0...bomLines.length) {
        final line = bomLines[i];
        final qtyStr = formatQuantity(line.quantity);
        final unitTrim = line.unit.trim();
        final qtyDisplay = (unitTrim != "" && unitTrim != "ea") ? '$qtyStr $unitTrim' : qtyStr;
        rows.push(new DrawingBomRow('${i + 1}', line.partNumber,
          truncateText(line.description, MAX_DRAWING_BOM_DESC_CHARS), qtyDisplay, ""));
      }
      return rows;
    }
    final counts = new Map<String, {partId:String, desc:String, qty:Int}>();
    final order:Array<String> = [];
    for (occ in assembly.resolved) {
      final existing = counts.get(occ.componentId);
      if (existing == null) {
        counts.set(occ.componentId, {partId: occ.componentId, desc: occ.label, qty: 1});
        order.push(occ.componentId);
      } else {
        counts.set(occ.componentId, {partId: existing.partId, desc: existing.desc, qty: existing.qty + 1});
      }
    }
    for (i in 0...order.length) {
      final entry = counts.get(order[i]);
      if (entry != null) {
        rows.push(new DrawingBomRow('${i + 1}', entry.partId,
          truncateText(entry.desc, MAX_DRAWING_BOM_DESC_CHARS), '${entry.qty}', ""));
      }
    }
    return rows;
  }

  // ---- Inspection Metadata Helpers ----

  static function collectParamInfos(assembly:EvaluatedAssembly):Array<BlueprintParamInfo> {
    // Gather min/max hints from component inputs that bind directly to an assembly param.
    final minByParam = new Map<String, Float>();
    final maxByParam = new Map<String, Float>();
    for (occ in assembly.resolved) {
      final specByName = new Map<String, componentkit.ComponentDescriptor.InputSpec>();
      for (spec in occ.descriptor.inputs) specByName.set(spec.name, spec);
      for (inputName => assign in occ.authoredInputs) {
        final expr = assign.expression.trim();
        final spec = specByName.get(inputName);
        if (spec == null) continue;
        final ctrl = occ.interfaceState.controls.get(inputName);
        final hints = ctrl?.hints ?? spec.hints;
        if (hints.minimum == null && hints.maximum == null) continue;
        for (p in assembly.params) {
          final matchesId = p.id != null && (expr == '#${p.id}.value' || expr == '#${p.id}');
          final matchesName = expr == 'param.${p.name}.value' || expr == 'param.${p.name}';
          if (!matchesId && !matchesName) continue;
          if (hints.minimum != null) {
            final prev = minByParam.get(p.name);
            minByParam.set(p.name, prev == null ? hints.minimum : Math.max(prev, hints.minimum));
          }
          if (hints.maximum != null) {
            final prev = maxByParam.get(p.name);
            maxByParam.set(p.name, prev == null ? hints.maximum : Math.min(prev, hints.maximum));
          }
        }
      }
    }

    final out:Array<BlueprintParamInfo> = [];
    for (p in assembly.params) {
      final described = describeValue(p.value);
      out.push(new BlueprintParamInfo(p.name, p.id, described.display, described.numeric, described.type,
        described.unit, p.exported, p.formula, p.expression, minByParam.get(p.name), maxByParam.get(p.name), null));
    }
    return out;
  }

  static function describeValue(val:Null<Value>):{
    display:String,
    numeric:Null<Float>,
    type:String,
    unit:Null<String>
  } {
    if (val == null) return {display: "null", numeric: null, type: "null", unit: null};
    return switch val {
      case Nil: {display: "null", numeric: null, type: "null", unit: null};
      case Boolean(b): {display: b ? "true" : "false", numeric: null, type: "bool", unit: null};
      case Text(s): {display: s, numeric: null, type: "string", unit: null};
      case Number(n, dim):
        final unit = dim == "" ? null : (QuantityUnits.displayUnit(dim) == "" ? dim : QuantityUnits.displayUnit(dim));
        final disp = unit != null ? '${formatQuantity(n)}$unit' : formatQuantity(n);
        {display: disp, numeric: round3(n), type: dim == "" ? "number" : 'quantity:$dim', unit: unit};
      case List(items):
        final parts = [for (it in items) describeValue(it).display];
        {display: '[${parts.join(", ")}]', numeric: null, type: "list", unit: null};
      case Record(_):
        {display: "{...}", numeric: null, type: "record", unit: null};
    };
  }

  static function collectBomRows(assembly:EvaluatedAssembly):Array<BlueprintBomRowInfo> {
    final out:Array<BlueprintBomRowInfo> = [];
    for (line in assembly.billOfMaterials()) {
      var componentId:Null<String> = null;
      var componentVersion:Null<String> = null;
      for (src in line.sources) {
        final occ = assembly.occurrence(src);
        if (occ != null) {
          componentId = occ.componentId;
          componentVersion = occ.version;
          break;
        }
      }
      out.push(new BlueprintBomRowInfo(line.partNumber, line.description, line.quantity, line.unit,
        normalizeBomUnit(line.unit), line.category, line.manufacturer, componentId, componentVersion,
        [for (s in line.sources) s]));
    }
    return out;
  }

  // ---- Pure Utility Helpers ----

  static function normalizeFormat(raw:String):Result<String, String> {
    return switch raw.trim().toLowerCase() {
      case "step", "stp": Ok("step");
      case "stl": Ok("stl");
      case "bom-json", "bom_json", "bomjson": Ok("bom-json");
      case "bom-csv", "bom_csv", "bomcsv": Ok("bom-csv");
      case "mjcf", "mjcf-xml", "xml": Ok("mjcf");
      case "pdf", "drawing-pdf": Ok("pdf");
      case "svg", "drawing-svg": Ok("svg");
      case "dxf", "drawing-dxf": Ok("dxf");
      case "bundle", "all": Ok("bundle");
      default:
        Err('Unsupported ADR-006 export format "$raw" (expected: step, stl, bom-json, bom-csv, mjcf, pdf, svg, dxf, bundle)');
    };
  }

  static function defaultSuffixForFormat(format:String):String {
    return switch format {
      case "step": ".step";
      case "stl": ".stl";
      case "bom-json": ".bom.json";
      case "bom-csv": ".bom.csv";
      case "mjcf": ".mjcf.xml";
      case "pdf": ".drawing.pdf";
      case "svg": ".drawing.svg";
      case "dxf": ".drawing.dxf";
      default: "";
    };
  }

  static function resolveSingleOutputPath(outputPath:Null<String>, outputDir:Null<String>,
      sourceFilePath:Null<String>, slug:String, format:String):String {
    if (outputPath != null && outputPath.trim() != "") return outputPath.trim();
    final fileName = slug + defaultSuffixForFormat(format);
    if (outputDir != null && outputDir.trim() != "") {
      return Path.of(outputDir.trim()).join(fileName).toString();
    }
    if (sourceFilePath != null && sourceFilePath.trim() != "") {
      final parent = Path.of(sourceFilePath).parent();
      if (parent != null) return parent.join(fileName).toString();
    }
    return fileName;
  }

  static function resolveBundleDir(explicitDir:Null<String>, sourceFilePath:Null<String>, slug:String):String {
    if (explicitDir != null && explicitDir.trim() != "") return explicitDir.trim();
    if (sourceFilePath != null && sourceFilePath.trim() != "") {
      final parent = Path.of(sourceFilePath).parent();
      if (parent != null) return parent.join("exports").join(slug).toString();
    }
    return Path.of("exports").join(slug).toString();
  }

  static function slugForName(raw:String):String {
    final out = new StringBuilder();
    var lastDash = true;
    for (cp in raw.codePoints()) {
      final isUpper = cp >= 65 && cp <= 90;
      final isLower = cp >= 97 && cp <= 122;
      final isDigit = cp >= 48 && cp <= 57;
      if (isUpper) {
        out.appendChar(cp + 32);
        lastDash = false;
      } else if (isLower || isDigit) {
        out.appendChar(cp);
        lastDash = false;
      } else if (!lastDash) {
        out.appendChar(45);
        lastDash = true;
      }
    }
    var slug = out.toString();
    while (slug.endsWith("-")) slug = slug.removeSuffix("-");
    return slug == "" ? "blueprint-assembly" : slug;
  }

  static function sourceKindLabel(kind:ComponentSourceKind):String {
    return switch kind {
      case Code: "code";
      case HxonPart: "hxonPart";
      case PinnedAsset: "pinnedAsset";
      case Assembly: "assembly";
    };
  }

  static function normalizeBomUnit(unit:String):String {
    return switch unit.trim().toLowerCase() {
      case "m", "meter", "metre", "meters", "metres": "m";
      case "m2", "sqm": "m2";
      case "kg": "kg";
      case "l", "liter", "litre": "l";
      default: "piece";
    };
  }

  static function parseOccurrenceId(portRef:String):Null<String> {
    final split = portRef.splitOnce(".");
    if (split == null) return null;
    final occ = split.before.trim();
    return occ == "" ? null : occ;
  }

  static function formatQuantity(qty:Float):String {
    final rounded = Math.round(qty);
    if (Math.abs(qty - rounded) <= 1e-6) return '$rounded';
    return '${qty.roundTo(4)}';
  }

  static function csvCell(raw:String):String {
    if (!raw.contains(",") && !raw.contains('"') && !raw.contains("\n") && !raw.contains("\r")) {
      return raw;
    }
    return '"' + raw.replace('"', '""') + '"';
  }

  static function truncateText(raw:String, maxChars:Int):String {
    final trimmed = raw.trim();
    if (trimmed.codePointCount() <= maxChars) return trimmed;
    final keep = maxChars > 3 ? maxChars - 3 : maxChars;
    var count = 0;
    for (idx in trimmed.indices()) {
      if (count == keep) return trimmed.slice(trimmed.startIndex(), idx).trim() + "...";
      count++;
    }
    return trimmed;
  }

  static function ensureParentDirectory(filePath:String):Result<Void, String> {
    final parent = Path.of(filePath).parent();
    if (parent == null) return Ok();
    final dirPath = parent.toString();
    if (dirPath == "" || dirPath == ".") return Ok();
    return ensureDirectory(dirPath);
  }

  static function ensureDirectory(dirPath:String):Result<Void, String> {
    if (Files.metadata(dirPath).isOk()) return Ok();
    return Files.createDirectory(Path.of(dirPath))
      .mapErr(error -> 'Cannot create directory "$dirPath": ${error.describe()}');
  }

  static function fileSizeBytes(filePath:String):Int {
    return switch Files.metadata(filePath) {
      case Ok(meta): meta.size.toInt();
      case Err(_): 0;
    };
  }

  static function jObj(fields:Array<JsonField>):JsonValue
    return JsonValue.Object(JsonObject.of(fields));

  static function countMap<K, V>(map:Map<K, V>):Int {
    var n = 0;
    for (_ in map) n++;
    return n;
  }

  static function round3(v:Float):Float return v.roundTo(3);

  static function round4(v:Float):Float return v.roundTo(4);
}
