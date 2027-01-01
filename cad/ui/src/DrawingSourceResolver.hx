package materia.cad.ui;

import materia.cad.commands.CadExportHelpers;
import materia.cad.blueprint.commands.BlueprintAssemblyExport;
import materia.drawing.Sheet;
import materia.drawing.Sheet.DrawingRevision;
import materia.drawing.Sheet.SheetDetails;
import materia.project.drawing.AssemblyExplodePlanner.ExplodeMode;
import materia.project.drawing.DrawingProjection;
import materia.project.drawing.DrawingProjection.DrawingViewSpec;
import materia.project.drawing.DrawingProjection.ProjectedDrawingView;
import materia.project.drawing.DrawingSvgExporter;
import materia.project.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.project.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import materia.project.drawing.MechanicalDrawingDocument;
import materia.cad.ui.MechanicalDrawingSession.DrawingAssemblySource;
import materia.cad.ui.MechanicalDrawingSession.DrawingSceneSource;
import materia.cad.ui.MechanicalDrawingSession.DrawingSourceSnapshot;

/**
 * What a `MechanicalDrawingSession` draws: the cached tessellated source of the active part or assembly, the keys and
 * view specs derived from it, and the multi-sheet drawing pack.
 */
internal class DrawingSourceResolver {
  /** Identity of the cached source, empty when there is none. */
  internal private(set) var cachedKey:String = "";
  var cached:Null<DrawingSourceSnapshot> = null;

  public function new(final session:MechanicalDrawingSession,
      final projectedViewCache:Map<String, ProjectedDrawingView>) {}

  /** Forget the cached source, so that the next resolve extracts it again. */
  internal function forget():Void {
    cachedKey = "";
    cached = null;
  }

  /**
   * Compose a complete multi-sheet drawing pack:
   * - Sheet 1: main drawing (assembly multi-view + optional exploded Iso + BOM, or single part).
   * - Sheets 2..N (for `.assembly.hxon` assemblies): individual detail sheets for each unique component.
   */
  internal function composePack(scene:DrawingSceneSource,
      ?blueprint:DrawingAssemblySource):Result<Array<Sheet>, String> {
    final mainSheet = try session.compose(scene, blueprint);
    final pages:Array<Sheet> = [mainSheet];

    if (blueprint != null && !blueprint.closed) {
      var pageIndex = 1;
      for (detail in blueprint.extractDetailPartSources()) {
        pageIndex++;
        final partSheetNum = session.sheetNumber + '-P$pageIndex';
        final extracted = CadExportHelpers.shapeToSceneArtifactPart(detail.componentId, detail.label, detail.shape);
        final partCircles = BlueprintAssemblyExport.extractAnalyticalCircles(detail.shape);
        final specs = DrawingProjection.standardViewSpecs(extracted.boundsCenter, {
          includeFront: true,
          includeTop: true,
          includeRight: true,
          includeIso: true,
          includeSection: false,
          sectionAxis: 1,
          showHiddenLines: session.showHiddenLines
        });
        final partViews:Array<ProjectedDrawingView> = [];
        for (spec in specs) {
          try {
            partViews.push(DrawingProjection.project(extracted.part, 0.001, spec, partCircles));
          } catch (_:Exception) {
            // Skip individual projection angles that fail on degenerate geometry; other views still render.
          }
        }
        if (partViews.length == 0) continue;
        final opts = MechanicalSheetOptions(sheetId: partSheetNum,
          project: detail.projectName,
          title: detail.label + " · Part Detail",
          number: partSheetNum,
          format: session.format,
          portrait: session.portrait,
          details: SheetDetails(session.drawnBy, session.checkedBy, "Issued"),
          revision: DrawingRevision(session.revisionCode, "Current", 'Part sheet for ${detail.componentId}'),
          bomTitle: "PART INFO",
          bomRows: [DrawingBomRow("1", detail.componentId, detail.label, "1", "")],
          showDimensions: session.showDimensions,
          showCenterlines: session.showCenterlines,
          showCallouts: session.showCallouts);
        if (DrawingSvgExporter.toSheet(partViews, opts) is Ok(partSheet)) pages.push(partSheet);
      }
    }
    return Ok(pages);
  }

  internal function buildCacheKey(sourceKey:String):String {
    final s = session;
    var offKey = "";
    for (k => v in s.viewportOffsets) offKey += '$k:${Math.fround(v.dx * 100.0)},${Math.fround(v.dy * 100.0)};';
    return '$sourceKey|${s.includeFront}:${s.includeTop}:${s.includeRight}:${s.includeIso}:${s.includeSection}:${s.sectionAxis}'
      + '|${s.showHiddenLines}:${s.showDimensions}:${s.showCenterlines}:${s.showCallouts}:${s.showBom}:${s.showBalloons}'
      + '|${s.format}:${s.portrait}:${s.scaleFactor}:${s.sheetNumber}:${s.drawnBy}:${s.checkedBy}:${s.revisionCode}'
      + '|$offKey|b${s.balloons.length}:g${s.gdtFrames.length}:sf${s.surfaceFinishes.length}:dt${s.datums.length}'
      + ':d${s.dimensions.length}:ad${s.assocDimensions.length}:dd${s.diameterDims.length}'
      + ':sv${s.sectionViews.length}:dv${s.detailViews.length}:${s.revision}';
  }

  internal function viewCacheKey(sourceKey:String, spec:DrawingViewSpec):String {
    final section = spec.section;
    final secKey = section == null ? "" : 'sec${section.origin.join(",")}:${section.normal.join(",")}';
    return '$sourceKey|${spec.id}|h:${spec.showHiddenLines == true}|$secKey';
  }

  internal function buildViewSpecs(source:DrawingSourceSnapshot):Array<DrawingViewSpec>
    return MechanicalDrawingDocument.viewSpecs(session.snapshotState(), source.boundsCenter, source.metresPerUnit);

  /** The part of an assembly source's key that the drawing's explode settings decide; empty when assembled. */
  function explodeKey():String {
    final mode = session.activeExplodeMode();
    if (mode == null) return "";
    var key = '|explode:${mode.rawValue}:${session.explodeFactor}';
    if (mode == ExplodeMode.Steps) {
      for (step in session.explodeSteps) {
        key += ';${step.occurrences.join(",")}:${step.directionX},${step.directionY},${step.directionZ}'
          + ':${step.distanceMm}:${step.step}';
      }
    }
    return key;
  }

  /**
   * The assembly to draw. An exploded drawing poses the committed solids by its own settings, through the same
   * planner as the exports; an assembled one takes the source as the 3D view poses it.
   */
  function extractAssemblySource(blueprint:DrawingAssemblySource):Result<Null<DrawingSourceSnapshot>, String> {
    final assembly = session.activeExplodeMode() == null ? null : blueprint.committedAssembly();
    if (assembly == null || assembly.resolved.length == 0) {
      final posed = try blueprint.extractMainDrawingSource();
      if (posed == null || blueprint.currentExplodeFactor() <= 0.01) return Ok(posed);
      return Ok({
        key: posed.key + explodeKey(),
        part: posed.part,
        analyticalCircles: posed.analyticalCircles,
        features: posed.features,
        metresPerUnit: posed.metresPerUnit,
        boundsCenter: posed.boundsCenter,
        title: posed.title,
        bomRows: posed.bomRows,
        blueprintDrawingRevision: posed.blueprintDrawingRevision,
        exploded: true
      });
    }
    final options = MechanicalDrawingDocument.explodeOptions(session.snapshotState());
    final extracted = try BlueprintAssemblyExport.extractDrawingSource(assembly,
      BlueprintAssemblyExport.slugForName(assembly.name), id -> blueprint.committedCompiled(id), null,
      {explode: options.factor, explodeMode: options.mode.rawValue, explodeSteps: options.steps});
    final baseKey = blueprint.drawingAssemblyKey() ?? 'bp:${blueprint.drawingRevision}:${extracted.title}';
    return Ok({
      key: baseKey + explodeKey(),
      part: extracted.part,
      analyticalCircles: extracted.analyticalCircles,
      features: extracted.features,
      metresPerUnit: extracted.metresPerUnit,
      boundsCenter: extracted.boundsCenter,
      title: extracted.title,
      bomRows: extracted.bomRows,
      blueprintDrawingRevision: blueprint.drawingRevision,
      explosionTrails: extracted.explosionTrails,
      occurrenceAnchors: extracted.occurrenceAnchors,
      exploded: true
    });
  }

  /** Cheaply inspect the active source identity key before tessellating anything. */
  function currentSourceKey(scene:DrawingSceneSource, blueprint:Null<DrawingAssemblySource>):Null<String> {
    final partKey = scene.drawingPartKey();
    if (partKey != null) return partKey;
    if (blueprint != null && !blueprint.closed) {
      final asmKey = blueprint.drawingAssemblyKey();
      if (asmKey != null) return asmKey + explodeKey();
    }
    return scene.drawingSelectedCadKey();
  }

  /** Resolve or return the cached tessellated `DrawingSourceSnapshot` for the current part/assembly. */
  internal function resolveSource(scene:DrawingSceneSource,
      blueprint:Null<DrawingAssemblySource>):Result<DrawingSourceSnapshot, String> {
    final probeKey = currentSourceKey(scene, blueprint);
    final hit = cached;
    if (probeKey != null && hit != null && cachedKey == probeKey) {
      session.sourceCacheHits++;
      return Ok(hit);
    }
    final fresh = extractSource(scene, blueprint)?;
    session.sourceExtractCount++;
    if (cachedKey != fresh.key) projectedViewCache.clear();
    cachedKey = fresh.key;
    cached = fresh;
    return Ok(fresh);
  }

  function extractSource(scene:DrawingSceneSource,
      blueprint:Null<DrawingAssemblySource>):Result<DrawingSourceSnapshot, String> {
    // 1. `.part.hxon` parametric part
    final part = try scene.drawingPartExtract();
    if (part != null) {
      final extracted = CadExportHelpers.shapeToSceneArtifactPart(part.id, part.label, part.shape);
      return Ok({
        key: part.key,
        part: extracted.part,
        analyticalCircles: BlueprintAssemblyExport.extractAnalyticalCircles(part.shape),
        features: part.features,
        metresPerUnit: part.metresPerUnit,
        boundsCenter: extracted.boundsCenter,
        title: part.label,
        bomRows: [DrawingBomRow("1", part.id, part.label, "1", part.material)],
        blueprintDrawingRevision: -1
      });
    }

    // 2. `.assembly.hxon` parametric blueprint assembly
    if (blueprint != null && !blueprint.closed) {
      final asmSource = try extractAssemblySource(blueprint);
      if (asmSource != null) return Ok(asmSource);
    }

    // 3. Fallback: selected legacy CAD part in scene
    final cadPart = scene.drawingSelectedCadExtract();
    if (cadPart != null) {
      final extracted = CadExportHelpers.shapeToSceneArtifactPart(cadPart.id, cadPart.label, cadPart.shape);
      return Ok({
        key: cadPart.key,
        part: extracted.part,
        analyticalCircles: BlueprintAssemblyExport.extractAnalyticalCircles(cadPart.shape),
        metresPerUnit: cadPart.metresPerUnit,
        boundsCenter: extracted.boundsCenter,
        title: cadPart.label,
        bomRows: [DrawingBomRow("1", cadPart.id, cadPart.label, "1", cadPart.material)],
        blueprintDrawingRevision: -1
      });
    }

    return Err("Open a .part.hxon part or .assembly.hxon assembly to generate a 2D engineering drawing.");
  }
}
