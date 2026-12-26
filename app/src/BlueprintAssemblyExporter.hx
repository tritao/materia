package app;

import cadkit.Mesh;
import cadkit.Shape;
import cadkit.commands.CadExportHelpers;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.PlacementFrames;
import componentkit.Blueprint.BlueprintPose;
import machinekit.assembly.BlueprintBom;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import simkit.assembly.AssemblyMjcf;
import simkit.assembly.AssemblySimModel;
import simkit.assembly.AssemblySimModel.AssemblyProxyBox;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.text.StringBuilder;
import std.units.Length;

/** Supported production export targets for ADR-006 `.assembly.hxon` documents. */
enum BlueprintExportKind {
  Step;
  Stl;
  BomJson;
  BomCsv;
  Mjcf;
  Bundle;
}

/** Structured result metadata returned by a single production export operation. */
typedef BlueprintExportSummary = {
  final format:String;
  final outputPath:String;
  final assemblyName:String;
  final occurrenceCount:Int;
  final byteSize:Int;
  final triangleCount:Int;
  final bomLineCount:Int;
  final bodyCount:Int;
  final jointCount:Int;
}

/** Structured result metadata returned by `BlueprintAssemblyExporter.exportBundle`. */
typedef BlueprintBundleExportSummary = {
  final outputDir:String;
  final slug:String;
  final assemblyName:String;
  final step:BlueprintExportSummary;
  final stl:BlueprintExportSummary;
  final bomJson:BlueprintExportSummary;
  final bomCsv:BlueprintExportSummary;
  final mjcf:BlueprintExportSummary;
}

/**
 * Production exporter for ADR-006 `.assembly.hxon` documents driven by `BlueprintAssemblySession`.
 *
 * Exports world-space OCCT B-Rep compounds (`STEP`), binary triangle meshes (`STL`), deterministic
 * schema-v1 Bills of Materials (`BOM JSON` + RFC-4180 `BOM CSV`), and MuJoCo `MJCF` simulation
 * models compiled through Layer 3 `simkit-assembly` with real OCCT-measured collision bounds and
 * resolved port frames. Guarantees zero native OCCT shape/mesh/operation handle leaks.
 */
class BlueprintAssemblyExporter {
  static inline final DEFAULT_STL_LINEAR_DEFLECTION_MM:Float = 0.1;
  static inline final DEFAULT_STL_ANGULAR_DEFLECTION_RAD:Float = 0.5;
  static inline final MIN_PROXY_THICKNESS_MM:Float = 1.0;
  static inline final DEFAULT_SOURCE_COMMIT:String = "workspace";
  static inline final DEFAULT_GENERATED_AT:String = "1970-01-01T00:00:00Z";

  /** Filesystem-safe lowercase slug derived from the open assembly name (or filename). */
  public static function slugFor(session:BlueprintAssemblySession):String {
    final raw = session.assembly?.name ?? "";
    final out = new StringBuilder();
    var lastDash = true;
    var index = raw.startIndex();
    final end = raw.endIndex();
    while (index.isBefore(end)) {
      final cp = raw.codePointAt(index);
      index = raw.indexAfter(index);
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

  /** Suggested export filename (`<slug><suffix>`) for file dialogs. */
  public static function suggestedFileName(session:BlueprintAssemblySession, suffix:String):String {
    return slugFor(session) + suffix;
  }

  /** Canonical file suffix for each `BlueprintExportKind` (bundle picker uses `.step` as anchor). */
  public static function defaultSuffix(kind:BlueprintExportKind):String {
    return switch kind {
      case Step: ".step";
      case Stl: ".stl";
      case BomJson: ".bom.json";
      case BomCsv: ".bom.csv";
      case Mjcf: ".mjcf.xml";
      case Bundle: ".step";
    };
  }

  /** Default sibling export directory (`<assemblyDir>/exports`) when the assembly has an on-disk path. */
  public static function defaultExportDir(session:BlueprintAssemblySession):Null<String> {
    final filePath = session.path;
    if (filePath == null || filePath.trim() == "") return null;
    final parent = Path.of(filePath).parent();
    return parent == null ? null : parent.join("exports").toString();
  }

  /** Dispatch any `BlueprintExportKind` to `pathOrDir` through `session` (updating `lastExportStatus`). */
  public static function exportSessionKind(session:BlueprintAssemblySession, kind:BlueprintExportKind,
      pathOrDir:String, ?precompiledSimModel:AssemblySimModel):Result<String, String> {
    return switch kind {
      case Bundle:
        switch session.exportProductionBundle(pathOrDir, null, precompiledSimModel) {
          case Ok(bundle): Ok('Exported production bundle (${bundle.slug}): ${bundle.outputDir}');
          case Err(reason): Err("Production bundle export failed: " + reason);
        }
      case Step | Stl | BomJson | BomCsv | Mjcf:
        final result = switch kind {
          case Step: session.exportStep(pathOrDir);
          case Stl: session.exportStl(pathOrDir);
          case BomJson: session.exportBomJson(pathOrDir);
          case BomCsv: session.exportBomCsv(pathOrDir);
          case Mjcf: session.exportMjcf(pathOrDir, precompiledSimModel);
          case Bundle: Err("Unexpected bundle dispatch");
        };
        switch result {
          case Ok(summary): Ok('Exported ${summary.format.toUpperCase()}: ${summary.outputPath}');
          case Err(reason): Err("Export failed: " + reason);
        }
    };
  }

  /** Dispatch any `BlueprintExportKind` into `dir` using `suggestedFileName` + `defaultSuffix`. */
  public static function exportSessionToDir(session:BlueprintAssemblySession, kind:BlueprintExportKind, dir:String,
      ?precompiledSimModel:AssemblySimModel):Result<String, String> {
    final target = kind == Bundle
      ? dir
      : Path.of(dir).join(suggestedFileName(session, defaultSuffix(kind))).toString();
    return exportSessionKind(session, kind, target, precompiledSimModel);
  }

  /**
   * Export the open assembly as an exact world-space OCCT B-Rep compound STEP file (`ISO-10303-21`).
   * Cancels any transient Manifold fast preview first so exact OCCT geometry is exported with 0 handle leaks.
   */
  public static function exportStep(session:BlueprintAssemblySession,
      outputPath:String):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to export');
    }
    _ = try ensureParentDirectory(outputPath);

    final placedShapes:Array<Shape> = [];
    var compound:Null<Shape> = null;
    defer {
      if (compound != null) compound.close();
      for (shape in placedShapes) shape.close();
    }

    try {
      for (occ in assembly.resolved) {
        final compiled = session.compiled(occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        final frame = BlueprintCompiler.poseToFrame(occ.pose);
        final placed = PlacementFrames.fromAssemblyFrame(frame).location.apply(compiled.part.shape);
        placedShapes.push(placed);
      }
      compound = Shape.compound(placedShapes);
      if (compound.tryExportStep(outputPath) is Err(error)) {
        return Err('STEP export to "$outputPath" failed: ${error.toString()}');
      }
    } catch (error:Exception) {
      return Err('STEP export to "$outputPath" failed: ${error.message}');
    }

    final byteSize = fileSizeBytes(outputPath);
    if (byteSize <= 0) return Err('STEP export wrote an empty file at "$outputPath"');
    return Ok({
      format: "step",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: byteSize,
      triangleCount: 0,
      bomLineCount: 0,
      bodyCount: 0,
      jointCount: 0
    });
  }

  /**
   * Export the open assembly as a world-space binary STL triangle mesh (`84 + 50 * triangles` bytes).
   * Tessellates each occurrence's exact OCCT solid and transforms vertices into world coordinates with 0 leaks.
   */
  public static function exportStl(session:BlueprintAssemblySession, outputPath:String,
      ?linearDeflection:Float):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to export');
    }
    final deflection = linearDeflection ?? DEFAULT_STL_LINEAR_DEFLECTION_MM;
    if (!Math.isFinite(deflection) || deflection <= 0.0) {
      return Err('STL linear deflection must be finite and positive (got $deflection)');
    }
    _ = try ensureParentDirectory(outputPath);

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
        final compiled = session.compiled(occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        var mesh = tessByHash.get(compiled.blueprintHash);
        if (mesh == null) {
          mesh = compiled.part.shape.tessellate(deflection, DEFAULT_STL_ANGULAR_DEFLECTION_RAD);
          if (mesh.vertexCount <= 0 || mesh.vertices.length != mesh.vertexCount * 24 || mesh.indexCount < 3
            || mesh.indexCount % 3 != 0) {
            return Err('Occurrence #${occ.id} produced an invalid tessellation');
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
      return Err('STL tessellation failed: ${error.message}');
    }

    if (totalTriangles <= 0) {
      return Err('Assembly "${assembly.name}" produced 0 STL triangles');
    }

    // Header must never start with "solid" so downstream binary STL readers never mistake it for ASCII STL.
    final out = try {
      final merged = Mesh.mergeTransformed(meshItems);
      CadExportHelpers.writeBinaryStl(merged.mesh, 'Materia Binary STL: ${assembly.name}');
    } catch (error:Exception) {
      return Err('STL encoding failed: ${error.message}');
    };

    if (Files.write(outputPath, out) is Err(error)) {
      return Err('Could not write STL "$outputPath": ${error.describe()}');
    }

    return Ok({
      format: "stl",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: out.length,
      triangleCount: totalTriangles,
      bomLineCount: 0,
      bodyCount: 0,
      jointCount: 0
    });
  }

  /**
   * Export deterministic schema-v1 `BomDocument` JSON (`schema: "machinekit.bom"`, `version: 1`)
   * using `machinekit.assembly.BlueprintBom.fromEvaluated`.
   */
  public static function exportBomJson(session:BlueprintAssemblySession, outputPath:String,
      sourceCommit:String = DEFAULT_SOURCE_COMMIT,
      generatedAt:String = DEFAULT_GENERATED_AT):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    _ = try ensureParentDirectory(outputPath);

    var jsonText:String;
    var lineCount = 0;
    try {
      final doc = BlueprintBom.fromEvaluated(slugFor(session), assembly, sourceCommit, generatedAt);
      lineCount = doc.procurement.length;
      jsonText = Json.print(DocumentCodec.toJsonValue(doc), "  ") + "\n";
    } catch (error:Exception) {
      return Err('BOM JSON export failed: ${error.message}');
    }

    if (Files.writeText(outputPath, jsonText) is Err(error)) {
      return Err('Could not write BOM JSON "$outputPath": ${error.describe()}');
    }

    return Ok({
      format: "bom-json",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: jsonText.byteLength(),
      triangleCount: 0,
      bomLineCount: lineCount,
      bodyCount: 0,
      jointCount: 0
    });
  }

  /**
   * Export clean RFC-4180 BOM CSV with columns:
   * `sku,description,quantity,unit,component,version,occurrences,category,manufacturer`.
   */
  public static function exportBomCsv(session:BlueprintAssemblySession,
      outputPath:String):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    _ = try ensureParentDirectory(outputPath);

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
      final row = [
        csvCell(line.partNumber),
        csvCell(line.description),
        csvCell(formatQuantity(line.quantity)),
        csvCell(line.unit),
        csvCell(componentId),
        csvCell(componentVersion),
        csvCell(line.sources.join(";")),
        csvCell(line.category),
        csvCell(line.manufacturer ?? "")
      ];
      out.append(row.join(","));
      out.append("\n");
    }

    final csvText = out.toString();
    if (Files.writeText(outputPath, csvText) is Err(error)) {
      return Err('Could not write BOM CSV "$outputPath": ${error.describe()}');
    }

    return Ok({
      format: "bom-csv",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: csvText.byteLength(),
      triangleCount: 0,
      bomLineCount: lines.length,
      bodyCount: 0,
      jointCount: 0
    });
  }

  /**
   * Compile the open session into a Layer 3 `simkit.assembly.AssemblySimModel` using the exact same
   * OCCT-measured `compiledBoundsByOccId` + `resolvedPortPoses` pipeline as `BlueprintSimulationBridge`.
   */
  public static function compileSimModel(session:BlueprintAssemblySession):Result<AssemblySimModel, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (session.fastPreviewActive) session.cancelParameterPreview();
    final assembly = session.assembly;
    if (assembly == null) return Err("No open blueprint assembly");
    final prepared = try collectOcctSimInputs(session, assembly);
    return BlueprintSimulationBridge.compileArticulation(assembly, session.registry, prepared.compiledBoundsByOccId,
      prepared.resolvedPortPoses);
  }

  /**
   * Export the open assembly as a MuJoCo MJCF `.xml` model using the Layer 3 `simkit-assembly`
   * articulation and `AssemblyMjcf` emitter pipeline with OCCT-measured collision bounds and
   * resolved port frames. Pass `precompiledSimModel` when an up-to-date exact OCCT `AssemblySimModel`
   * is already held by `ProjectDocumentSession` to skip redundant articulation compilation.
   */
  public static function exportMjcf(session:BlueprintAssemblySession, outputPath:String,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    _ = try ensureParentDirectory(outputPath);

    final resolved = if (precompiledSimModel != null) {
      {simModel: precompiledSimModel, portsByBodyId: collectBodyPorts(session, assembly)};
    } else {
      final prepared = try collectOcctSimInputs(session, assembly);
      final compiledSim = try BlueprintSimulationBridge.compileArticulation(assembly, session.registry,
        prepared.compiledBoundsByOccId, prepared.resolvedPortPoses);
      {simModel: compiledSim, portsByBodyId: prepared.portsByBodyId};
    };
    final simModel = resolved.simModel;
    final portsByBodyId = resolved.portsByBodyId;

    final xml = try AssemblyMjcf.emit(simModel, {
      modelName: slugFor(session),
      portsByBodyId: portsByBodyId
    });
    _ = try AssemblyMjcf.validate(simModel, xml);
    if (Files.writeText(outputPath, xml) is Err(error)) {
      return Err('Could not write MuJoCo MJCF "$outputPath": ${error.describe()}');
    }

    return Ok({
      format: "mjcf",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: xml.byteLength(),
      triangleCount: 0,
      bomLineCount: 0,
      bodyCount: simModel.bodies.length,
      jointCount: simModel.joints.length
    });
  }

  /**
   * Export all 5 production artifacts (`<slug>.step`, `<slug>.stl`, `<slug>.bom.json`,
   * `<slug>.bom.csv`, and `<slug>.mjcf.xml`) into `outputDir` in one call.
   */
  public static function exportBundle(session:BlueprintAssemblySession, outputDir:String,
      ?linearDeflection:Float, ?precompiledSimModel:AssemblySimModel):Result<BlueprintBundleExportSummary, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (outputDir.trim() == "") return Err("Export directory must not be empty");
    if (session.fastPreviewActive) session.cancelParameterPreview();
    _ = try ensureDirectory(outputDir);

    final dir = Path.of(outputDir);
    final slug = slugFor(session);
    final assemblyName = session.assembly?.name ?? slug;
    final step = try exportStep(session, dir.join(slug + ".step").toString());
    final stl = try exportStl(session, dir.join(slug + ".stl").toString(), linearDeflection);
    final bomJson = try exportBomJson(session, dir.join(slug + ".bom.json").toString());
    final bomCsv = try exportBomCsv(session, dir.join(slug + ".bom.csv").toString());
    final mjcf = try exportMjcf(session, dir.join(slug + ".mjcf.xml").toString(), precompiledSimModel);
    return Ok({
      outputDir: outputDir,
      slug: slug,
      assemblyName: assemblyName,
      step: step,
      stl: stl,
      bomJson: bomJson,
      bomCsv: bomCsv,
      mjcf: mjcf
    });
  }

  static function prepareForExactExport(session:BlueprintAssemblySession,
      outputPath:String):Result<EvaluatedAssembly, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (outputPath.trim() == "") return Err("Export output path must not be empty");
    if (session.fastPreviewActive) session.cancelParameterPreview();
    final assembly = session.assembly;
    return assembly == null ? Err("No open blueprint assembly") : Ok(assembly);
  }

  static function collectBodyPorts(session:BlueprintAssemblySession,
      assembly:EvaluatedAssembly):Map<String, Map<String, BlueprintPose>> {
    final portsByBodyId = new Map<String, Map<String, BlueprintPose>>();
    for (occ in assembly.resolved) {
      final compiled:Null<CompiledBlueprint> = session.compiled(occ.id);
      if (compiled == null) continue;
      final bodyPorts = new Map<String, BlueprintPose>();
      for (portName => resolvedPort in compiled.ports) {
        bodyPorts.set(portName, resolvedPort.pose);
      }
      portsByBodyId.set(occ.id, bodyPorts);
    }
    return portsByBodyId;
  }

  static function collectOcctSimInputs(session:BlueprintAssemblySession, assembly:EvaluatedAssembly):Result<{
    compiledBoundsByOccId:Map<String, AssemblyProxyBox>,
    resolvedPortPoses:Map<String, BlueprintPose>,
    portsByBodyId:Map<String, Map<String, BlueprintPose>>
  }, String> {
    final proxyBoxByHash = new Map<String, AssemblyProxyBox>();
    final compiledBoundsByOccId = new Map<String, AssemblyProxyBox>();
    final resolvedPortPoses = new Map<String, BlueprintPose>();
    final portsByBodyId = new Map<String, Map<String, BlueprintPose>>();

    for (occ in assembly.resolved) {
      final compiled:Null<CompiledBlueprint> = session.compiled(occ.id);
      if (compiled == null) continue;
      var proxyBox = proxyBoxByHash.get(compiled.blueprintHash);
      if (proxyBox == null) {
        final bounds = compiled.part.shape.bounds();
        final low = bounds.get_min(), high = bounds.get_max();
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

    return Ok({
      compiledBoundsByOccId: compiledBoundsByOccId,
      resolvedPortPoses: resolvedPortPoses,
      portsByBodyId: portsByBodyId
    });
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
    final parent = Path.of(dirPath).parent();
    if (parent != null) {
      final parentStr = parent.toString();
      if (parentStr != "" && parentStr != dirPath && !Files.metadata(parentStr).isOk()) {
        _ = try ensureDirectory(parentStr);
      }
    }
    return switch Files.createDirectory(dirPath) {
      case Ok(_): Ok();
      case Err(error):
        Files.metadata(dirPath).isOk() ? Ok() : Err('Could not create directory "$dirPath": ${error.describe()}');
    };
  }

  static function fileSizeBytes(filePath:String):Int {
    return switch Files.metadata(filePath) {
      case Ok(meta): meta.size.toInt();
      case Err(_): 0;
    };
  }

  static function csvCell(raw:String):String {
    final needsQuote = raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r");
    if (!needsQuote) return raw;
    return '"' + raw.replace('"', '""') + '"';
  }

  static function formatQuantity(n:Float):String {
    if (!Math.isFinite(n)) return "0";
    final rounded = Math.round(n);
    if (Math.abs(n - rounded) < 1e-6) return '$rounded';
    return BlueprintQuantityInput.formatNumber(n);
  }
}
