package componentkit.commands;

import cadkit.Shape;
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
import componentkit.commands.BlueprintCommandService;
import drawingkit.Sheet;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import haxeon.mcp.CommandError;
import materia.project.HxonInput;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ComponentProjectDiscovery;
import projectkit.drawing.AssemblyDrawingMerge;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.text.StringBuilder;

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
class BlueprintCommandHandler implements BlueprintCommandService {
  static inline final DEFAULT_SWEEP_SAMPLES:Int = 5;
  final catalog:ExtensionCatalog;

  public function new(?catalog:ExtensionCatalog) {
    this.catalog = catalog ?? ExtensionCatalog.builtin();
  }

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

  function loadAssembly(path:Null<String>, source:Null<String>, sourcePath:Null<String>,
      params:Null<Array<BlueprintParamOverride>>):Result<LoadedBlueprint, CommandError> {
    if (path == null && source == null) {
      return Err(CommandError("missing_input", 'Provide either "path" or "source"'));
    }
    if (path != null && source != null) {
      return Err(CommandError("ambiguous_input", 'Provide either "path" or "source", not both'));
    }
    final resolvedPath = path != null
      ? HxonInput.absolutePath(path) : (sourcePath != null ? HxonInput.absolutePath(sourcePath) : null);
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

  function buildRegistry(resolvedPath:Null<String>, source:String):Result<ComponentRegistry, String> {
    final registry = new ComponentRegistry();
    _ = try catalog.registerBlueprints(registry);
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
    final size = try BlueprintAssemblyExport.exportStep(assembly, id -> compiledByOcc.get(id), outputPath)
      .mapErr(msg -> CommandError("export_failed", msg));
    return Ok(new BlueprintExportFileInfo("step", outputPath, size, 0, 0, 0, 0));
  }

  static function exportStlFile(assembly:EvaluatedAssembly, compiledByOcc:Map<String, CompiledBlueprint>,
      outputPath:String, linearDeflection:Null<Float>,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    if (linearDeflection != null && (!Math.isFinite(linearDeflection) || linearDeflection <= 0.0)) {
      return Err(CommandError("invalid_deflection",
        'STL deflection must be finite and positive (got $linearDeflection)'));
    }
    final res = try BlueprintAssemblyExport.exportStl(assembly, id -> compiledByOcc.get(id), outputPath,
      linearDeflection).mapErr(msg -> CommandError("export_failed", msg));
    return Ok(new BlueprintExportFileInfo("stl", outputPath, res.byteSize, res.triangleCount, 0, 0, 0));
  }

  static function exportBomJsonFile(assembly:EvaluatedAssembly, slug:String, outputPath:String,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    final res = try BlueprintAssemblyExport.exportBomJson(assembly, slug, outputPath)
      .mapErr(msg -> CommandError("io_failed", msg));
    return Ok(new BlueprintExportFileInfo("bom-json", outputPath, res.byteSize, 0, res.bomLineCount, 0, 0));
  }

  static function exportBomCsvFile(assembly:EvaluatedAssembly, outputPath:String,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    final res = try BlueprintAssemblyExport.exportBomCsv(assembly, outputPath)
      .mapErr(msg -> CommandError("io_failed", msg));
    return Ok(new BlueprintExportFileInfo("bom-csv", outputPath, res.byteSize, 0, res.bomLineCount, 0, 0));
  }

  static function exportMjcfFile(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledByOcc:Map<String, CompiledBlueprint>, slug:String, outputPath:String,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    final res = try BlueprintAssemblyExport.exportMjcf(assembly, registry, id -> compiledByOcc.get(id), slug,
      outputPath).mapErr(msg -> CommandError("export_failed", msg));
    return Ok(new BlueprintExportFileInfo("mjcf", outputPath, res.byteSize, 0, 0, res.bodyCount, res.jointCount));
  }

  static function composeDrawingSheet(assembly:EvaluatedAssembly, compiledByOcc:Map<String, CompiledBlueprint>,
      slug:String):Result<ComposedSheet, String> {
    final composed = try BlueprintAssemblyExport.composeDrawingSheet(assembly, slug, id -> compiledByOcc.get(id));
    return Ok({sheet: composed.sheet, bomLineCount: composed.bomLineCount, viewCount: composed.viewCount});
  }

  static function writeDrawingFile(composed:ComposedSheet, outputPath:String, format:String, overwrite:Bool,
      write:(Sheet, String) -> Result<Void, String>):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    _ = try BlueprintAssemblyExport.ensureParentDirectory(outputPath).mapErr(msg -> CommandError("io_failed", msg));
    if (write(composed.sheet, outputPath) is Err(reason)) {
      return Err(CommandError("export_failed", 'Drawing $format export failed for "$outputPath": $reason'));
    }
    final size = BlueprintAssemblyExport.fileSizeBytes(outputPath);
    if (size <= 0) {
      return Err(CommandError("export_failed", 'Drawing $format export wrote empty file at "$outputPath"'));
    }
    return Ok(new BlueprintExportFileInfo(format, outputPath, size, 0, composed.bomLineCount, 0, 0));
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

  static function slugForName(raw:String):String return BlueprintAssemblyExport.slugForName(raw);

  static function sourceKindLabel(kind:ComponentSourceKind):String {
    return switch kind {
      case Code: "code";
      case HxonPart: "hxonPart";
      case PinnedAsset: "pinnedAsset";
      case Assembly: "assembly";
    };
  }

  static function normalizeBomUnit(unit:String):String return BlueprintAssemblyExport.normalizeBomUnit(unit);

  static function parseOccurrenceId(portRef:String):Null<String> {
    final split = portRef.splitOnce(".");
    if (split == null) return null;
    final occ = split.before.trim();
    return occ == "" ? null : occ;
  }

  static function formatQuantity(qty:Float):String return AssemblyDrawingMerge.formatQuantity(qty);

  static function ensureDirectory(dirPath:String):Result<Void, String>
    return BlueprintAssemblyExport.ensureDirectory(dirPath);

  static function countMap<K, V>(map:Map<K, V>):Int {
    var n = 0;
    for (_ in map) n++;
    return n;
  }

  static function round3(v:Float):Float return v.roundTo(3);

  static function round4(v:Float):Float return v.roundTo(4);
}
