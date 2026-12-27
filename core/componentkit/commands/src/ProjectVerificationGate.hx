package componentkit.commands;

import cadkit.Shape;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.BlueprintIntegrity;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import cadkit.parametric.CompiledBlueprintCache;
import cadkit.parametric.PlacementFrames;
import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentRegistry;
import componentkit.commands.BlueprintCommandService.BlueprintParamOverride;
import componentkit.commands.ExtensionCatalog.ExtensionCapability;
import componentkit.commands.MachiningJobExtension.MachiningJobAttachment;
import componentkit.commands.MissionJobExtension.MissionJobAttachment;
import componentkit.commands.PressBrakeJobExtension.PressBrakeJobAttachment;
import componentkit.commands.PrintJobExtension.PrintJobAttachment;
import componentkit.commands.WireCutJobExtension.WireCutJobAttachment;
import haxeon.mcp.CommandError;
import materia.project.HxonInput;
import projectkit.authoring.BlueprintBomDocument;
import projectkit.authoring.BlueprintLockfileController;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentProjectDiscovery;
import projectkit.authoring.ProjectModel.ProjectLink;
import projectkit.authoring.ProjectReader;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Request parameters for unified engineering verification (`materia verify` / `project.verify`). */
@:wire struct ProjectVerifyRequest {
  /** Filesystem path to `materia.project.hxon` (or `*.project.hxon`) or an ADR-006 `*.assembly.hxon`. */
  @:minLength(1) public final path:String;
  /** Optional declarative variant ID when verifying a `.project.hxon` manifest (defaults to `defaultVariant`). */
  @:minLength(1) public final variant:Null<String> = null;
  /** Optional parameter overrides (`name=value` or `<occurrence>.<input>=value`). */
  public final params:Null<Array<BlueprintParamOverride>> = null;
  /** Skip 3D OCCT solid compilation and interference/clearance checks for fast pure-data verification. */
  public final skip_geometry:Bool = false;
  /** Samples per bounded kinematic joint during swept clearance audit (default 5). */
  public final sweep_samples:Null<Int> = null;
  /** Optional floor height in mm for support verification. */
  public final floor_z:Null<Float> = null;
  /** Optional cycle-time budget ceiling in seconds. */
  public final max_cycle_time_s:Null<Float> = null;
  /** Optional total estimated assembly mass budget ceiling in kilograms. */
  public final max_mass_kg:Null<Float> = null;
  /** Optional total estimated BOM cost budget ceiling in USD. */
  public final max_cost_usd:Null<Float> = null;
}

/** One structured diagnostic finding emitted by the engineering verification gate. */
@:wire struct ProjectVerifyFinding {
  public final check:String;
  public final severity:String;
  public final code:String;
  public final subject:String;
  public final message:String;
}

/** Rollup counters for a unified verification run. */
@:wire struct ProjectVerifySummary {
  public final errors:Int;
  public final warnings:Int;
  public final checks_passed:Int;
  public final checks_total:Int;
}

/** Check 1: Lockfile pinning and `.assembly.hxon` schema/resolution integrity. */
@:wire struct LockfileVerifyCheck {
  public final passed:Bool;
  public final status:String;
  public final lockfile_path:Null<String>;
  public final assembly_name:String;
  public final occurrences:Int;
  public final unresolved:Int;
  public final schema_errors:Int;
  public final findings:Array<String>;
}

/** Check 2: 3D OCCT solid validity, interference, mate contact, and kinematic sweep audit. */
@:wire struct GeometryVerifyCheck {
  public final passed:Bool;
  public final skipped:Bool;
  public final solids:Int;
  public final valid_solids:Int;
  public final interferences:Int;
  public final sweep_collisions:Int;
  public final sweep_joints:Int;
  public final sweep_samples:Int;
  public final mate_contacts:Int;
  public final max_mate_gap_mm:Float;
  public final total_volume_mm3:Float;
  /** Overall axis-aligned bounds `[minX, minY, minZ, maxX, maxY, maxZ]` in mm, or null when skipped/empty. */
  public final bounds_mm:Null<Array<Float>>;
  /** Overall bounding box dimensions `[sizeX, sizeY, sizeZ]` in mm, or null when skipped/empty. */
  public final size_mm:Null<Array<Float>>;
}

/** Per-attachment validation record inside Check 3 (`jobs`). */
@:wire struct JobAttachmentVerifyInfo {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final source:String;
  public final path:String;
  public final valid:Bool;
  public final errors:Array<String>;
}

/** Check 3: Attached `.job.hxon` envelope, stroke, reach, torque, and tonnage audit. */
@:wire struct JobsVerifyCheck {
  public final passed:Bool;
  public final count:Int;
  public final attachments:Array<JobAttachmentVerifyInfo>;
}

/** Cycle-time estimate contribution from one attached declarative job. */
@:wire struct CycleTimeBreakdown {
  public final id:String;
  public final kind:String;
  public final label:String;
  public final estimated_seconds:Float;
  public final process_distance_mm:Float;
  public final operations:Int;
}

/** Check 4: Deterministic estimated cycle time and optional `--max-cycle-time` budget gate. */
@:wire struct CycleTimeVerifyCheck {
  public final passed:Bool;
  public final estimated_seconds:Float;
  public final max_seconds:Null<Float>;
  public final breakdown:Array<CycleTimeBreakdown>;
}

/** Check 5: BOM rollup, estimated mass/cost, and optional `--max-mass` / `--max-cost` budget gates. */
@:wire struct BomVerifyCheck {
  public final passed:Bool;
  public final lines:Int;
  public final total_parts:Int;
  public final occurrences:Int;
  public final estimated_mass_kg:Float;
  public final max_mass_kg:Null<Float>;
  public final estimated_cost_usd:Float;
  public final max_cost_usd:Null<Float>;
  public final mass_source:String;
  public final priced_items:Int;
}

/** All 5 structured engineering check outcomes. */
@:wire struct ProjectVerifyChecks {
  public final lockfile:LockfileVerifyCheck;
  public final geometry:GeometryVerifyCheck;
  public final jobs:JobsVerifyCheck;
  public final cycle_time:CycleTimeVerifyCheck;
  public final bom:BomVerifyCheck;
}

/** Unified structured engineering verification report returned by `materia verify` and `project.verify`. */
@:wire struct ProjectVerifyResult {
  public final kind:String;
  public final path:String;
  public final variant:Null<String>;
  public final passed:Bool;
  public final summary:ProjectVerifySummary;
  public final checks:ProjectVerifyChecks;
  public final findings:Array<ProjectVerifyFinding>;
}

/** MCP RPC service exposing `project.verify`. */
interface ProjectVerifyCommandService {
  /**
   * Run the unified 5-check engineering verification gate (lockfile/schema, 3D solid geometry &
   * interference/sweep audit, attached job envelope/tonnage/reach audit, deterministic cycle-time
   * estimation, and BOM/mass/cost budget verification) on a `.project.hxon` or `.assembly.hxon`.
   */
  @:readOnly
  @:name("project.verify")
  public function verify(request:ProjectVerifyRequest):Result<ProjectVerifyResult, CommandError>;
}

/** Register `project.verify` on a `CommandRegistry`. */
function projectVerifyCommands(handler:ProjectVerifyCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<ProjectVerifyCommandService>(handler);

private typedef ResolvedVerifyTarget = {
  final rootPath:String;
  final variantId:Null<String>;
  final attachments:Array<ResolvedAttachment>;
}

private typedef ResolvedAttachment = {
  final link:ProjectLink;
  final fullPath:String;
}

private typedef EvaluatedJobAttachment = {
  final id:String;
  final kind:String;
  final label:String;
  final payload:ExtensionCapability;
}

private typedef GeometryAuditOutcome = {
  final check:GeometryVerifyCheck;
  final volumeByOccMm3:Map<String, Float>;
}

private typedef CycleEstimate = {
  final seconds:Float;
  final distanceMm:Float;
  final operations:Int;
}

/**
 * Unified headless engineering verification gate evaluating an ADR-006 project (`materia.project.hxon`)
 * or standalone `.assembly.hxon` across 5 structured checks:
 *   1. `lockfile` — `.assembly.hxon` schema & `materia.lock.hxon` pinning integrity
 *   2. `geometry` — 3D OCCT solid compilation, interference, fixed-mate support, and kinematic sweep
 *   3. `jobs` — attached `.job.hxon` envelope, stroke, reach, torque, and tonnage audit
 *   4. `cycle_time` — deterministic process cycle-time estimation & optional `--max-cycle-time` gate
 *   5. `bom` — BOM rollup, estimated mass/cost, and optional `--max-mass` / `--max-cost` gates
 *
 * Guarantees deterministic native OCCT cleanup (`CompiledBlueprintCache.close()` and temporary `Shape.close()`
 * via `defer`) with zero handle leaks on every pass and failure path.
 */
class ProjectVerificationGate implements ProjectVerifyCommandService {
  static inline final DEFAULT_SWEEP_SAMPLES:Int = 5;
  static inline final DEFAULT_DENSITY_KG_M3:Float = 2700.0;
  static inline final TOTAL_CHECKS:Int = 5;

  final catalog:ExtensionCatalog;

  public function new(?catalog:ExtensionCatalog) {
    this.catalog = catalog ?? ExtensionCatalog.builtin();
  }

  public function verify(request:ProjectVerifyRequest):Result<ProjectVerifyResult, CommandError> {
    _ = try validateRequestOptions(request);
    final target = try resolveTarget(request.path, request.variant);
    final loaded = try loadAssembly(target.rootPath, request.params);
    final assembly = loaded.assembly;
    final registry = loaded.registry;

    final findings:Array<ProjectVerifyFinding> = [];

    // 1. Lockfile & schema integrity
    final lockCheck = evaluateLockfileAndSchema(target.rootPath, assembly, loaded.hadParamOverrides, findings);

    // 2. 3D solid geometry & interference / clearance audit
    final geomOutcome = if (request.skip_geometry) {
      skippedGeometryOutcome();
    } else {
      evaluateGeometry(assembly, registry, request, findings);
    };

    // 3. Attached .job.hxon envelope, tonnage & reach audit
    final jobsOutcome = evaluateJobAttachments(target.attachments, assembly, findings);

    // 4. Deterministic estimated cycle-time & budget gate
    final cycleCheck = evaluateCycleTime(jobsOutcome.payloads, request.max_cycle_time_s, findings);

    // 5. BOM rollup, mass & cost budget gate
    final bomCheck = evaluateBom(assembly, geomOutcome.volumeByOccMm3, request.max_mass_kg, request.max_cost_usd,
      findings);

    var checksPassed = 0;
    if (lockCheck.passed) checksPassed++;
    if (geomOutcome.check.passed) checksPassed++;
    if (jobsOutcome.check.passed) checksPassed++;
    if (cycleCheck.passed) checksPassed++;
    if (bomCheck.passed) checksPassed++;

    var errorCount = 0;
    var warningCount = 0;
    for (f in findings) {
      if (f.severity == "error") {
        errorCount++;
      } else if (f.severity == "warning") {
        warningCount++;
      }
    }

    final passed = checksPassed == TOTAL_CHECKS && errorCount == 0;
    final summary = ProjectVerifySummary(errorCount, warningCount, checksPassed, TOTAL_CHECKS);
    final checks = ProjectVerifyChecks(lockCheck, geomOutcome.check, jobsOutcome.check, cycleCheck, bomCheck);
    return Ok(ProjectVerifyResult("verify", request.path, target.variantId, passed, summary, checks, findings));
  }

  /** Format a human-readable engineering gate summary for `--human` CLI output. */
  public static function formatHuman(res:ProjectVerifyResult):String {
    final status = res.passed ? "PASS" : "FAIL";
    final variantText = res.variant == null ? "" : ' [variant=${res.variant}]';
    final geomText = if (res.checks.geometry.skipped) {
      "skipped";
    } else {
      '${res.checks.geometry.passed ? "ok" : "FAIL"} (${res.checks.geometry.solids} solids, '
        + '${res.checks.geometry.interferences} interferences, ${res.checks.geometry.sweep_collisions} sweep collisions)';
    };
    final lines:Array<String> = [
      '$status ${res.path}$variantText (${res.summary.checks_passed}/${res.summary.checks_total} checks, '
        + '${res.summary.errors} errors, ${res.summary.warnings} warnings)',
      '  1. lockfile:   ${res.checks.lockfile.passed ? "ok" : "FAIL"} (${res.checks.lockfile.status}, '
        + '${res.checks.lockfile.occurrences} occurrences)',
      '  2. geometry:   $geomText',
      '  3. jobs:       ${res.checks.jobs.passed ? "ok" : "FAIL"} (${res.checks.jobs.count} attachment(s))',
      '  4. cycle_time: ${res.checks.cycle_time.passed ? "ok" : "FAIL"} '
        + '(${res.checks.cycle_time.estimated_seconds}s)',
      '  5. bom:        ${res.checks.bom.passed ? "ok" : "FAIL"} (${res.checks.bom.lines} lines, '
        + '${res.checks.bom.total_parts} parts, ${res.checks.bom.estimated_mass_kg} kg, '
        + '$$${res.checks.bom.estimated_cost_usd})'
    ];
    for (f in res.findings) {
      lines.push('  [${f.severity.toUpperCase()}] ${f.check}/${f.code} (${f.subject}): ${f.message}');
    }
    return lines.join("\n");
  }

  // ---- Input Validation & Target Resolution ----

  static function validateRequestOptions(request:ProjectVerifyRequest):Result<Void, CommandError> {
    if (request.sweep_samples != null && (request.sweep_samples < 1 || request.sweep_samples > 25)) {
      return Err(CommandError("invalid_sweep_samples",
        'sweep_samples must be between 1 and 25 (got ${request.sweep_samples})'));
    }
    if (request.floor_z != null && !Math.isFinite(request.floor_z)) {
      return Err(CommandError("invalid_floor_z", "floor_z must be a finite number in mm"));
    }
    if (request.max_cycle_time_s != null && (!Math.isFinite(request.max_cycle_time_s)
      || request.max_cycle_time_s < 0.0)) {
      return Err(CommandError("invalid_budget", "max_cycle_time_s must be finite and non-negative"));
    }
    if (request.max_mass_kg != null && (!Math.isFinite(request.max_mass_kg) || request.max_mass_kg < 0.0)) {
      return Err(CommandError("invalid_budget", "max_mass_kg must be finite and non-negative"));
    }
    if (request.max_cost_usd != null && (!Math.isFinite(request.max_cost_usd) || request.max_cost_usd < 0.0)) {
      return Err(CommandError("invalid_budget", "max_cost_usd must be finite and non-negative"));
    }
    return Ok();
  }

  static function resolveTarget(inputPath:String, variant:Null<String>):Result<ResolvedVerifyTarget, CommandError> {
    final absPath = HxonInput.absolutePath(inputPath);
    final lower = absPath.toLowerCase();
    if (lower.endsWith(".project.hxon")) {
      final source = try Files.readText(absPath)
        .mapErr(e -> CommandError("io_failed", 'Cannot read "$inputPath": ${e.describe()}'));
      final model = try ProjectReader.parse(absPath, source).mapErr(msg -> CommandError("invalid_project", msg));
      return switch model.content {
        case Generator(_):
          Err(CommandError("unsupported_project_kind",
            'Project "${model.name}" is a generator project; materia verify requires an ADR-006 document project or .assembly.hxon'));
        case Documents(_, _):
          final resolved = try model.resolveVariant(variant).mapErr(msg -> CommandError("invalid_variant", msg));
          final rootPath = resolveRelativePath(absPath, resolved.root.source);
          final attachments:Array<ResolvedAttachment> = [
            for (att in resolved.attachments)
              {link: att, fullPath: resolveRelativePath(absPath, att.source)}
          ];
          Ok({rootPath: rootPath, variantId: resolved.variant?.id, attachments: attachments});
      };
    }
    if (lower.endsWith(".assembly.hxon")) {
      if (variant != null && variant.trim() != "") {
        return Err(CommandError("invalid_variant",
          'Cannot specify --variant "$variant" when verifying a standalone .assembly.hxon file'));
      }
      return Ok({rootPath: absPath, variantId: null, attachments: []});
    }
    return Err(CommandError("unsupported_file",
      'Unsupported file type for verify: "$inputPath" (expected .project.hxon or .assembly.hxon)'));
  }

  function loadAssembly(rootPath:String, params:Null<Array<BlueprintParamOverride>>):Result<{
    assembly:EvaluatedAssembly,
    registry:ComponentRegistry,
    hadParamOverrides:Bool
  }, CommandError> {
    final rawSource = try Files.readText(rootPath)
      .mapErr(e -> CommandError("io_failed", 'Cannot read "$rootPath": ${e.describe()}'));
    if (!ComponentProjectDiscovery.isBlueprintAssembly(rawSource)) {
      return Err(CommandError("not_blueprint_assembly",
        'Assembly "$rootPath" is not an ADR-006 ComponentAssembly (.assembly.hxon)'));
    }
    final registry = ComponentRegistry();
    _ = try catalog.registerBlueprints(registry).mapErr(msg -> CommandError("registry_failed", msg));
    final parent = Path.of(rootPath).parent();
    if (parent != null) {
      _ = try ComponentProjectDiscovery.registerProjectContext(registry, parent.toString(), rawSource, rootPath)
        .mapErr(msg -> CommandError("registry_failed", msg));
    }

    final hadOverrides = params != null && params.length > 0;
    final effectiveSource = if (params != null && params.length > 0) {
      try applyParamOverrides(rawSource, registry, params)
        .mapErr(msg -> CommandError("param_override_failed", msg));
    } else {
      rawSource;
    };

    final evaluated = try ComponentAssembly.open(effectiveSource, registry)
      .mapErr(msg -> CommandError("load_failed", msg));
    return Ok({assembly: evaluated, registry: registry, hadParamOverrides: hadOverrides});
  }

  // ---- Check 1: Lockfile & Schema Integrity ----

  static function evaluateLockfileAndSchema(rootPath:String, assembly:EvaluatedAssembly, hadParamOverrides:Bool,
      findings:Array<ProjectVerifyFinding>):LockfileVerifyCheck {
    var schemaErrors = 0;
    for (diag in assembly.diagnostics) {
      if (diag.severity == Error) {
        schemaErrors++;
        findings.push(ProjectVerifyFinding("lockfile", "error", "schema.error", assembly.name, diag.describe()));
      } else if (diag.severity == Warning) {
        findings.push(ProjectVerifyFinding("lockfile", "warning", "schema.warning", assembly.name, diag.describe()));
      }
    }
    for (u in assembly.unresolved) {
      schemaErrors++;
      findings.push(ProjectVerifyFinding("lockfile", "error", "schema.unresolved", u.id,
        'Unresolved occurrence #${u.id} (${u.componentId ?? u.alias}): ${u.diagnostic.message}'));
    }

    final lockRes = BlueprintLockfileController.verifySiblingLockfile(rootPath, assembly, hadParamOverrides);
    if (!lockRes.ok) {
      final code = lockRes.status == "drifted" ? "lockfile.drifted" : "lockfile.corrupted";
      for (msg in lockRes.findings) {
        findings.push(ProjectVerifyFinding("lockfile", "error", code, lockRes.path ?? rootPath, msg));
      }
      if (lockRes.findings.length == 0) {
        findings.push(ProjectVerifyFinding("lockfile", "error", code, lockRes.path ?? rootPath,
          'Lockfile verification failed (status=${lockRes.status})'));
      }
    } else if (lockRes.status == "missing") {
      findings.push(ProjectVerifyFinding("lockfile", "warning", "lockfile.missing", rootPath,
        "No sibling materia.lock.hxon lockfile found"));
    }

    final passed = schemaErrors == 0 && assembly.unresolved.length == 0 && lockRes.ok;
    return LockfileVerifyCheck(passed, lockRes.status, lockRes.path, assembly.name, assembly.resolved.length,
      assembly.unresolved.length, schemaErrors, lockRes.findings);
  }

  // ---- Check 2: 3D Solid Geometry & Interference / Clearance Audit ----

  static function skippedGeometryOutcome():GeometryAuditOutcome {
    return {
      check: GeometryVerifyCheck(true, true, 0, 0, 0, 0, 0, 0, 0, 0.0, 0.0, null, null),
      volumeByOccMm3: Map<String, Float>()
    };
  }

  static function evaluateGeometry(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      request:ProjectVerifyRequest, findings:Array<ProjectVerifyFinding>):GeometryAuditOutcome {
    final cache = CompiledBlueprintCache();
    defer cache.close();

    final compiledByOcc = Map<String, CompiledBlueprint>();
    final volumeByOccMm3 = Map<String, Float>();
    var compileErrorCount = 0;

    for (occ in assembly.resolved) {
      final bp = occ.blueprint;
      if (bp == null) {
        compileErrorCount++;
        findings.push(ProjectVerifyFinding("geometry", "error", "geometry.missing_blueprint", occ.id,
          'Occurrence #${occ.id} (${occ.componentId}) has no evaluated blueprint'));
        continue;
      }
      switch cache.getOrCompile(bp, null, registry) {
        case Ok(cached):
          compiledByOcc.set(occ.id, cached.borrowCompiled());
        case Err(reason):
          compileErrorCount++;
          findings.push(ProjectVerifyFinding("geometry", "error", "geometry.compile_failed", occ.id,
            'Occurrence #${occ.id} (${occ.componentId}) compile failed: $reason'));
      }
    }

    var solidCount = 0;
    var validSolids = 0;
    var invalidSolidCount = 0;
    var totalVolumeMm3 = 0.0;

    var hasBounds = false;
    var minX = 0.0;
    var minY = 0.0;
    var minZ = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;
    var maxZ = 0.0;

    for (occ in assembly.resolved) {
      final compiled = compiledByOcc.get(occ.id);
      if (compiled == null) continue;
      final shape = compiled.part.shape;
      final occSolids = countSolids(shape);
      final occVol = safeVolumeMm3(shape);
      solidCount += occSolids;
      if (occSolids > 0 && occVol > 0.0 && Math.isFinite(occVol)) {
        validSolids += occSolids;
        totalVolumeMm3 += occVol;
        volumeByOccMm3.set(occ.id, occVol);
      } else {
        invalidSolidCount++;
        findings.push(ProjectVerifyFinding("geometry", "error", "geometry.invalid_solid", occ.id,
          'Occurrence #${occ.id} (${occ.componentId}) has invalid or zero-volume solid geometry '
          + '(solids=$occSolids, volume=${round3(occVol)} mm³)'));
      }

      if (occ.pose.isValid()) {
        final box = computeWorldBounds(shape, occ.pose);
        if (box != null) {
          if (!hasBounds) {
            hasBounds = true;
            minX = box.minX;
            minY = box.minY;
            minZ = box.minZ;
            maxX = box.maxX;
            maxY = box.maxY;
            maxZ = box.maxZ;
          } else {
            if (box.minX < minX) minX = box.minX;
            if (box.minY < minY) minY = box.minY;
            if (box.minZ < minZ) minZ = box.minZ;
            if (box.maxX > maxX) maxX = box.maxX;
            if (box.maxY > maxY) maxY = box.maxY;
            if (box.maxZ > maxZ) maxZ = box.maxZ;
          }
        }
      }
    }

    final integrityOpts:BlueprintIntegrityOptions = request.floor_z == null ? {} : {floorZ: request.floor_z};
    final report = BlueprintIntegrity.checkCompiled(assembly, compiledByOcc, integrityOpts);
    for (err in report.errors()) {
      findings.push(ProjectVerifyFinding("geometry", "error", err.code, err.subject, err.message));
    }
    for (warn in report.diagnostics.warnings()) {
      findings.push(ProjectVerifyFinding("geometry", "warning", "integrity.warning", assembly.name, warn));
    }

    var maxMateGap = 0.0;
    for (contact in report.mateContacts) {
      if (Math.isFinite(contact.distance) && contact.distance > maxMateGap) {
        maxMateGap = contact.distance;
      }
    }

    final hasBoundedKinematic = assembly.mates.any(m -> m.isKinematic() && m.hasLimits());
    final samplesPerJoint = request.sweep_samples ?? DEFAULT_SWEEP_SAMPLES;
    var sweepOk = true;
    var sweepJoints = 0;
    var sweepSamples = 0;
    var sweepCollisions = 0;
    if (hasBoundedKinematic) {
      switch BlueprintIntegrity.checkSweepCompiled(assembly, registry, compiledByOcc, samplesPerJoint,
        integrityOpts) {
        case Ok(sweep):
          sweepOk = sweep.isOk();
          sweepJoints = sweep.jointsSwept;
          sweepSamples = sweep.samplesChecked;
          sweepCollisions = sweep.collisionSamples.length;
          for (err in sweep.errors()) {
            findings.push(ProjectVerifyFinding("geometry", "error", err.code, err.subject, err.message));
          }
        case Err(reason):
          sweepOk = false;
          findings.push(ProjectVerifyFinding("geometry", "error", "integrity.sweep.failed", assembly.name, reason));
      }
    }

    final boundsMm:Null<Array<Float>> = hasBounds
      ? [round3(minX), round3(minY), round3(minZ), round3(maxX), round3(maxY), round3(maxZ)]
      : null;
    final sizeMm:Null<Array<Float>> = hasBounds
      ? [round3(maxX - minX), round3(maxY - minY), round3(maxZ - minZ)]
      : null;

    final passed = compileErrorCount == 0 && invalidSolidCount == 0 && report.isOk() && sweepOk;
    return {
      check: GeometryVerifyCheck(passed, false, solidCount, validSolids, report.overlaps.length, sweepCollisions,
        sweepJoints, sweepSamples, report.mateContacts.length, round3(maxMateGap), round3(totalVolumeMm3), boundsMm,
        sizeMm),
      volumeByOccMm3: volumeByOccMm3
    };
  }

  static function countSolids(shape:Shape):Int {
    if (shape.kind() == CadKit.ShapeKind.Solid) return 1;
    return shape.subshapeCount(CadKit.ShapeKind.Solid);
  }

  static function safeVolumeMm3(shape:Shape):Float {
    final vol = shape.volume();
    return Math.isFinite(vol) ? vol : 0.0;
  }

  static function computeWorldBounds(shape:Shape, pose:BlueprintPose):Null<{
    minX:Float,
    minY:Float,
    minZ:Float,
    maxX:Float,
    maxY:Float,
    maxZ:Float
  }> {
    final frame = BlueprintCompiler.poseToFrame(pose);
    final placed = PlacementFrames.fromAssemblyFrame(frame).location.apply(shape);
    defer placed.close();
    final box = placed.bounds();
    final low = box.get_min();
    final high = box.get_max();
    return {
      minX: low.get_x(),
      minY: low.get_y(),
      minZ: low.get_z(),
      maxX: high.get_x(),
      maxY: high.get_y(),
      maxZ: high.get_z()
    };
  }

  // ---- Check 3: Attached .job.hxon Envelope, Tonnage & Reach Audit ----

  function evaluateJobAttachments(attachments:Array<ResolvedAttachment>, assembly:EvaluatedAssembly,
      findings:Array<ProjectVerifyFinding>):{
        check:JobsVerifyCheck,
        payloads:Array<EvaluatedJobAttachment>
      } {
    final infos:Array<JobAttachmentVerifyInfo> = [];
    final payloads:Array<EvaluatedJobAttachment> = [];
    var allValid = true;

    for (att in attachments) {
      final link = att.link;
      final fullPath = att.fullPath;
      final text = switch Files.readText(fullPath) {
        case Ok(src): src;
        case Err(e):
          allValid = false;
          final msg = 'Cannot read attachment "${link.source}": ${e.describe()}';
          findings.push(ProjectVerifyFinding("jobs", "error", "job.io_failed", link.id, msg));
          infos.push(JobAttachmentVerifyInfo(link.id, link.label, link.kindName, link.source, fullPath, false, [msg]));
          continue;
      };

      final rootKind = extractRootKind(text);
      final contrib = catalog.resolveDocumentKind(link.kindName, fullPath, rootKind);
      if (contrib == null) {
        allValid = false;
        final msg = 'No registered DocumentKindContribution for "${link.kindName}" (${link.source})';
        findings.push(ProjectVerifyFinding("jobs", "error", "job.unsupported_kind", link.id, msg));
        infos.push(JobAttachmentVerifyInfo(link.id, link.label, link.kindName, link.source, fullPath, false, [msg]));
        continue;
      }

      switch contrib.validateAttachment(fullPath, text, assembly) {
        case Ok(res):
          final errs = res.errors.copy();
          var attValid = res.valid && errs.length == 0;
          if (!attValid) {
            allValid = false;
            for (err in errs) {
              findings.push(ProjectVerifyFinding("jobs", "error", "job.validation", link.id, err));
            }
          } else {
            switch contrib.buildAttachmentPayload(fullPath, text, assembly) {
              case Ok(payload) if (payload != null):
                payloads.push({id: link.id, kind: contrib.kind(), label: link.label, payload: payload});
              case Ok(_):
              case Err(err):
                attValid = false;
                allValid = false;
                errs.push(err);
                findings.push(ProjectVerifyFinding("jobs", "error", "job.payload_failed", link.id, err));
            }
          }
          infos.push(JobAttachmentVerifyInfo(link.id, link.label, contrib.kind(), link.source, fullPath, attValid,
            errs));
        case Err(problem):
          allValid = false;
          findings.push(ProjectVerifyFinding("jobs", "error", "job.validation", link.id, problem));
          infos.push(JobAttachmentVerifyInfo(link.id, link.label, contrib.kind(), link.source, fullPath, false,
            [problem]));
      }
    }

    return {
      check: JobsVerifyCheck(allValid, attachments.length, infos),
      payloads: payloads
    };
  }

  static function extractRootKind(source:String):Null<String> {
    return switch Document.parse(source) {
      case Ok(doc) if (doc.roots.length == 1): doc.roots[0].kind;
      default: null;
    };
  }

  // ---- Check 4: Deterministic Cycle-Time Estimation & Budget Gate ----

  static function evaluateCycleTime(payloads:Array<EvaluatedJobAttachment>, maxCycleTimeS:Null<Float>,
      findings:Array<ProjectVerifyFinding>):CycleTimeVerifyCheck {
    final breakdown:Array<CycleTimeBreakdown> = [];
    var totalSeconds = 0.0;

    for (entry in payloads) {
      final est = estimatePayloadCycleTime(entry.payload);
      if (est == null) continue;
      totalSeconds += est.seconds;
      breakdown.push(CycleTimeBreakdown(entry.id, entry.kind, entry.label, round3(est.seconds),
        round3(est.distanceMm), est.operations));
    }

    var passed = true;
    if (maxCycleTimeS != null && totalSeconds > maxCycleTimeS + 1e-6) {
      passed = false;
      findings.push(ProjectVerifyFinding("cycle_time", "error", "budget.cycle_time_exceeded", "cycle_time",
        'Estimated cycle time (${round3(totalSeconds)}s) exceeds budget max_cycle_time_s (${round3(maxCycleTimeS)}s)'));
    }

    return CycleTimeVerifyCheck(passed, round3(totalSeconds), maxCycleTimeS, breakdown);
  }

  static function estimatePayloadCycleTime(payload:ExtensionCapability):Null<CycleEstimate> {
    if (payload is MachiningJobAttachment) return estimateMachiningCycle(payload);
    if (payload is PrintJobAttachment) return estimatePrintCycle(payload);
    if (payload is WireCutJobAttachment) return estimateWireCutCycle(payload);
    if (payload is MissionJobAttachment) return estimateMissionCycle(payload);
    if (payload is PressBrakeJobAttachment) return estimatePressBrakeCycle(payload);
    return null;
  }

  static function estimateMachiningCycle(job:MachiningJobAttachment):CycleEstimate {
    var totalSeconds = 0.0;
    var totalDistanceMm = 0.0;
    var lastToolId:Null<String> = null;

    for (op in job.operations) {
      if (lastToolId != null && lastToolId != op.toolId) {
        totalSeconds += 5.0;
      }
      lastToolId = op.toolId;

      final tool = job.toolById(op.toolId);
      final toolDia = (tool != null && tool.diameter > 0.0) ? tool.diameter : 6.0;
      final feedMmS = Math.max(op.feedrate / 60.0, 0.1);
      final stepdown = if (op.stepdown != null && op.stepdown > 0.0) op.stepdown else Math.min(op.depth, toolDia * 0.5);
      final passes = Math.max(1, Math.ceil(op.depth / Math.max(stepdown, 0.1)));
      final bx = op.boundsX ?? job.stock.x;
      final by = op.boundsY ?? job.stock.y;

      final opDistMm = switch op.kind {
        case "facing":
          final stepover = Math.max(toolDia * 0.5, 0.5);
          final lines = Math.max(1, Math.ceil(by / stepover));
          passes * (lines * bx + by);
        case "pocket":
          final stepover = Math.max(toolDia * 0.45, 0.5);
          final lines = Math.max(1, Math.ceil(by / stepover));
          passes * (lines * bx + 2.0 * (bx + by));
        case "profile":
          passes * 2.0 * (bx + by);
        case "drill":
          final holes = (op.boundsX != null && op.boundsY != null) ? 4 : 1;
          holes * op.depth * 1.5;
        default:
          passes * (bx + by);
      };

      totalDistanceMm += opDistMm;
      totalSeconds += opDistMm / feedMmS + 2.0;
    }

    return {seconds: totalSeconds, distanceMm: totalDistanceMm, operations: job.operations.length};
  }

  static function estimatePrintCycle(job:PrintJobAttachment):CycleEstimate {
    final printSpeed = Math.max(job.extruder.printSpeed, 1.0);
    final travelSpeed = Math.max(job.extruder.travelSpeed, 1.0);
    final layerH = Math.max(job.extruder.layerHeight, 0.05);
    final lineW = Math.max(job.extruder.lineWidth, 0.1);

    var totalSeconds = 0.0;
    var totalDistanceMm = 0.0;

    for (mv in job.moves) {
      final dx = mv.to[0] - mv.from[0];
      final dy = mv.to[1] - mv.from[1];
      final dz = mv.to[2] - mv.from[2];
      final dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
      totalDistanceMm += dist;
      totalSeconds += dist / (mv.extrude ? printSpeed : travelSpeed);
    }

    for (region in job.regions) {
      final layers = Math.max(1, Math.ceil(region.height / layerH));
      final perimeter = region.kind == "cylinder"
        ? Math.PI * (region.x + region.y) * 0.5
        : 2.0 * (region.x + region.y);
      final area = region.kind == "cylinder"
        ? Math.PI * (region.x * 0.5) * (region.y * 0.5)
        : region.x * region.y;

      final solidLayers = Math.min(layers, 6);
      final infillLayers = Math.max(0, layers - solidLayers);
      final wallDist = layers * perimeter * region.walls;
      final solidDist = solidLayers * (area / lineW);
      final sparseDist = infillLayers * (area * (region.infill / 100.0) / lineW);
      final printDist = wallDist + solidDist + sparseDist;
      final travelDist = layers * perimeter * 0.5;

      totalDistanceMm += printDist + travelDist;
      totalSeconds += printDist / printSpeed + travelDist / travelSpeed;
    }

    return {
      seconds: totalSeconds,
      distanceMm: totalDistanceMm,
      operations: job.regions.length + job.moves.length
    };
  }

  static function estimateWireCutCycle(job:WireCutJobAttachment):CycleEstimate {
    final feedMmS = Math.max(job.wire.feedrate / 60.0, 0.1);
    var totalSeconds = 0.0;
    var totalDistanceMm = 0.0;

    for (cut in job.cuts) {
      for (i in 1...cut.waypoints.length) {
        final prev = cut.waypoints[i - 1];
        final cur = cut.waypoints[i];
        final dlx = cur.left[0] - prev.left[0];
        final dly = cur.left[1] - prev.left[1];
        final dru = cur.right[0] - prev.right[0];
        final drv = cur.right[1] - prev.right[1];
        final leftDist = Math.sqrt(dlx * dlx + dly * dly);
        final rightDist = Math.sqrt(dru * dru + drv * drv);
        final segDist = Math.max(leftDist, rightDist);
        totalDistanceMm += segDist;
        totalSeconds += segDist / feedMmS;
      }
      totalSeconds += 2.0;
    }

    return {seconds: totalSeconds, distanceMm: totalDistanceMm, operations: job.cuts.length};
  }

  static function estimateMissionCycle(job:MissionJobAttachment):CycleEstimate {
    var singleCycleSeconds = 0.0;
    var singleCycleDistanceMm = 0.0;
    var prevPose:Null<Array<Float>> = null;
    final prevJoints = Map<String, Float>();

    for (step in job.steps) {
      final speed = Math.max(step.speedMmS, 1.0);
      var stepDist = 0.0;
      final pose = step.pose;
      if (pose != null) {
        if (prevPose != null) {
          final dx = pose[0] - prevPose[0];
          final dy = pose[1] - prevPose[1];
          final dz = pose[2] - prevPose[2];
          stepDist = Math.sqrt(dx * dx + dy * dy + dz * dz);
        }
        prevPose = pose;
      } else if (step.jointTargets.length > 0) {
        for (target in step.jointTargets) {
          final prev = prevJoints.get(target.axis) ?? 0.0;
          final delta = Math.abs(target.value - prev);
          if (delta > stepDist) stepDist = delta;
          prevJoints.set(target.axis, target.value);
        }
      }

      final moveTime = stepDist / speed;
      final dwellTime = if (step.durationS != null) {
        step.durationS;
      } else if (step.kind == "dwell" || step.kind == "pick" || step.kind == "place"
        || step.kind == "fasten" || step.kind == "tend") {
        job.cycle.dwellDefaultS;
      } else {
        0.0;
      };

      singleCycleDistanceMm += stepDist;
      singleCycleSeconds += moveTime + dwellTime;
    }

    final repeats = job.cycle.repeatCount > 1 ? job.cycle.repeatCount : 1;
    return {
      seconds: singleCycleSeconds * repeats,
      distanceMm: singleCycleDistanceMm * repeats,
      operations: job.steps.length * repeats
    };
  }

  static function estimatePressBrakeCycle(job:PressBrakeJobAttachment):CycleEstimate {
    var totalSeconds = 0.0;
    var totalDistanceMm = 0.0;
    var prevX = 0.0;
    var prevR = 0.0;

    for (bend in job.bends) {
      final dx = Math.abs(bend.backgaugeXMm - prevX);
      final dr = Math.abs(bend.backgaugeRMm - prevR);
      prevX = bend.backgaugeXMm;
      prevR = bend.backgaugeRMm;

      final indexDist = Math.max(dx, dr);
      final indexTime = indexDist / 150.0;
      final downSpeed = Math.max(bend.bendSpeedMmS, 1.0);
      final upSpeed = downSpeed * 2.5;
      final ramTime = bend.ramStrokeMm / downSpeed + bend.ramStrokeMm / upSpeed;
      final handlingTime = 1.5;

      totalDistanceMm += indexDist + bend.ramStrokeMm * 2.0;
      totalSeconds += indexTime + ramTime + bend.dwellS + handlingTime;
    }

    return {seconds: totalSeconds, distanceMm: totalDistanceMm, operations: job.bends.length};
  }

  // ---- Check 5: BOM Rollup, Mass & Cost Budget ----

  static function evaluateBom(assembly:EvaluatedAssembly, volumeByOccMm3:Map<String, Float>,
      maxMassKg:Null<Float>, maxCostUsd:Null<Float>, findings:Array<ProjectVerifyFinding>):BomVerifyCheck {
    final bomLines = assembly.billOfMaterials();
    var totalPartsFloat = 0.0;
    for (line in bomLines) {
      final normUnit = BlueprintBomDocument.normalizeUnit(line.unit).unwrapOr("piece");
      if (normUnit == "piece") {
        totalPartsFloat += line.quantity;
      } else {
        totalPartsFloat += Math.max(1, line.sources.length);
      }
    }
    final totalParts = Math.round(totalPartsFloat);

    var totalMassKg = 0.0;
    var facetMassCount = 0;
    var geomMassCount = 0;
    var totalCostUsd = 0.0;
    var pricedItems = 0;

    for (occ in assembly.resolved) {
      final bp = occ.blueprint;
      final purchasing = bp?.facet("machinekit.purchasing");

      final facetMass = extractFacetMassKg(bp);
      if (facetMass != null && facetMass > 0.0) {
        totalMassKg += facetMass;
        facetMassCount++;
      } else {
        final volMm3 = volumeByOccMm3.get(occ.id);
        if (volMm3 != null && volMm3 > 0.0) {
          final density = materialDensityKgPerM3(bp);
          totalMassKg += (volMm3 / 1e9) * density;
          geomMassCount++;
        }
      }

      if (purchasing != null) {
        final unitCost = extractCostUsd(purchasing.fields);
        if (unitCost != null) {
          final qty = numericField(purchasing.fields, "quantity") ?? 1.0;
          totalCostUsd += unitCost * Math.max(qty, 0.0);
          pricedItems++;
        }
      }
      final bomFacet = bp?.facet("machinekit.bom");
      if (bomFacet != null) {
        final itemsVal = bomFacet.fields.get("items");
        if (itemsVal != null) {
          if (itemsVal is List(items)) {
            for (item in items) {
              if (item is Record(fields)) {
                final itemCost = extractCostUsd(fields);
                if (itemCost != null) {
                  final qty = numericField(fields, "quantity") ?? 1.0;
                  totalCostUsd += itemCost * Math.max(qty, 0.0);
                  pricedItems++;
                }
              }
            }
          }
        }
      }
    }

    final massSource = if (facetMassCount > 0 && geomMassCount > 0) {
      "mixed";
    } else if (facetMassCount > 0) {
      "facet";
    } else if (geomMassCount > 0) {
      "geometry";
    } else {
      "none";
    };

    var passed = true;
    if (maxMassKg != null && totalMassKg > maxMassKg + 1e-6) {
      passed = false;
      findings.push(ProjectVerifyFinding("bom", "error", "budget.mass_exceeded", assembly.name,
        'Estimated mass (${round3(totalMassKg)} kg) exceeds budget max_mass_kg (${round3(maxMassKg)} kg)'));
    }
    if (maxCostUsd != null && totalCostUsd > maxCostUsd + 1e-6) {
      passed = false;
      findings.push(ProjectVerifyFinding("bom", "error", "budget.cost_exceeded", assembly.name,
        'Estimated cost ($$${round3(totalCostUsd)}) exceeds budget max_cost_usd ($$${round3(maxCostUsd)})'));
    }

    return BomVerifyCheck(passed, bomLines.length, totalParts, assembly.resolved.length, round3(totalMassKg),
      maxMassKg, round3(totalCostUsd), maxCostUsd, massSource, pricedItems);
  }

  static function extractFacetMassKg(bp:Null<Blueprint>):Null<Float> {
    if (bp == null) return null;
    for (facetKind in ["machinekit.purchasing", "physics", "physical", "mass"]) {
      final facet = bp.facet(facetKind);
      if (facet == null) continue;
      for (key in ["mass", "massKg", "mass_kg"]) {
        final v = numericField(facet.fields, key);
        if (v != null && v > 0.0) return v;
      }
    }
    return null;
  }

  static function extractCostUsd(fields:Map<String, Value>):Null<Float> {
    for (key in ["unitCostUsd", "unit_cost_usd", "costUsd", "cost_usd", "cost", "price"]) {
      final v = numericField(fields, key);
      if (v != null && v >= 0.0) return v;
    }
    return null;
  }

  static function materialDensityKgPerM3(bp:Null<Blueprint>):Float {
    final matFacet = bp?.facet("materialkit.material");
    if (matFacet == null) return DEFAULT_DENSITY_KG_M3;
    final explicitDensity = numericField(matFacet.fields, "density");
    if (explicitDensity != null && explicitDensity > 0.0) return explicitDensity;
    final matId = switch matFacet.fields.get("id") {
      case Text(s): s.trim().toLowerCase();
      default: "";
    };
    if (matId == "") return DEFAULT_DENSITY_KG_M3;
    if (matId.contains("stainless") || matId.contains("304") || matId.contains("316")) return 7930.0;
    if (matId.contains("steel")) return 7850.0;
    if (matId.contains("cast-iron") || matId.contains("iron")) return 7200.0;
    if (matId.contains("brass") || matId.contains("bronze") || matId.contains("copper")) return 8500.0;
    if (matId.contains("aluminum") || matId.contains("aluminium")) return 2700.0;
    if (matId.contains("mineral") || matId.contains("epoxy") || matId.contains("granite")) return 2300.0;
    if (matId.contains("polycarbonate") || matId.contains("pla") || matId.contains("abs")
      || matId.contains("delrin") || matId.contains("pom") || matId.contains("nylon")) {
      return 1200.0;
    }
    if (matId.contains("foam") || matId.contains("eps")) return 25.0;
    return DEFAULT_DENSITY_KG_M3;
  }

  static function numericField(fields:Map<String, Value>, key:String):Null<Float> {
    final val = fields.get(key);
    if (val == null) return null;
    return switch val {
      case Number(n, _) if (Math.isFinite(n)): n;
      default: null;
    };
  }

  // ---- Parameter Override & Path Utilities ----

  static function applyParamOverrides(source:String, registry:ComponentRegistry,
      overrides:Array<BlueprintParamOverride>):Result<String, String> {
    final baseline = try ComponentAssembly.open(source, registry);
    var currentSource = source;
    final topParams = Map<String, Value>();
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
        final existing = occ.resolvedInputs.get(inputName);
        final coerced = switch [parsedVal, existing] {
          case [Number(n, ""), Number(_, dim)] if (dim != ""): Value.Number(n, dim);
          default: parsedVal;
        };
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

    var hasTop = false;
    for (_ in topParams) {
      hasTop = true;
      break;
    }
    if (hasTop) {
      currentSource = try ComponentAssembly.applyParams(currentSource, topParams);
    }
    for (edit in inputEdits) {
      currentSource = try ComponentAssembly.setInput(currentSource, edit.occId, edit.inputName, edit.value);
    }
    return Ok(currentSource);
  }

  static function parseOverrideValue(raw:String):Result<Value, String> {
    final probe = 'assembly "p" { param "v" { value = $raw } }';
    final doc = switch Document.parse(probe) {
      case Ok(d): d;
      case Err(_): return Ok(Value.Text(raw));
    };
    final expr = doc.roots[0].children[0].field("value")?.expression;
    if (expr == null) return Ok(Value.Text(raw));
    final eval = Evaluator(ComponentAssembly.context(), ["v" => expr]);
    return switch eval.resolve("v") {
      case Ok(v): Ok(v);
      case Err(_): Ok(Value.Text(raw));
    };
  }

  static function resolveRelativePath(baseFile:String, target:String):String {
    final p = Path.of(target);
    if (p.isAbsolute()) return target;
    final parent = Path.of(baseFile).parent();
    return parent == null ? target : parent.join(target).toString();
  }

  static function round3(v:Float):Float return v.roundTo(3);
}
