package app.blueprint;

import componentkit.commands.BlueprintAssemblyExport;
import componentkit.commands.BlueprintSimulationBridge;
import drawingkit.Sheet;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import machinekit.assembly.BlueprintBom;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact.SceneArtifactPart;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.drawing.DrawingSvgExporter.DrawingBomRow;
import simkit.assembly.AssemblySimModel;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;

/** Supported production export targets for ADR-006 `.assembly.hxon` documents. */
enum BlueprintExportKind {
  Step;
  Stl;
  BomJson;
  BomCsv;
  Mjcf;
  DrawingPdf;
  DrawingSvg;
  DrawingDxf;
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
  final drawingPdf:BlueprintExportSummary;
  final drawingSvg:BlueprintExportSummary;
  final drawingDxf:BlueprintExportSummary;
}

/** Shared evaluated 2D drawing geometry + `BlueprintBom` parts-list snapshot for an ADR-006 assembly. */
typedef BlueprintDrawingSource = {
  final slug:String;
  final part:SceneArtifactPart;
  final metresPerUnit:Float;
  final boundsCenter:Array<Float>;
  final title:String;
  final bomRows:Array<DrawingBomRow>;
}

/** Result of composing a 2D mechanical engineering drawing sheet for an ADR-006 assembly. */
typedef ComposedDrawingSheet = {
  final sheet:Sheet;
  final bomLineCount:Int;
  final viewCount:Int;
}

/**
 * Production exporter for ADR-006 `.assembly.hxon` documents driven by `BlueprintAssemblySession`.
 *
 * Exports world-space OCCT B-Rep compounds (`STEP`), binary triangle meshes (`STL`), deterministic
 * schema-v1 Bills of Materials (`BOM JSON` + RFC-4180 `BOM CSV`), MuJoCo `MJCF` simulation models
 * compiled through Layer 3 `simkit-assembly`, and multi-view orthographic 2D engineering drawing
 * sheets (`PDF`, `SVG`, `DXF R12`) with title block and parts list table via shared `DrawingKit` /
 * `DrawingSvgExporter` HLR projection. Guarantees zero native OCCT shape/mesh/operation handle leaks.
 */
class BlueprintAssemblyExporter {
  static inline final DEFAULT_SOURCE_COMMIT:String = BlueprintAssemblyExport.DEFAULT_SOURCE_COMMIT;
  static inline final DEFAULT_GENERATED_AT:String = BlueprintAssemblyExport.DEFAULT_GENERATED_AT;

  /** Filesystem-safe lowercase slug derived from the open assembly name (or filename). */
  public static function slugFor(session:BlueprintAssemblySession):String {
    return BlueprintAssemblyExport.slugForName(session.assembly?.name ?? "");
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
      case DrawingPdf: ".drawing.pdf";
      case DrawingSvg: ".drawing.svg";
      case DrawingDxf: ".drawing.dxf";
      case Bundle: ".step";
    };
  }

  /** Default sibling export directory (`<assemblyDir>/exports`) when the assembly has an on-disk path. */
  public static function defaultExportDir(session:BlueprintAssemblySession):Null<String> {
    final filePath = session.path;
    if (filePath == null || filePath.trim() == "") return null;
    final parent = Path.of(filePath).parent();
    return parent?.join("exports")?.toString();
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
      case Step | Stl | BomJson | BomCsv | Mjcf | DrawingPdf | DrawingSvg | DrawingDxf:
        final result = switch kind {
          case Step: session.exportStep(pathOrDir);
          case Stl: session.exportStl(pathOrDir);
          case BomJson: session.exportBomJson(pathOrDir);
          case BomCsv: session.exportBomCsv(pathOrDir);
          case Mjcf: session.exportMjcf(pathOrDir, precompiledSimModel);
          case DrawingPdf: session.exportDrawingPdf(pathOrDir);
          case DrawingSvg: session.exportDrawingSvg(pathOrDir);
          case DrawingDxf: session.exportDrawingDxf(pathOrDir);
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
    final byteSize = try BlueprintAssemblyExport.exportStep(assembly, id -> session.compiled(id), outputPath);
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
    final res = try BlueprintAssemblyExport.exportStl(assembly, id -> session.compiled(id), outputPath,
      linearDeflection);
    return Ok({
      format: "stl",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: res.byteSize,
      triangleCount: res.triangleCount,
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
    _ = try BlueprintAssemblyExport.ensureParentDirectory(outputPath);

    var jsonText:String;
    var lineCount = 0;
    try {
      final doc = BlueprintBom.fromEvaluated(slugFor(session), assembly, sourceCommit, generatedAt);
      lineCount = doc.procurement.length;
      jsonText = Json.print(CanonicalJson.toJsonValue(doc), "  ") + "\n";
    } catch (error:Exception) {
      return Err('BOM JSON export failed: ${error.message}');
    }

    if (Files.writeAtomicText(outputPath, jsonText) is Err(error)) {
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
    final res = try BlueprintAssemblyExport.exportBomCsv(assembly, outputPath);
    return Ok({
      format: "bom-csv",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: res.byteSize,
      triangleCount: 0,
      bomLineCount: res.bomLineCount,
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
    final prepared = BlueprintAssemblyExport.collectOcctSimInputs(assembly, id -> session.compiled(id));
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
    final res = try BlueprintAssemblyExport.exportMjcf(assembly, session.registry, id -> session.compiled(id),
      slugFor(session), outputPath, precompiledSimModel);
    return Ok({
      format: "mjcf",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: res.byteSize,
      triangleCount: 0,
      bomLineCount: 0,
      bodyCount: res.bodyCount,
      jointCount: res.jointCount
    });
  }

  /**
   * Export a multi-view 2D mechanical engineering drawing sheet (`Front`, `Top`, `Right`, `Isometric`)
   * with title block and BOM parts list table as physical-size SVG via `DrawingSvgExporter` / `SheetSvg`.
   */
  public static function exportDrawingSvg(session:BlueprintAssemblySession,
      outputPath:String):Result<BlueprintExportSummary, String> {
    return exportDrawing(session, outputPath, "drawing-svg", "Drawing SVG", SheetSvg.write);
  }

  /**
   * Export a multi-view 2D mechanical engineering drawing sheet (`Front`, `Top`, `Right`, `Isometric`)
   * with title block and BOM parts list table as vector PDF/A-2b via `DrawingSvgExporter` / `SheetPdf`.
   */
  public static function exportDrawingPdf(session:BlueprintAssemblySession,
      outputPath:String):Result<BlueprintExportSummary, String> {
    return exportDrawing(session, outputPath, "drawing-pdf", "Drawing PDF",
      (sheet, path) -> SheetPdf.write([sheet], path));
  }

  /**
   * Export a multi-view 2D mechanical engineering drawing sheet (`Front`, `Top`, `Right`, `Isometric`)
   * with title block and BOM parts list table as AutoCAD R12 DXF via `DrawingSvgExporter` / `SheetDxf`.
   */
  public static function exportDrawingDxf(session:BlueprintAssemblySession,
      outputPath:String):Result<BlueprintExportSummary, String> {
    return exportDrawing(session, outputPath, "drawing-dxf", "Drawing DXF", SheetDxf.write);
  }

  /**
   * Export all 8 production artifacts (`<slug>.step`, `<slug>.stl`, `<slug>.bom.json`,
   * `<slug>.bom.csv`, `<slug>.mjcf.xml`, `<slug>.drawing.pdf`, `<slug>.drawing.svg`, and
   * `<slug>.drawing.dxf`) into `outputDir` in one call.
   */
  public static function exportBundle(session:BlueprintAssemblySession, outputDir:String,
      ?linearDeflection:Float, ?precompiledSimModel:AssemblySimModel):Result<BlueprintBundleExportSummary, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (outputDir.trim() == "") return Err("Export directory must not be empty");
    if (session.fastPreviewActive) session.cancelParameterPreview();
    final assembly = session.assembly;
    if (assembly == null) return Err("No open blueprint assembly");
    _ = try BlueprintAssemblyExport.ensureDirectory(outputDir);

    final dir = Path.of(outputDir);
    final slug = slugFor(session);
    final assemblyName = assembly.name;
    final step = try exportStep(session, dir.join(slug + ".step").toString());
    final stl = try exportStl(session, dir.join(slug + ".stl").toString(), linearDeflection);
    final bomJson = try exportBomJson(session, dir.join(slug + ".bom.json").toString());
    final bomCsv = try exportBomCsv(session, dir.join(slug + ".bom.csv").toString());
    final mjcf = try exportMjcf(session, dir.join(slug + ".mjcf.xml").toString(), precompiledSimModel);
    final composed = try composeDrawingSheet(session, assembly);
    final drawingPdf = try writeDrawingSheet(composed, assembly, dir.join(slug + ".drawing.pdf").toString(),
      "drawing-pdf", "Drawing PDF", (sheet, path) -> SheetPdf.write([sheet], path));
    final drawingSvg = try writeDrawingSheet(composed, assembly, dir.join(slug + ".drawing.svg").toString(),
      "drawing-svg", "Drawing SVG", SheetSvg.write);
    final drawingDxf = try writeDrawingSheet(composed, assembly, dir.join(slug + ".drawing.dxf").toString(),
      "drawing-dxf", "Drawing DXF", SheetDxf.write);
    return Ok({
      outputDir: outputDir,
      slug: slug,
      assemblyName: assemblyName,
      step: step,
      stl: stl,
      bomJson: bomJson,
      bomCsv: bomCsv,
      mjcf: mjcf,
      drawingPdf: drawingPdf,
      drawingSvg: drawingSvg,
      drawingDxf: drawingDxf
    });
  }

  /**
   * Extract a single-source 2D mechanical drawing snapshot (deduplicated OCCT tessellation,
   * world-space bounding center, and `BlueprintBom` parts-list rows) for `assembly`.
   *
   * Shared by both `composeDrawingSheet` (headless PDF/SVG/DXF exports) and `MechanicalDrawingSession`
   * (live 2D Drawings dock) so view geometry and BOM tables never diverge and 0 native OCCT handles leak.
   */
  public static function extractDrawingSource(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      useDisplayPose:Bool = false):Result<BlueprintDrawingSource, String> {
    return BlueprintAssemblyExport.extractDrawingSource(assembly, slugFor(session),
      id -> session.committedCompiled(id),
      useDisplayPose ? occ -> session.committedDisplayPose(occ) : null);
  }

  /**
   * Compose the canonical multi-view 2D engineering drawing sheet (`Front`, `Top`, `Right`, `Isometric`)
   * with overall dimensions, title block, and `BlueprintBom` parts-list table for `assembly`.
   */
  public static function composeDrawingSheet(session:BlueprintAssemblySession,
      assembly:EvaluatedAssembly):Result<ComposedDrawingSheet, String> {
    final composed = try BlueprintAssemblyExport.composeDrawingSheet(assembly, slugFor(session),
      id -> session.committedCompiled(id));
    return Ok({sheet: composed.sheet, bomLineCount: composed.bomLineCount, viewCount: composed.viewCount});
  }

  /**
   * Write an already-composed `drawingkit.Sheet` (for example from the live `MechanicalDrawingPanel`
   * dock) to PDF, SVG, or DXF through the canonical `BlueprintAssemblyExporter` writers (safe off-thread).
   */
  public static function writeComposedDrawing(sheet:Sheet, outputPath:String, kind:BlueprintExportKind,
      assemblyName:String, occurrenceCount:Int, bomLineCount:Int):Result<BlueprintExportSummary, String> {
    if (outputPath.trim() == "") return Err("Export output path must not be empty");
    _ = try BlueprintAssemblyExport.ensureParentDirectory(outputPath);
    final writer:{
      format:String,
      label:String,
      write:(Sheet, String) -> Result<Void, String>
    } = switch kind {
      case DrawingPdf: {
        format: "drawing-pdf",
        label: "Drawing PDF",
        write: (s, p) -> SheetPdf.write([s], p)
      };
      case DrawingSvg: {
        format: "drawing-svg",
        label: "Drawing SVG",
        write: SheetSvg.write
      };
      case DrawingDxf: {
        format: "drawing-dxf",
        label: "Drawing DXF",
        write: SheetDxf.write
      };
      default:
        return Err('Unsupported drawing export kind: $kind');
    };
    if (writer.write(sheet, outputPath) is Err(reason)) {
      return Err('${writer.label} export failed for "$outputPath": $reason');
    }
    final byteSize = BlueprintAssemblyExport.fileSizeBytes(outputPath);
    if (byteSize <= 0) return Err('${writer.label} export wrote an empty file at "$outputPath"');
    return Ok(summarizeWrittenDrawing(outputPath, kind, assemblyName, occurrenceCount, bomLineCount));
  }

  /** Build a `BlueprintExportSummary` for an already-written PDF, SVG, or DXF drawing file. */
  public static function summarizeWrittenDrawing(outputPath:String, kind:BlueprintExportKind,
      assemblyName:String, occurrenceCount:Int, bomLineCount:Int):BlueprintExportSummary {
    final format = switch kind {
      case DrawingPdf: "drawing-pdf";
      case DrawingSvg: "drawing-svg";
      case DrawingDxf: "drawing-dxf";
      default: "drawing";
    };
    return {
      format: format,
      outputPath: outputPath,
      assemblyName: assemblyName,
      occurrenceCount: occurrenceCount,
      byteSize: BlueprintAssemblyExport.fileSizeBytes(outputPath),
      triangleCount: 0,
      bomLineCount: bomLineCount,
      bodyCount: 0,
      jointCount: 0
    };
  }

  static function exportDrawing(session:BlueprintAssemblySession, outputPath:String, format:String, label:String,
      write:(Sheet, String) -> Result<Void, String>):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    _ = try BlueprintAssemblyExport.ensureParentDirectory(outputPath);
    final composed = try composeDrawingSheet(session, assembly);
    return writeDrawingSheet(composed, assembly, outputPath, format, label, write);
  }

  static function writeDrawingSheet(composed:ComposedDrawingSheet, assembly:EvaluatedAssembly, outputPath:String,
      format:String, label:String,
      write:(Sheet, String) -> Result<Void, String>):Result<BlueprintExportSummary, String> {
    if (write(composed.sheet, outputPath) is Err(reason)) {
      return Err('$label export failed for "$outputPath": $reason');
    }
    final byteSize = BlueprintAssemblyExport.fileSizeBytes(outputPath);
    if (byteSize <= 0) return Err('$label export wrote an empty file at "$outputPath"');
    return Ok({
      format: format,
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: byteSize,
      triangleCount: 0,
      bomLineCount: composed.bomLineCount,
      bodyCount: 0,
      jointCount: 0
    });
  }

  /** Build canonical `DrawingBomRow` rows from `assembly.billOfMaterials()` (falling back to occurrences). */
  public static function buildDrawingBomRows(assembly:EvaluatedAssembly):Array<DrawingBomRow> {
    return BlueprintAssemblyExport.buildDrawingBomRows(assembly);
  }

  static function prepareForExactExport(session:BlueprintAssemblySession,
      outputPath:String):Result<EvaluatedAssembly, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (outputPath.trim() == "") return Err("Export output path must not be empty");
    if (session.fastPreviewActive) session.cancelParameterPreview();
    final assembly = session.assembly;
    return assembly == null ? Err("No open blueprint assembly") : Ok(assembly);
  }
}
