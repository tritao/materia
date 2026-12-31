package materia.cad.blueprint.commands;

import materia.cad.authoring.CadPartFormatProvider;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.component.ComponentRegistry;
import materia.cad.blueprint.commands.BlueprintCommandService;
import materia.drawing.Sheet;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import haxeon.mcp.CommandError;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.project.HxonInput;
import materia.project.authoring.BlueprintLockfileController;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentProjectDiscovery;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;

private typedef BlueprintInput = {
  final source:String;
  final filePath:Null<String>;
}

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
  static final SECTIONS:ReadonlyArray<String> = ["summary", "poses", "mates", "mass", "bom", "clashes", "joints"];
  final renderBackend:Null<ShadedMeshRenderBackend>;

  public function new(final catalog:ExtensionCatalog, ?renderBackend:ShadedMeshRenderBackend) {
    this.renderBackend = renderBackend;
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

  /** Evaluate an ADR-006 `.assembly.hxon` file with optional `--param` overrides for attachment validation. */
  public function evaluateAssembly(path:String,
      ?params:Array<BlueprintParamOverride>):Result<EvaluatedAssembly, CommandError> {
    return loadAssembly(path, null, null, params).map(loaded -> loaded.assembly);
  }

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
      out.push(BlueprintParamOverride(name, value));
    }
    return Ok(out);
  }

  /** The `blueprint.export` format a CLI `--format` token or output path extension names. */
  public static function resolveExportFormat(rawFormat:Null<String>,
      outputPath:Null<String>):Result<String, String> {
    if (rawFormat != null && rawFormat.trim() != "") {
      return normalizeFormat(rawFormat);
    }
    if (outputPath != null && outputPath.trim() != "") {
      final lower = outputPath.trim().toLowerCase();
      if (lower.endsWith(".step") || lower.endsWith(".stp")) return Ok("step");
      if (lower.endsWith(".stl")) return Ok("stl");
      if (lower.endsWith(".bom.json") || lower.endsWith(".json")) return Ok("bom_json");
      if (lower.endsWith(".bom.csv") || lower.endsWith(".csv")) return Ok("bom_csv");
      if (lower.endsWith(".mjcf.xml") || lower.endsWith(".mjcf") || lower.endsWith(".xml")) return Ok("mjcf");
      if (lower.endsWith(".pdf")) return Ok("drawing_pdf");
      if (lower.endsWith(".svg")) return Ok("drawing_svg");
      if (lower.endsWith(".dxf")) return Ok("drawing_dxf");
      if (lower.endsWith(".png")) return Ok("render_png");
      return Err('Cannot infer ADR-006 export format from "$outputPath"; pass --format <step|stl|bom-json|bom-csv|mjcf|pdf|svg|dxf|png|bundle>');
    }
    return Err("Specify --format <step|stl|bom-json|bom-csv|mjcf|pdf|svg|dxf|png|bundle> or an --out path with extension");
  }

  /** Where the CLI writes an export without `--out`: beside the assembly file. */
  public function defaultExportPath(path:String, format:String,
      ?params:Array<BlueprintParamOverride>):Result<String, CommandError> {
    final loaded = try loadAssembly(path, null, null, params);
    final slug = BlueprintAssemblyExport.slugForName(loaded.assembly.name);
    final parent = Path.of(loaded.filePath ?? path).parent() ?? Path.of(".");
    return Ok(format == "bundle"
      ? parent.join("exports").join(slug).toString() : parent.join(slug + defaultSuffixForFormat(format)).toString());
  }

  /** Evaluate and tessellate a `.assembly.hxon` file into shaded mesh items with deterministic OCCT cleanup. */
  public function shadedItemsForPath(path:String):Result<Array<ShadedMeshItem>, CommandError> {
    final loaded = try loadAssembly(path, null, null, null);
    final assembly = loaded.assembly;
    if (assembly.hasErrors() || assembly.unresolved.length > 0) {
      return Err(CommandError("assembly_error", 'Assembly "${assembly.name}" has unresolved occurrences or errors'));
    }
    final ctx = compileAllOccurrences(assembly, loaded.registry);
    defer ctx.cache.close();
    if (ctx.compileErrors.length > 0) {
      return Err(CommandError("compile_failed", ctx.compileErrors.join("; ")));
    }
    return BlueprintAssemblyExport.buildShadedItems(assembly, id -> ctx.compiledByOcc.get(id))
      .mapErr(msg -> CommandError("tessellate_failed", msg));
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
    final lines:Array<String> = [];
    final summary = res.summary;
    if (summary != null) {
      lines.push('Assembly: ${summary.name} (id=${summary.id}, unit=${summary.lengthUnit})');
      lines.push('  parameters: ${summary.parameters.length}, occurrences: ${summary.resolvedCount}, unresolved: ${summary.unresolvedCount}');
      final bounds = summary.bounds;
      if (bounds != null) lines.push('  size: ${bounds.size.x} x ${bounds.size.y} x ${bounds.size.z} mm');
      for (p in summary.parameters) {
        lines.push('  param ${p.name} = ${p.value}' + (p.unit != null ? ' (${p.unit})' : ''));
      }
      for (problem in summary.diagnostics) lines.push('  error: $problem');
    }
    for (j in res.joints ?? []) {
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
    final integritySummary = BlueprintIntegritySummary(report.isOk(), report.occurrencesChecked,
      report.overlaps.length, [
        for (ov in report.overlaps)
          BlueprintOverlapSummary(ov.a, ov.b, round3(ov.volume),
          Math.isFinite(ov.allowedVolume) ? round3(ov.allowedVolume) : 0.0)
      ],
      report.mateContacts.length, allFixedTouching, [
        for (err in reportErrors) BlueprintIntegrityFinding(err.code, err.subject, err.message)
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
          BlueprintSweepSummary(true, sweep.isOk(), sweep.jointsSwept, sweep.samplesChecked,
            sweep.collisionSamples.length, [
              for (err in sweepErrors) BlueprintIntegrityFinding(err.code, err.subject, err.message)
            ]);
        case Err(reason):
          errors.push('Kinematic sweep failed: $reason');
          BlueprintSweepSummary(true, false, 0, 0, 0,
            [BlueprintIntegrityFinding("integrity.sweep.failed", assembly.name, reason)]);
      }
    } else {
      BlueprintSweepSummary(false, true, 0, 0, 0, []);
    };

    final valid = errors.length == 0 && lockSummary.ok && integritySummary.ok && sweepSummary.ok
      && assembly.unresolved.length == 0 && ctx.compileErrors.length == 0;
    return Ok(BlueprintCheckResult("component_assembly", request.path ?? request.source_path, assembly.name,
      valid, assembly.resolved.length, assembly.unresolved.length, countMap(ctx.compiledByOcc), lockSummary,
      integritySummary, sweepSummary, errors.length == 0 ? null : errors.join("; ")));
  }

  public function inspect(request:BlueprintInspectRequest):Result<BlueprintInspectResult, CommandError> {
    final include = request.include ?? ["summary", "poses", "mates"];
    for (section in include) {
      if (!SECTIONS.contains(section)) {
        return Err(CommandError("invalid_input", 'Unknown section "$section" (known: ${SECTIONS.join(", ")})'));
      }
    }
    final loaded = try loadAssembly(request.path, request.source, request.sourcePath, request.params,
      request.variant);
    final ctx = compileAllOccurrences(loaded.assembly, loaded.registry);
    defer ctx.cache.close();
    final problems = ctx.compileErrors;
    var assembly = loaded.assembly;
    if (assembly.pendingTopologyMates.length > 0) {
      final ports = BlueprintAssemblyExport.collectBodyPorts(assembly, id -> ctx.compiledByOcc.get(id));
      switch assembly.resolveWithPortFrames(ports) {
        case Ok(solved): assembly = solved;
        case Err(reason): problems.push('Topology mates could not be solved: $reason');
      }
    }
    final report = BlueprintInspection(assembly, loaded.registry, ctx.cache, ctx.compiledByOcc, problems);
    return Ok(BlueprintInspectResult("component_assembly", request.path ?? request.sourcePath,
      include.contains("summary") ? report.summary() : null, include.contains("poses") ? report.poses() : null,
      include.contains("mates") ? report.mates() : null, include.contains("mass") ? report.mass() : null,
      include.contains("bom") ? report.bom() : null, include.contains("clashes") ? report.clashes() : null,
      include.contains("joints") ? report.joints() : null));
  }

  public function edit(request:BlueprintEditRequest):Result<BlueprintEditResult, CommandError> {
    final path = request.path;
    if (request.write && path == null) return Err(CommandError("invalid_input", "write needs path"));
    final input = try readInput(path, request.source, request.sourcePath);
    final registry = try buildRegistry(input.filePath, input.source)
      .mapErr(msg -> CommandError("registry_failed", msg));
    final edited = try BlueprintEditing.apply(input.source, registry, request);
    // A new `use` may name a local part that the first registry did not load.
    final nextRegistry = try buildRegistry(input.filePath, edited.source)
      .mapErr(msg -> CommandError("registry_failed", msg));
    final assembly = try ComponentAssembly.open(edited.source, nextRegistry)
      .mapErr(msg -> CommandError("invalid_edit", msg));
    final diagnostics = validate(assembly, nextRegistry);
    final ok = diagnostics.length == 0;
    for (note in warnings(assembly, request, edited.id)) diagnostics.push(note);
    var wrotePath:Null<String> = null;
    if (ok && request.write && path != null) {
      final target = input.filePath ?? path;
      if (Files.writeAtomicText(target, edited.source) is Err(error)) {
        return Err(CommandError("io_failed", 'Cannot write "$target": ${error.describe()}'));
      }
      wrotePath = target;
    }
    return Ok(BlueprintEditResult(ok, request.mode, edited.id, edited.source, wrotePath, assembly.resolved.length,
      assembly.unresolved.length, diagnostics));
  }

  /** What a caller should know about an edit that still validates. */
  static function warnings(assembly:EvaluatedAssembly, request:BlueprintEditRequest,
      id:Null<String>):Array<String> {
    final out = [for (d in assembly.diagnostics) if (d.severity != Error) d.describe()];
    if (request.mode == "set_material" && id != null
      && assembly.occurrence(id)?.blueprint?.facet("materialkit.material") != null) {
      out.push('#$id states its own material, which overrides the "material" input');
    }
    return out;
  }

  /** Why `assembly` must not be saved: evaluation errors, parts that do not compile, and mates on absent ports. */
  static function validate(assembly:EvaluatedAssembly, registry:ComponentRegistry):Array<String> {
    final out = [for (d in assembly.diagnostics) if (d.severity == Error) d.describe()];
    for (u in assembly.unresolved) out.push('Unresolved occurrence #${u.id}: ${u.diagnostic.message}');
    final ctx = compileAllOccurrences(assembly, registry);
    defer ctx.cache.close();
    for (problem in ctx.compileErrors) out.push(problem);
    for (mate in assembly.mates) {
      for (end in [mate.from, mate.to]) {
        final split = end.splitOnce(".");
        if (split == null) continue;
        final solid = ctx.compiledByOcc.get(split.before.trim());
        if (solid == null) continue;
        final portName = split.after.trim();
        if (BlueprintCompiler.isFacePort(portName)) {
          if (BlueprintCompiler.resolveFacePort(solid.part.shape, portName) is Err(reason))
            out.push('Mate "${mate.id ?? mate.label}": $reason');
        } else if (solid.ports.get(portName) == null) {
          out.push('Mate "${mate.id ?? mate.label}" names a port that "$end" does not have');
        }
      }
    }
    if (out.length == 0 && assembly.pendingTopologyMates.length > 0) {
      final ports = BlueprintAssemblyExport.collectBodyPorts(assembly, id -> ctx.compiledByOcc.get(id));
      switch assembly.resolveWithPortFrames(ports) {
        case Ok(solved):
          for (d in solved.diagnostics) {
            if (d.severity == Error) out.push(d.describe());
          }
        case Err(reason):
          out.push(reason);
      }
    }
    return out;
  }

  public function export(request:BlueprintExportRequest):Result<BlueprintExportResult, CommandError> {
    final fmt = request.format;
    final loaded = try loadAssembly(request.path, request.source, request.sourcePath, request.params,
      request.variant);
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
    final needsOcct = fmt != "bom_json" && fmt != "bom_csv";
    final ctx = needsOcct ? compileAllOccurrences(assembly, registry) : null;
    defer {
      ctx?.cache?.close();
    }
    if (ctx != null && ctx.compileErrors.length > 0) {
      return Err(CommandError("compile_failed", ctx.compileErrors.join("; ")));
    }

    if (fmt == "bundle") {
      final outDir = request.outputPath;
      _ = try ensureDirectory(outDir).mapErr(msg -> CommandError("io_failed", msg));
      if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing for bundle export"));
      final dir = Path.of(outDir);
      final files:Array<BlueprintExportFileInfo> = [];
      final stepInfo = try exportStepFile(assembly, ctx.compiledByOcc, dir.join(slug + ".step").toString(),
        request.overwrite);
      final stlInfo = try exportStlFile(assembly, ctx.compiledByOcc, dir.join(slug + ".stl").toString(),
        request.linearDeflection, request.overwrite);
      final bomJsonInfo = try exportBomJsonFile(assembly, slug, dir.join(slug + ".bom.json").toString(),
        request.overwrite);
      final bomCsvInfo = try exportBomCsvFile(assembly, dir.join(slug + ".bom.csv").toString(), request.overwrite);
      final mjcfInfo = try exportMjcfFile(assembly, registry, ctx.compiledByOcc, slug,
        dir.join(slug + ".mjcf.xml").toString(), request.overwrite);
      final composed = try composeDrawingSheet(assembly, ctx.compiledByOcc, slug, request)
        .mapErr(msg -> CommandError("export_failed", msg));
      final pdfInfo = try writeDrawingFile(composed, dir.join(slug + ".drawing.pdf").toString(), "drawing_pdf",
        request.overwrite, (sheet, p) -> SheetPdf.write([sheet], p));
      final svgInfo = try writeDrawingFile(composed, dir.join(slug + ".drawing.svg").toString(), "drawing_svg",
        request.overwrite, SheetSvg.write);
      final dxfInfo = try writeDrawingFile(composed, dir.join(slug + ".drawing.dxf").toString(), "drawing_dxf",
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
      for (f in files) totalBytes += f.byteSize;
      return Ok(BlueprintExportResult("component_assembly", "bundle", assembly.name, slug, outDir,
        assembly.resolved.length, totalBytes, stlInfo.triangleCount, bomJsonInfo.bomLineCount, mjcfInfo.bodyCount,
        mjcfInfo.jointCount, files));
    }

    final dest = request.outputPath;
    var renderWidth:Null<Int> = null;
    var renderHeight:Null<Int> = null;
    var renderViews:Null<Array<String>> = null;
    final info = switch fmt {
      case "step":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        try exportStepFile(assembly, ctx.compiledByOcc, dest, request.overwrite);
      case "stl":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        try exportStlFile(assembly, ctx.compiledByOcc, dest, request.linearDeflection, request.overwrite);
      case "bom_json":
        try exportBomJsonFile(assembly, slug, dest, request.overwrite);
      case "bom_csv":
        try exportBomCsvFile(assembly, dest, request.overwrite);
      case "mjcf":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        try exportMjcfFile(assembly, registry, ctx.compiledByOcc, slug, dest, request.overwrite);
      case "drawing_pdf":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        final composed = try composeDrawingSheet(assembly, ctx.compiledByOcc, slug, request)
          .mapErr(msg -> CommandError("export_failed", msg));
        try writeDrawingFile(composed, dest, "drawing_pdf", request.overwrite,
          (sheet, p) -> SheetPdf.write([sheet], p));
      case "drawing_svg":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        final composed = try composeDrawingSheet(assembly, ctx.compiledByOcc, slug, request)
          .mapErr(msg -> CommandError("export_failed", msg));
        try writeDrawingFile(composed, dest, "drawing_svg", request.overwrite, SheetSvg.write);
      case "drawing_dxf":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        final composed = try composeDrawingSheet(assembly, ctx.compiledByOcc, slug, request)
          .mapErr(msg -> CommandError("export_failed", msg));
        try writeDrawingFile(composed, dest, "drawing_dxf", request.overwrite, SheetDxf.write);
      case "render_png":
        if (ctx == null) return Err(CommandError("compile_failed", "Compiled OCCT context missing"));
        final rendered = try exportRenderPngFile(assembly, ctx.compiledByOcc, dest, request, renderBackend);
        renderWidth = rendered.width;
        renderHeight = rendered.height;
        renderViews = rendered.views;
        rendered.file;
      default:
        return Err(CommandError("invalid_format", 'Unsupported format "$fmt"'));
    };

    return Ok(BlueprintExportResult("component_assembly", fmt, assembly.name, slug, info.path,
      assembly.resolved.length, info.byteSize, info.triangleCount, info.bomLineCount, info.bodyCount,
      info.jointCount, [info], renderWidth, renderHeight, renderViews));
  }

  public function populateFasteners(request:BlueprintPopulateFastenersRequest):Result<BlueprintPopulateFastenersResult, CommandError> {
    final loaded = try loadAssembly(request.path, request.source, request.sourcePath, null);
    final populator = catalog.capabilitiesMatching(cap -> cap as? FastenerPopulatorCapability)[0];
    if (populator == null) return Err(CommandError("unavailable", "No fastener populator extension is registered"));
    final result = try populator.populateFasteners(loaded.assembly.source, loaded.registry, request);
    final outputPath = request.outputPath;
    if (outputPath != null) {
      _ = try checkOverwrite(outputPath, request.overwrite);
      if (Files.writeAtomicText(outputPath, result.source) is Err(error)) {
        return Err(CommandError("io_failed", 'Cannot write "$outputPath": ${error.describe()}'));
      }
    }
    return Ok(BlueprintPopulateFastenersResult(result.ok, result.insertedCount, result.skippedExisting,
      result.matches, result.insertedOccurrences, result.warnings, result.source, outputPath));
  }

  /** Evaluate, sweep kinematic joints across `frameCount` poses, and write a horizontal filmstrip PNG. */
  public function renderSweepFilmstrip(path:String, outputPath:String, frameCount:Int,
      ?options:ShadedRenderOptions,
      ?params:Array<BlueprintParamOverride>,
      ?variant:String):Result<{
        assembly:String,
        occurrenceCount:Int,
        jointCount:Int,
        clashCount:Int,
        outputPath:String,
        width:Int,
        height:Int,
        byteSize:Int,
        views:Array<String>,
        triangleCount:Int,
        bodyCount:Int,
        frameCount:Int
      }, CommandError> {
    final loaded = try loadPosable(path, null, null, params, variant);
    final assembly = loaded.assembly;
    final ctx = compileAllOccurrences(assembly, loaded.registry);
    defer ctx.cache.close();
    if (ctx.compileErrors.length > 0) return Err(CommandError("compile_failed", ctx.compileErrors.join("; ")));
    final res = try BlueprintMotionSweep.renderFilmstrip(assembly, loaded.registry, ctx.compiledByOcc, outputPath,
      frameCount, options, renderBackend).mapErr(msg -> CommandError("sweep_failed", msg));
    return Ok({
      assembly: assembly.name,
      occurrenceCount: assembly.resolved.length,
      jointCount: res.jointCount,
      clashCount: res.clashCount,
      outputPath: outputPath,
      width: res.render.width,
      height: res.render.height,
      byteSize: res.render.byteSize,
      views: res.render.views,
      triangleCount: res.render.triangleCount,
      bodyCount: res.render.bodyCount,
      frameCount: res.render.frameCount
    });
  }

  public function sweepMotion(request:BlueprintSweepMotionRequest):Result<BlueprintSweepMotionResult, CommandError> {
    final loaded = try loadPosable(request.path, request.source, request.sourcePath, request.params,
      request.variant);
    final assembly = loaded.assembly;
    final ctx = compileAllOccurrences(assembly, loaded.registry);
    defer ctx.cache.close();
    if (ctx.compileErrors.length > 0) return Err(CommandError("compile_failed", ctx.compileErrors.join("; ")));
    return BlueprintMotionSweep.run(assembly, loaded.registry, ctx.compiledByOcc, request,
      request.path ?? request.sourcePath, renderBackend).mapErr(msg -> CommandError("sweep_failed", msg));
  }

  public function simulateCycle(request:BlueprintSimulateCycleRequest):Result<BlueprintSimulateCycleResult, CommandError> {
    final loaded = try loadPosable(request.path, request.source, request.sourcePath, request.params,
      request.variant);
    final assembly = loaded.assembly;
    final ctx = compileAllOccurrences(assembly, loaded.registry);
    defer ctx.cache.close();
    if (ctx.compileErrors.length > 0) return Err(CommandError("compile_failed", ctx.compileErrors.join("; ")));
    return BlueprintCycleSimulator.run(assembly, loaded.registry, ctx.compiledByOcc, request,
      request.path ?? request.sourcePath, renderBackend).mapErr(msg -> CommandError("cycle_failed", msg));
  }

  // ---- Loading, Registry Discovery & Parameter Overrides ----

  static function readInput(path:Null<String>, source:Null<String>,
      sourcePath:Null<String>):Result<BlueprintInput, CommandError> {
    if (path == null && source == null) {
      return Err(CommandError("missing_input", 'Provide either "path" or "source"'));
    }
    if (path != null && source != null) {
      return Err(CommandError("ambiguous_input", 'Provide either "path" or "source", not both'));
    }
    final resolvedPath = if (path != null) HxonInput.absolutePath(path) else if (sourcePath != null)
      HxonInput.absolutePath(sourcePath) else null;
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
    return Ok({source: rawSource, filePath: resolvedPath});
  }

  /** `source` with the `variant` named by `#id` or label linked on every occurrence of its alias. */
  static function applyVariant(source:String, variant:String):Result<String, CommandError> {
    var doc = try Document.parse(source)
      .mapErr(error -> CommandError("load_failed", error.describe(source)));
    final blocks = doc.roots.length == 1 ? doc.roots[0].children : [];
    final preset = blocks.find(block -> block.kind == "variant"
      && (block.id == variant || (block.labels.length == 1 && block.labels[0] == variant)));
    final id = preset?.id;
    final alias = preset == null ? null : blockText(preset, "of");
    if (id == null || alias == null) return Err(CommandError("unknown_variant", 'Unknown variant "$variant"'));
    final targets:Array<String> = [];
    for (block in blocks) {
      final occurrence = block.id;
      if (block.kind == "component" && occurrence != null && blockText(block, "of") == alias) targets.push(occurrence);
    }
    for (occurrence in targets) {
      final block = doc.byId(occurrence);
      if (block == null) continue;
      doc = switch doc.setField(block, "variant", Json.print(Text(id))) {
        case Ok(next): next;
        case Err(problem): return Err(CommandError("load_failed", problem.describe(doc.source)));
      };
    }
    return Ok(doc.source);
  }

  static function blockText(block:std.document.Block, field:String):Null<String>
    return switch block.field(field)?.expression {
      case Text(text): text;
      default: null;
    };

  /** `loadAssembly`, refusing a machine whose joints cannot be posed. */
  function loadPosable(path:Null<String>, source:Null<String>, sourcePath:Null<String>,
      params:Null<Array<BlueprintParamOverride>>, variant:Null<String>):Result<LoadedBlueprint, CommandError> {
    final loaded = try loadAssembly(path, source, sourcePath, params, variant);
    final assembly = loaded.assembly;
    if (assembly.hasErrors()) {
      final msgs = [for (d in assembly.diagnostics) if (d.severity == Error) d.describe()];
      return Err(CommandError("assembly_error", msgs.join("; ")));
    }
    if (assembly.unresolved.length > 0) {
      final missing = [for (u in assembly.unresolved) '#${u.id} (${u.componentId ?? u.alias})'];
      return Err(CommandError("unresolved_occurrence", 'Unresolved occurrences: ${missing.join(", ")}'));
    }
    return Ok(loaded);
  }

  function loadAssembly(path:Null<String>, source:Null<String>, sourcePath:Null<String>,
      params:Null<Array<BlueprintParamOverride>>, ?variant:String):Result<LoadedBlueprint, CommandError> {
    final input = try readInput(path, source, sourcePath);
    final resolvedPath = input.filePath;
    final rawSource = if (variant == null) input.source else try applyVariant(input.source, variant);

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
    final registry = ComponentRegistry(CadPartFormatProvider());
    _ = try catalog.registerBlueprints(registry);
    if (resolvedPath != null && resolvedPath.trim() != "") {
      final parent = Path.of(resolvedPath).parent();
      if (parent != null) {
        _ = try ComponentProjectDiscovery.registerProjectContext(registry, parent.toString(), source, resolvedPath);
      }
    }
    return Ok(registry);
  }

  internal static function applyParamOverrides(source:String, registry:ComponentRegistry,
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

  static function coerceForInput(val:Value, occ:materia.project.authoring.ComponentAssembly.ResolvedOccurrence,
      inputName:String):Value {
    final existing = occ.resolvedInputs.get(inputName);
    return switch [val, existing] {
      case [Number(n, ""), Number(_, dim)] if (dim != ""): Value.Number(n, dim);
      default: val;
    };
  }

  internal static function parseOverrideValue(raw:String):Result<Value, String> {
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

  // ---- Lockfile Verification ----

  static function verifySiblingLockfile(filePath:Null<String>, assembly:EvaluatedAssembly,
      hadParamOverrides:Bool):BlueprintLockfileSummary {
    final res = BlueprintLockfileController.verifySiblingLockfile(filePath, assembly, hadParamOverrides);
    return BlueprintLockfileSummary(res.status, res.path, res.ok, res.findings);
  }

  // ---- OCCT Compilation & Bounds ----

  static function compileAllOccurrences(assembly:EvaluatedAssembly,
      registry:ComponentRegistry):CompiledAssemblyContext {
    final cache = CompiledBlueprintCache();
    final compiledByOcc = Map<String, CompiledBlueprint>();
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
    return Ok(BlueprintExportFileInfo("step", outputPath, size, 0, 0, 0, 0));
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
    return Ok(BlueprintExportFileInfo("stl", outputPath, res.byteSize, res.triangleCount, 0, 0, 0));
  }

  static function exportRenderPngFile(assembly:EvaluatedAssembly, compiledByOcc:Map<String, CompiledBlueprint>,
      outputPath:String, request:BlueprintExportRequest,
      renderBackend:Null<ShadedMeshRenderBackend>):Result<{
        file:BlueprintExportFileInfo,
        width:Int,
        height:Int,
        views:Array<String>
      }, CommandError> {
    _ = try checkOverwrite(outputPath, request.overwrite);
    final opts:ShadedRenderOptions = {
      width: request.width,
      height: request.height,
      views: request.views,
      azimuthDeg: request.azimuthDeg,
      elevationDeg: request.elevationDeg,
      sectionAxis: request.sectionAxis,
      sectionOffsetMm: request.sectionOffsetMm,
      showEdges: request.showEdges,
      showAxes: request.showAxes,
      showLabels: request.showLabels,
      background: request.background,
      backend: request.backend,
      perspective: request.perspective,
      showGrid: request.showGrid
    };
    final explode = request.explode ?? 0.0;
    var explodeMode = request.explodeMode;
    if (explodeMode == null && explode > 0.0) explodeMode = "mate_axis";
    final explodeCfg:Null<BlueprintAssemblyExport.AssemblyDrawingExportOptions> =
      explode > 0.0 ? {explode: explode, explodeMode: explodeMode} : null;
    final res = try BlueprintAssemblyExport.renderShadedPng(assembly, id -> compiledByOcc.get(id), outputPath, opts,
      renderBackend, explodeCfg).mapErr(msg -> CommandError("export_failed", msg));
    return Ok({
      file: BlueprintExportFileInfo("render_png", outputPath, res.byteSize, res.triangleCount, 0, res.bodyCount, 0),
      width: res.width,
      height: res.height,
      views: res.views
    });
  }

  static function exportBomJsonFile(assembly:EvaluatedAssembly, slug:String, outputPath:String,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    final res = try BlueprintAssemblyExport.exportBomJson(assembly, slug, outputPath)
      .mapErr(msg -> CommandError("io_failed", msg));
    return Ok(BlueprintExportFileInfo("bom_json", outputPath, res.byteSize, 0, res.bomLineCount, 0, 0));
  }

  static function exportBomCsvFile(assembly:EvaluatedAssembly, outputPath:String,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    final res = try BlueprintAssemblyExport.exportBomCsv(assembly, outputPath)
      .mapErr(msg -> CommandError("io_failed", msg));
    return Ok(BlueprintExportFileInfo("bom_csv", outputPath, res.byteSize, 0, res.bomLineCount, 0, 0));
  }

  function mjcfExporter():Null<BlueprintAssemblyExport.BlueprintMjcfExportCapability> {
    final exporters =
      catalog.capabilitiesMatching(cap -> cap as? BlueprintAssemblyExport.BlueprintMjcfExportCapability);
    return exporters.length == 0 ? null : exporters[0];
  }

  function exportMjcfFile(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledByOcc:Map<String, CompiledBlueprint>, slug:String, outputPath:String,
      overwrite:Bool):Result<BlueprintExportFileInfo, CommandError> {
    _ = try checkOverwrite(outputPath, overwrite);
    final exporter = mjcfExporter();
    if (exporter == null) {
      return Err(CommandError("export_failed", "MJCF export requires a registered simkit extension"));
    }
    final res = try exporter.exportMjcf(assembly, registry, id -> compiledByOcc.get(id), slug, outputPath)
      .mapErr(msg -> CommandError("export_failed", msg));
    return Ok(BlueprintExportFileInfo("mjcf", outputPath, res.byteSize, 0, 0, res.bodyCount, res.jointCount));
  }

  static function composeDrawingSheet(assembly:EvaluatedAssembly, compiledByOcc:Map<String, CompiledBlueprint>,
      slug:String, request:BlueprintExportRequest):Result<ComposedSheet, String> {
    final explode = request.explode ?? 0.0;
    var mode = request.explodeMode;
    if (mode == null && explode > 0.0) mode = "mate_axis";
    final composed = try BlueprintAssemblyExport.composeDrawingSheet(assembly, slug, id -> compiledByOcc.get(id), null,
      {
        explode: explode,
        explodeMode: mode,
        autoBalloons: request.autoBalloons ?? true
      });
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
    return Ok(BlueprintExportFileInfo(format, outputPath, size, 0, composed.bomLineCount, 0, 0));
  }

  // ---- Pure Utility Helpers ----

  static function normalizeFormat(raw:String):Result<String, String> {
    return switch raw.trim().toLowerCase() {
      case "step", "stp": Ok("step");
      case "stl": Ok("stl");
      case "bom-json", "bom_json", "bomjson": Ok("bom_json");
      case "bom-csv", "bom_csv", "bomcsv": Ok("bom_csv");
      case "mjcf", "mjcf-xml", "xml": Ok("mjcf");
      case "pdf", "drawing_pdf": Ok("drawing_pdf");
      case "svg", "drawing_svg": Ok("drawing_svg");
      case "dxf", "drawing_dxf": Ok("drawing_dxf");
      case "png", "render_png", "render-png": Ok("render_png");
      case "bundle", "all": Ok("bundle");
      default:
        Err('Unsupported ADR-006 export format "$raw" (expected: step, stl, bom-json, bom-csv, mjcf, pdf, svg, dxf, png, bundle)');
    };
  }

  static function defaultSuffixForFormat(format:String):String {
    return switch format {
      case "step": ".step";
      case "stl": ".stl";
      case "bom_json": ".bom.json";
      case "bom_csv": ".bom.csv";
      case "mjcf": ".mjcf.xml";
      case "drawing_pdf": ".drawing.pdf";
      case "drawing_svg": ".drawing.svg";
      case "drawing_dxf": ".drawing.dxf";
      case "render_png": ".preview.png";
      default: "";
    };
  }

  static function slugForName(raw:String):String return BlueprintAssemblyExport.slugForName(raw);

  static function ensureDirectory(dirPath:String):Result<Void, String>
    return BlueprintAssemblyExport.ensureDirectory(dirPath);

  static function countMap<K, V>(map:Map<K, V>):Int {
    var n = 0;
    for (_ in map) n++;
    return n;
  }

  static function round3(v:Float):Float return v.roundTo(3);
}
