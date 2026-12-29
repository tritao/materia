package materia.sim.blueprint.ui;

import materia.cad.ui.MechanicalDrawingSession.DrawingDetailPartInput;
import materia.cad.ui.MechanicalDrawingSession.DrawingSourceSnapshot;
import materia.sim.assembly.AssemblySimModel;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintBundleExportSummary;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportSummary;
import std.Observable;

/** Production files and drawing sources of `BlueprintAssemblySession`, with the status of the last export. */
class BlueprintExportController implements Observable {
  public private(set) var exportRevision:Int = 0;
  public private(set) var lastExportStatus:Null<String> = null;

  public function new(final session:BlueprintAssemblySession) {}

  public function reset():Void {
    lastExportStatus = null;
    exportRevision++;
  }

  public function extractMainDrawingSource():Result<Null<DrawingSourceSnapshot>, String> {
    final eval = session.committedAssembly();
    if (eval == null || eval.resolved.length == 0) return Ok(null);
    final extracted = try BlueprintAssemblyExporter.extractDrawingSource(session, eval, true);
    return Ok({
      key: "bp:" + session.drawingRevision + ":" + extracted.title,
      part: extracted.part,
      analyticalCircles: extracted.analyticalCircles,
      metresPerUnit: extracted.metresPerUnit,
      boundsCenter: extracted.boundsCenter,
      title: extracted.title,
      bomRows: extracted.bomRows,
      blueprintDrawingRevision: session.drawingRevision
    });
  }

  public function extractDetailPartSources():Array<DrawingDetailPartInput> {
    final eval = session.committedAssembly();
    if (eval == null || eval.resolved.length == 0) return [];
    final seenComponents = Map<String, Bool>();
    final out:Array<DrawingDetailPartInput> = [];
    for (occ in eval.resolved) {
      if (seenComponents.exists(occ.componentId)) continue;
      final compiled = session.committedCompiled(occ.id);
      if (compiled == null) continue;
      seenComponents.set(occ.componentId, true);
      out.push({
        projectName: eval.name,
        componentId: occ.componentId,
        label: occ.label,
        shape: compiled.part.shape
      });
    }
    return out;
  }

  public function suggestedDrawingFileName(ext:String):Null<String> {
    final kind = drawingExportKind(ext);
    return kind == null ? null
      : BlueprintAssemblyExporter.suggestedFileName(session, BlueprintAssemblyExporter.defaultSuffix(kind));
  }

  static function drawingExportKind(ext:String):Null<BlueprintExportKind> return switch ext {
    case "pdf": BlueprintExportKind.DrawingPdf;
    case "svg": BlueprintExportKind.DrawingSvg;
    case "dxf": BlueprintExportKind.DrawingDxf;
    default: null;
  };

  public function exportComposedDrawing(sheet:materia.drawing.Sheet, path:String, ext:String, fallbackName:String,
      bomLineCount:Int):Null<Result<Void, String>> {
    final kind = drawingExportKind(ext);
    if (kind == null) return null;
    final committed = session.committedAssembly();
    final assemblyName = committed?.name ?? fallbackName;
    final occurrenceCount = committed?.resolved?.length ?? 0;
    return switch BlueprintAssemblyExporter.writeComposedDrawing(sheet, path, kind, assemblyName, occurrenceCount,
      bomLineCount) {
        case Ok(_): Ok();
        case Err(reason): Err(reason);
      };
  }

  public function recordDrawingExportOutcome(outcome:Result<Void, String>, path:String, ext:String,
      fallbackName:String, bomLineCount:Int):Void {
    final kind = drawingExportKind(ext);
    if (kind == null) return;
    final committed = session.committedAssembly();
    final assemblyName = committed?.name ?? fallbackName;
    final occurrenceCount = committed?.resolved?.length ?? 0;
    switch outcome {
      case Ok():
        recordExportOutcome(Ok(BlueprintAssemblyExporter.summarizeWrittenDrawing(path, kind, assemblyName,
          occurrenceCount, bomLineCount)));
      case Err(reason):
        recordExportOutcome(Err(reason));
    }
  }

  /** Export the open assembly to an exact world-space OCCT B-Rep STEP file. */
  public function exportStep(outputPath:String):Result<BlueprintExportSummary, String> return runExport(() -> BlueprintAssemblyExporter.exportStep(session,
    outputPath),
    s -> 'Exported STEP (${s.occurrenceCount} parts, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export the open assembly to a world-space binary STL triangle mesh file. */
  public function exportStl(outputPath:String,
      ?linearDeflection:Float):Result<BlueprintExportSummary, String> return runExport(() -> BlueprintAssemblyExporter.exportStl(session,
    outputPath, linearDeflection),
    s -> 'Exported STL (${s.triangleCount} triangles, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export deterministic schema-v1 BOM JSON (`machinekit.bom` v1). */
  public function exportBomJson(outputPath:String):Result<BlueprintExportSummary, String> return runExport(() -> BlueprintAssemblyExporter.exportBomJson(session,
    outputPath),
    s -> 'Exported BOM JSON (${s.bomLineCount} lines) -> ${s.outputPath}');

  /** Export clean RFC-4180 BOM CSV. */
  public function exportBomCsv(outputPath:String):Result<BlueprintExportSummary, String> return runExport(() -> BlueprintAssemblyExporter.exportBomCsv(session,
    outputPath),
    s -> 'Exported BOM CSV (${s.bomLineCount} lines) -> ${s.outputPath}');

  /** Export a MuJoCo MJCF `.xml` simulation model compiled with OCCT-measured bounds and resolved ports. */
  public function exportMjcf(outputPath:String,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintExportSummary, String> return runExport(() -> BlueprintAssemblyExporter.exportMjcf(session,
    outputPath, precompiledSimModel),
    s -> 'Exported MJCF (${s.bodyCount} bodies, ${s.jointCount} joints) -> ${s.outputPath}');

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as physical-size SVG. */
  public function exportDrawingSvg(outputPath:String):Result<BlueprintExportSummary, String> return runExport(() -> BlueprintAssemblyExporter.exportDrawingSvg(session,
    outputPath),
    s -> 'Exported Drawing SVG (${s.bomLineCount} BOM lines, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as vector PDF/A-2b. */
  public function exportDrawingPdf(outputPath:String):Result<BlueprintExportSummary, String> return runExport(() -> BlueprintAssemblyExporter.exportDrawingPdf(session,
    outputPath),
    s -> 'Exported Drawing PDF (${s.bomLineCount} BOM lines, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as AutoCAD R12 DXF. */
  public function exportDrawingDxf(outputPath:String):Result<BlueprintExportSummary, String> return runExport(() -> BlueprintAssemblyExporter.exportDrawingDxf(session,
    outputPath),
    s -> 'Exported Drawing DXF (${s.bomLineCount} BOM lines, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export all 8 production files (`STEP`, `STL`, `BOM JSON`, `BOM CSV`, `MJCF`, `PDF`, `SVG`, `DXF`) into `outputDir`. */
  public function exportProductionBundle(outputDir:String, ?linearDeflection:Float,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintBundleExportSummary, String> {
    if (session.closed || session.assembly == null) return failExport("No open blueprint assembly");
    if (session.fastPreviewActive || session.preview.previewSourceText != null) session.cancelParameterPreview();
    return switch BlueprintAssemblyExporter.exportBundle(session, outputDir, linearDeflection, precompiledSimModel) {
      case Ok(bundle):
        session.clearError();
        lastExportStatus = 'Exported 8 production files (${bundle.slug}) -> ${bundle.outputDir}';
        exportRevision++;
        Ok(bundle);
      case Err(reason):
        failExport(reason);
    };
  }

  /** Record the outcome of an externally driven production drawing export on the UI thread. */
  public function recordExportOutcome(result:Result<BlueprintExportSummary, String>):Void {
    switch result {
      case Ok(summary):
        session.clearError();
        lastExportStatus = BlueprintSessionEdits.formatExportOutcome(summary);
        exportRevision++;
      case Err(reason):
        session.setLastError(reason);
        lastExportStatus = 'Export failed: $reason';
        exportRevision++;
    }
  }

  function runExport(action:() -> Result<BlueprintExportSummary, String>,
      describe:(BlueprintExportSummary) -> String):Result<BlueprintExportSummary, String> {
    if (session.closed || session.assembly == null) return failExport("No open blueprint assembly");
    if (session.fastPreviewActive || session.preview.previewSourceText != null) session.cancelParameterPreview();
    return switch action() {
      case Ok(summary):
        session.clearError();
        lastExportStatus = describe(summary);
        exportRevision++;
        Ok(summary);
      case Err(reason):
        failExport(reason);
    };
  }

  function failExport<T>(reason:String):Result<T, String> {
    session.setLastError(reason);
    lastExportStatus = 'Export failed: $reason';
    exportRevision++;
    return Err(reason);
  }
}
