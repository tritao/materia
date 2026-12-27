package app.editor;

import app.BlueprintAssemblySession;
import app.EditorScene;
import app.drawing.DrawingCamera;
import app.drawing.PaperSheetCanvas.PaperSnapReticle;
import app.editor.FastPreviewController.LatestWinsAsyncWorker;
import app.editor.MechanicalDrawingDocument.MechanicalDrawingState;
import app.editor.MechanicalDrawingGeometry.DrawingSnapTarget;
import app.editor.MechanicalDrawingGeometry.DrawingViewTransform;
import cadkit.Mesh;
import cadkit.commands.CadExportHelpers;
import drawingkit.Sheet;
import drawingkit.Sheet.DrawingRevision;
import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import drawingkit.Sheet.PaperContent;
import drawingkit.Sheet.SheetDetails;
import drawingkit.Sheet.Viewport;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import projectkit.drawing.DrawingProjection;
import projectkit.drawing.DrawingProjection.DrawingViewSpec;
import projectkit.drawing.DrawingProjection.ProjectedDrawingView;
import projectkit.drawing.DrawingSvgExporter;
import projectkit.drawing.DrawingSvgExporter.DrawingBomRow;
import projectkit.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import materia.project.SceneArtifact.SceneArtifactPart;
import std.Observable;
import std.async.Scheduler;
import std.bytes.Bytes;
import std.fs.Files;

/** Active interactive placement tool inside the 2D Mechanical Drawings panel. */
enum DrawingTool {
  Select;
  Balloon;
  Gdt;
  LinearDimension;
  Diameter;
  DetailView;
}

/** A user-placed circular BOM callout balloon in paper millimetres. */
typedef DrawingBalloon = {
  final id:String;
  final itemNumber:String;
  final x:Float;
  final y:Float;
  final targetX:Float;
  final targetY:Float;
}

/** A user-placed ISO 1101 GD&T feature-control frame in paper millimetres. */
typedef DrawingGdtFrame = {
  final id:String;
  final symbol:String;
  final tolerance:String;
  final datumA:String;
  final datumB:String;
  final x:Float;
  final y:Float;
  final targetX:Float;
  final targetY:Float;
}

/** A user-placed point-to-point linear dimension in paper millimetres. */
typedef DrawingLinearDim = {
  final id:String;
  final x1:Float;
  final y1:Float;
  final x2:Float;
  final y2:Float;
  final offsetMm:Float;
  final label:String;
}

/** Associative linear dimension anchored to projected model coordinates inside a specific view. */
typedef DrawingAssocDim = {
  final id:String;
  final viewId:String;
  final x1Model:Float;
  final y1Model:Float;
  final x2Model:Float;
  final y2Model:Float;
  final offsetMm:Float;
}

/** Associative diameter (`Ø`) or radius (`R`) callout snapped to a circular bore/arc inside a view. */
typedef DrawingDiameterDim = {
  final id:String;
  final viewId:String;
  final cxModel:Float;
  final cyModel:Float;
  final radiusModel:Float;
  final isDiameter:Bool;
  final leaderDx:Float;
  final leaderDy:Float;
}

/** Circular magnified detail view cropped from a parent orthographic view (`Detail B`, etc.). */
typedef DrawingDetailSpec = {
  final id:String;
  final label:String;
  final parentViewId:String;
  final cxModel:Float;
  final cyModel:Float;
  final radiusModel:Float;
  final magnification:Float;
}

/** Evaluated geometry + BOM snapshot fed into `DrawingProjection` and `DrawingSvgExporter`. */
private typedef DrawingSourceSnapshot = {
  final key:String;
  final part:SceneArtifactPart;
  final metresPerUnit:Float;
  final boundsCenter:Array<Float>;
  final title:String;
  final bomRows:Array<DrawingBomRow>;
}

private typedef AsyncProjectionOutcome = {
  final sourceKey:String;
  final viewKey:String;
  final projected:Result<ProjectedDrawingView, String>;
}

/**
 * Associative 2D Mechanical Engineering Drawing session.
 *
 * Features:
 * - Two-level caching: tessellated `SceneArtifactPart` cache (per part/assembly revision) and
 *   per-view `ProjectedDrawingView` cache (so dragging views, toggling BOM/format/scale, or
 *   placing annotations never re-tessellates or re-runs BVH hidden-line removal).
 * - Optional off-thread projection via `LatestWinsAsyncWorker` so heavy assemblies stay smooth.
 * - Declarative `.drawing.hxon` persistence and full undo/redo history.
 * - Native PDF/A-2b (`SheetPdf`), SVG (`SheetSvg`), and R12 ASCII DXF (`SheetDxf`) export.
 */
class MechanicalDrawingSession implements Observable implements Disposable {
  static inline final MAX_HISTORY:Int = 64;

  public final camera = new DrawingCamera();

  // Sheet layout & view options
  public var format:String = "A3";
  public var portrait:Bool = false;
  /** `0.0` = automatic best-fit scale; otherwise explicit factor (e.g. `1.0` = 1:1, `0.5` = 1:2). */
  public var scaleFactor:Float = 0.0;
  public var includeFront:Bool = true;
  public var includeTop:Bool = true;
  public var includeRight:Bool = true;
  public var includeIso:Bool = true;
  public var includeSection:Bool = false;
  /** Section plane axis: `0` = X (YZ cut), `1` = Y (XZ cut), `2` = Z (XY cut). */
  public var sectionAxis:Int = 1;
  public var showHiddenLines:Bool = true;
  public var showDimensions:Bool = true;
  public var showBom:Bool = true;
  public var showBalloons:Bool = false;

  // Title block metadata
  public var sheetNumber:String = "M101";
  public var drawnBy:String = "Materia";
  public var checkedBy:String = "";
  public var revisionCode:String = "A";

  // Interactive tool & GD&T defaults
  public var activeTool:DrawingTool = DrawingTool.Select;
  public var gdtSymbol:String = "⌖";
  public var gdtTolerance:String = "∅0.1";
  public var gdtDatumA:String = "A";
  public var gdtDatumB:String = "";
  public var selectedViewportId:String = "";
  public var pendingDimStart:Null<{x:Float, y:Float}> = null;

  // User layout offsets, annotations & detail views
  public final viewportOffsets:Map<String, {dx:Float, dy:Float}> = [];
  public final balloons:Array<DrawingBalloon> = [];
  public final gdtFrames:Array<DrawingGdtFrame> = [];
  public final dimensions:Array<DrawingLinearDim> = [];
  public final assocDimensions:Array<DrawingAssocDim> = [];
  public final diameterDims:Array<DrawingDiameterDim> = [];
  public final detailViews:Array<DrawingDetailSpec> = [];

  /** Parent viewport id where the `A—A` cutting-plane line was drawn on the last compose, if any. */
  public var sectionCutParentViewId:Null<String> = null;

  /** Incremented whenever view options, layout offsets, annotations, or async projections change. */
  public var revision:Int = 0;
  public var lastError:String = "";
  public var projecting:Bool = false;

  // Cache diagnostics (useful for tests and profiling)
  public var sourceExtractCount:Int = 0;
  public var sourceCacheHits:Int = 0;
  public var projectionRunCount:Int = 0;
  public var projectionCacheHits:Int = 0;

  // Undo / redo stacks storing canonical `.drawing.hxon` snapshots
  final undoStack:Array<String> = [];
  final redoStack:Array<String> = [];

  // Two-level caches + composed sheet cache
  var cachedSourceKey:String = "";
  var cachedSource:Null<DrawingSourceSnapshot> = null;
  final projectedViewCache:Map<String, ProjectedDrawingView> = [];
  var cachedKey:String = "";
  var cachedSheet:Null<Sheet> = null;
  var cachedScaleFactor:Float = 1.0;
  var lastTransforms:Map<String, DrawingViewTransform> = [];
  var lastSnapTargets:Array<DrawingSnapTarget> = [];
  var nextAnnotationId:Int = 1;

  // Off-thread latest-wins worker for heavy projections
  final projectionWorker = new LatestWinsAsyncWorker<Array<AsyncProjectionOutcome>>();

  public function new() {}

  public var canUndo:Bool {
    get return undoStack.length > 0;
  }

  public var canRedo:Bool {
    get return redoStack.length > 0;
  }

  public function toggleView(which:String):Void {
    pushUndo();
    switch which {
      case "front": includeFront = !includeFront;
      case "top": includeTop = !includeTop;
      case "right": includeRight = !includeRight;
      case "iso": includeIso = !includeIso;
      case "section": includeSection = !includeSection;
      default:
        undoStack.pop();
        return;
    }
    if (!includeFront && !includeTop && !includeRight && !includeIso && !includeSection) includeFront = true;
    invalidateSheet();
  }

  public function setFormat(nextFormat:String):Void {
    if (format == nextFormat) return;
    pushUndo();
    format = nextFormat;
    invalidateSheet();
  }

  public function togglePortrait():Void {
    pushUndo();
    portrait = !portrait;
    invalidateSheet();
  }

  public function setScaleFactor(nextScale:Float):Void {
    if (!Math.isFinite(nextScale) || nextScale < 0.0) return;
    if (Math.abs(scaleFactor - nextScale) < 1e-6) return;
    pushUndo();
    scaleFactor = nextScale;
    invalidateSheet();
  }

  public function setSectionAxis(axis:Int):Void {
    final clamped = axis < 0 ? 0 : (axis > 2 ? 2 : axis);
    if (sectionAxis == clamped) return;
    pushUndo();
    sectionAxis = clamped;
    invalidateSheet();
  }

  public function toggleOption(which:String):Void {
    pushUndo();
    switch which {
      case "hidden": showHiddenLines = !showHiddenLines;
      case "dims": showDimensions = !showDimensions;
      case "bom": showBom = !showBom;
      case "balloons": showBalloons = !showBalloons;
      default:
        undoStack.pop();
        return;
    }
    invalidateSheet();
  }

  public function setTool(tool:DrawingTool):Void {
    activeTool = tool;
    revision++;
  }

  /** Offset a dragged viewport by `(dx, dy)` paper millimetres. */
  public function moveViewport(viewportId:String, dx:Float, dy:Float):Void {
    if (viewportId == "" || !Math.isFinite(dx) || !Math.isFinite(dy)) return;
    pushUndo();
    final cur = viewportOffsets.get(viewportId) ?? {dx: 0.0, dy: 0.0};
    viewportOffsets.set(viewportId, {dx: cur.dx + dx, dy: cur.dy + dy});
    invalidateSheet();
  }

  public function resetLayout():Void {
    var hasOffsets = false;
    for (_ in viewportOffsets.keys()) {
      hasOffsets = true;
      break;
    }
    if (!hasOffsets) return;
    pushUndo();
    viewportOffsets.clear();
    invalidateSheet();
  }

  /** Place a circular numbered callout balloon at `(x, y)` pointing at `(targetX, targetY)` in paper mm. */
  public function addBalloon(itemNumber:String, x:Float, y:Float, targetX:Float, targetY:Float):String {
    pushUndo();
    final id = "balloon_" + (nextAnnotationId++);
    balloons.push({id: id, itemNumber: itemNumber, x: x, y: y, targetX: targetX, targetY: targetY});
    invalidateSheet();
    return id;
  }

  /** Place an ISO 1101 GD&T feature-control frame at `(x, y)` with leader to `(targetX, targetY)` in paper mm. */
  public function addGdtFrame(x:Float, y:Float, targetX:Float, targetY:Float, ?symbol:String,
      ?tolerance:String, ?datumA:String, ?datumB:String):String {
    pushUndo();
    final id = "gdt_" + (nextAnnotationId++);
    gdtFrames.push({
      id: id,
      symbol: symbol ?? gdtSymbol,
      tolerance: tolerance ?? gdtTolerance,
      datumA: datumA ?? gdtDatumA,
      datumB: datumB ?? gdtDatumB,
      x: x,
      y: y,
      targetX: targetX,
      targetY: targetY
    });
    invalidateSheet();
    return id;
  }

  /** Place a linear dimension between two paper-mm points, auto-scaled into model mm. */
  public function addLinearDimension(x1:Float, y1:Float, x2:Float, y2:Float, offsetMm:Float = 8.0,
      ?customLabel:String):String {
    pushUndo();
    final id = "dim_" + (nextAnnotationId++);
    final paperDist = Math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));
    final modelMm = cachedScaleFactor > 1e-6 ? paperDist / cachedScaleFactor : paperDist;
    final label = customLabel ?? (formatNum(modelMm) + " mm");
    dimensions.push({id: id, x1: x1, y1: y1, x2: x2, y2: y2, offsetMm: offsetMm, label: label});
    invalidateSheet();
    return id;
  }

  public function clearAnnotations():Void {
    if (balloons.length == 0 && gdtFrames.length == 0 && dimensions.length == 0
      && assocDimensions.length == 0 && diameterDims.length == 0 && detailViews.length == 0) {
      return;
    }
    pushUndo();
    balloons.truncate(0);
    gdtFrames.truncate(0);
    dimensions.truncate(0);
    assocDimensions.truncate(0);
    diameterDims.truncate(0);
    detailViews.truncate(0);
    invalidateSheet();
  }

  /** Update title-block metadata (undoable and persisted in `.drawing.hxon`). */
  public function setTitleBlock(?nextSheetNumber:String, ?nextDrawnBy:String, ?nextCheckedBy:String,
      ?nextRevisionCode:String):Void {
    final sn = nextSheetNumber ?? sheetNumber;
    final db = nextDrawnBy ?? drawnBy;
    final cb = nextCheckedBy ?? checkedBy;
    final rc = nextRevisionCode ?? revisionCode;
    if (sn == sheetNumber && db == drawnBy && cb == checkedBy && rc == revisionCode) return;
    pushUndo();
    if (sn.trim() != "") sheetNumber = sn.trim();
    drawnBy = db;
    checkedBy = cb;
    if (rc.trim() != "") revisionCode = rc.trim();
    invalidateSheet();
  }

  /** Resolve a live snap reticle for the active placement tool at paper coordinate `(paperX, paperY)`. */
  public function resolveSnapReticle(paperX:Float, paperY:Float):Null<PaperSnapReticle> {
    return switch activeTool {
      case LinearDimension:
        final hit = findSnapAt(paperX, paperY, 7.0);
        if (hit == null) null else {
          kind: hit.kind,
          paperX: hit.paperX,
          paperY: hit.paperY,
          label: hit.kind == "circle" ? 'Center ∅${formatNum(hit.radiusModel * 2.0)}'
            : (hit.kind == "midpoint" ? "Midpoint" : "Vertex")
        };
      case Diameter:
        final hit = MechanicalDrawingGeometry.nearestCircleSnap(lastSnapTargets, lastTransforms, paperX, paperY, 10.0);
        if (hit == null) null else {
          kind: "circle",
          paperX: hit.paperX,
          paperY: hit.paperY,
          label: '∅${formatNum(hit.radiusModel * 2.0)} mm'
        };
      case DetailView:
        for (tr in lastTransforms) {
          if (tr.viewport.contains(paperX, paperY)) {
            return {kind: "detail", paperX: paperX, paperY: paperY, label: "Detail crop"};
          }
        }
        null;
      default:
        null;
    };
  }

  /**
   * Compose a complete multi-sheet drawing pack:
   * - Sheet 1: main drawing (assembly multi-view + optional exploded Iso + BOM, or single part).
   * - Sheets 2..N (for `.assembly.hxon` assemblies): individual detail sheets for each unique component.
   */
  public function composePack(scene:EditorScene, ?blueprint:BlueprintAssemblySession):Result<Array<Sheet>, String> {
    final mainSheet = try compose(scene, blueprint);
    final pages:Array<Sheet> = [mainSheet];

    if (blueprint != null && !blueprint.closed) {
      final eval = blueprint.evaluated();
      if (eval != null && eval.resolved.length > 0) {
        final seenComponents = new Map<String, Bool>();
        var pageIndex = 1;
        for (occ in eval.resolved) {
          if (seenComponents.exists(occ.componentId)) continue;
          final compiled = blueprint.compiled(occ.id);
          if (compiled == null) continue;
          seenComponents.set(occ.componentId, true);
          pageIndex++;
          final partSheetNum = sheetNumber + '-P$pageIndex';
          final extracted = CadExportHelpers.shapeToSceneArtifactPart(occ.componentId, occ.label, compiled.part.shape);
          final specs = DrawingProjection.standardViewSpecs(extracted.boundsCenter, true, true, true, true, false, 1,
            showHiddenLines);
          final partViews:Array<ProjectedDrawingView> = [];
          for (spec in specs) {
            try {
              partViews.push(DrawingProjection.project(extracted.part, 0.001, spec));
            } catch (_:Exception) {
              // Skip individual projection angles that fail on degenerate geometry; other views still render.
            }
          }
          if (partViews.length == 0) continue;
          final opts = new MechanicalSheetOptions(sheetId: partSheetNum,
            project: eval.name,
            title: occ.label + " · Part Detail",
            number: partSheetNum,
            format:,
            portrait:,
            details: new SheetDetails(drawnBy, checkedBy, "Issued"),
            revision: new DrawingRevision(revisionCode, "Current", 'Part sheet for ${occ.componentId}'),
            bomTitle: "PART INFO",
            bomRows: [new DrawingBomRow("1", occ.componentId, occ.label, "1", "")],
            showDimensions:);
          if (DrawingSvgExporter.toSheet(partViews, opts) is Ok(partSheet)) pages.push(partSheet);
        }
      }
    }
    return Ok(pages);
  }

  /** Export a full multi-sheet engineering drawing pack to a single multi-page PDF/A-2b file. */
  public function exportPackPdf(scene:EditorScene, ?blueprint:BlueprintAssemblySession,
      path:String):Result<Void, String> {
    final pages = try composePack(scene, blueprint);
    return SheetPdf.write(pages, path);
  }

  /** Cycle standard ISO 1101 GD&T geometric characteristic symbols. */
  public function cycleGdtSymbol():Void {
    final opts = ["⌖", "⊥", "∥", "⏥", "○", "◎", "⌭"];
    final idx = opts.indexOf(gdtSymbol);
    gdtSymbol = opts[(idx + 1) % opts.length];
    revision++;
  }

  /** Cycle common ISO 1101 GD&T tolerance values. */
  public function cycleGdtTolerance():Void {
    final opts = ["∅0.1", "∅0.05", "∅0.02", "0.05", "0.1", "0.2"];
    final idx = opts.indexOf(gdtTolerance);
    gdtTolerance = opts[(idx + 1) % opts.length];
    revision++;
  }

  /** Cycle primary GD&T datum reference (`A`, `B`, `C`). */
  public function cycleGdtDatum():Void {
    final opts = ["A", "B", "C"];
    final idx = opts.indexOf(gdtDatumA);
    gdtDatumA = opts[(idx + 1) % opts.length];
    revision++;
  }

  /** Find the nearest projected geometry snap target (`vertex`, `midpoint`, `circle`) at `(paperX, paperY)`. */
  public function findSnapAt(paperX:Float, paperY:Float, maxPaperRadiusMm:Float = 6.0):Null<DrawingSnapTarget> {
    return MechanicalDrawingGeometry.nearestSnap(lastSnapTargets, paperX, paperY, maxPaperRadiusMm);
  }

  /** All snap targets extracted on the most recently composed sheet. */
  public function snapTargets():Array<DrawingSnapTarget> return lastSnapTargets;

  /**
   * Place a linear dimension snapping endpoints to projected view vertices/midpoints when near;
   * creates an associative model-space `DrawingAssocDim` if both points land in the same view,
   * otherwise falls back to a paper-space `DrawingLinearDim`.
   */
  public function addSnappedLinearDimension(x1Paper:Float, y1Paper:Float, x2Paper:Float, y2Paper:Float,
      offsetMm:Float = 8.0):String {
    final s1 = findSnapAt(x1Paper, y1Paper, 7.0);
    final s2 = s1 == null ? null : MechanicalDrawingGeometry.nearestSnap(lastSnapTargets, x2Paper, y2Paper, 7.0,
      false, s1.viewId);
    if (s1 != null && s2 != null && s1.viewId == s2.viewId) {
      pushUndo();
      final id = "adim_" + (nextAnnotationId++);
      assocDimensions.push({
        id: id,
        viewId: s1.viewId,
        x1Model: s1.modelX,
        y1Model: s1.modelY,
        x2Model: s2.modelX,
        y2Model: s2.modelY,
        offsetMm: offsetMm
      });
      invalidateSheet();
      return id;
    }
    return addLinearDimension(x1Paper, y1Paper, x2Paper, y2Paper, offsetMm);
  }

  /**
   * Snap to the nearest detected circular bore/boss at `(paperX, paperY)` and attach an
   * associative `Ø` diameter (or `R` radius) callout.
   */
  public function addDiameterCalloutAt(paperX:Float, paperY:Float, isDiameter:Bool = true):Null<String> {
    final hit = MechanicalDrawingGeometry.nearestCircleSnap(lastSnapTargets, lastTransforms, paperX, paperY, 10.0);
    if (hit == null || hit.radiusModel <= 0.1) return null;
    pushUndo();
    final id = "ddim_" + (nextAnnotationId++);
    diameterDims.push({
      id: id,
      viewId: hit.viewId,
      cxModel: hit.modelX,
      cyModel: hit.modelY,
      radiusModel: hit.radiusModel,
      isDiameter: isDiameter,
      leaderDx: 14.0,
      leaderDy: -10.0
    });
    invalidateSheet();
    return id;
  }

  /**
   * Add a magnified circular Detail View (`Detail B`, `Detail C`, …) centered on `(paperX, paperY)`
   * inside whichever orthographic view was clicked.
   */
  public function addDetailViewAt(paperX:Float, paperY:Float, radiusModelMm:Float = 14.0,
      magnification:Float = 2.5):Null<String> {
    var pickedTr:Null<DrawingViewTransform> = null;
    for (tr in lastTransforms) {
      if (tr.viewport.contains(paperX, paperY)) {
        pickedTr = tr;
        break;
      }
    }
    if (pickedTr == null) return null;
    final modelPt = MechanicalDrawingGeometry.paperToModel(pickedTr, paperX, paperY);
    pushUndo();
    final letterCode = "B".code + (detailViews.length % 24);
    final label = String.fromCharCode(letterCode);
    final id = "Detail " + label;
    detailViews.push({
      id: id,
      label: label,
      parentViewId: pickedTr.viewId,
      cxModel: modelPt.x,
      cyModel: modelPt.y,
      radiusModel: radiusModelMm,
      magnification: magnification
    });
    invalidateSheet();
    return id;
  }

  /** Undo the most recent view/layout/annotation change. */
  public function undo():Bool {
    final prev = undoStack.pop();
    if (prev == null) return false;
    redoStack.push(toHxon());
    final applied = applyHxonSnapshot(prev);
    return applied.isOk();
  }

  /** Redo the most recently undone change. */
  public function redo():Bool {
    final next = redoStack.pop();
    if (next == null) return false;
    undoStack.push(toHxon());
    final applied = applyHxonSnapshot(next);
    return applied.isOk();
  }

  /** Serialize current drawing settings, viewport offsets, and annotations to `.drawing.hxon`. */
  public function toHxon():String {
    return MechanicalDrawingDocument.toHxon(snapshotState());
  }

  /** Load declarative `.drawing.hxon` source into this session (undoable). */
  public function loadHxon(source:String, recordUndo:Bool = true):Result<Void, String> {
    final parsed = try MechanicalDrawingDocument.parseHxon(source);
    if (recordUndo) pushUndo();
    applyState(parsed);
    invalidateSheet();
    return Ok();
  }

  /** Save this drawing session's declarative layout and annotations to a `.drawing.hxon` file. */
  public function saveHxonFile(path:String):Result<Void, String> {
    return Files.writeAtomicText(path, toHxon()).mapErr(e -> 'Cannot save $path: ${e.describe()}');
  }

  /** Load a `.drawing.hxon` file from disk into this session. */
  public function loadHxonFile(path:String):Result<Void, String> {
    final text = try Files.readText(path).mapErr(e -> 'Cannot read $path: ${e.describe()}');
    return loadHxon(text, true);
  }

  /** Invalidate composed sheet layout (retaining source & per-view projection caches). */
  public function invalidateSheet():Void {
    cachedKey = "";
    cachedSheet = null;
    revision++;
  }

  /** Invalidate all caches (source, projections, and composed sheet) and cancel any in-flight async projection. */
  public function invalidate():Void {
    projectionWorker.cancel();
    projecting = false;
    cachedSourceKey = "";
    cachedSource = null;
    projectedViewCache.clear();
    invalidateSheet();
  }

  /** Cancel any in-flight off-thread projection work and release cached drawing data. */
  public function dispose():Void {
    invalidate();
  }

  /** Effective model-to-paper scale factor used on the last composed sheet. */
  public function effectiveScaleFactor():Float return cachedScaleFactor;

  /**
   * Synchronous compose: uses cached source + cached view projections, computing any missing
   * projections immediately. Ideal for headless export and unit tests.
   */
  public function compose(scene:EditorScene, ?blueprint:BlueprintAssemblySession):Result<Sheet, String> {
    final source = switch resolveSource(scene, blueprint) {
      case Ok(s): s;
      case Err(msg):
        lastError = msg;
        return Err(msg);
    };
    final key = buildCacheKey(source.key);
    final existing = cachedSheet;
    if (existing != null && cachedKey == key) return Ok(existing);

    final specs = buildViewSpecs(source.boundsCenter);
    final views:Array<ProjectedDrawingView> = [];
    for (spec in specs) {
      final vKey = viewCacheKey(source.key, spec);
      final cached = projectedViewCache.get(vKey);
      if (cached != null) {
        projectionCacheHits++;
        views.push(cached);
        continue;
      }
      try {
        projectionRunCount++;
        final proj = DrawingProjection.project(source.part, source.metresPerUnit, spec);
        projectedViewCache.set(vKey, proj);
        views.push(proj);
      } catch (failure:Exception) {
        lastError = failure.message;
        return Err(failure.message);
      }
    }
    return finalizeSheet(source, views, key);
  }

  /**
   * Non-blocking UI compose: returns immediately when cached, or schedules missing BVH
   * projections off-thread via `LatestWinsAsyncWorker` while returning the previous sheet
   * (if available) and invoking `onReady` on `scheduler` once projections finish.
   */
  public function composeOrSchedule(scene:EditorScene, ?blueprint:BlueprintAssemblySession,
      scheduler:Null<Scheduler>, escaping ?onReady:() -> Void):Result<Sheet, String> {
    if (scheduler == null) return compose(scene, blueprint);
    final source = switch resolveSource(scene, blueprint) {
      case Ok(s): s;
      case Err(msg):
        lastError = msg;
        return Err(msg);
    };
    final key = buildCacheKey(source.key);
    final existing = cachedSheet;
    if (existing != null && cachedKey == key) return Ok(existing);

    final specs = buildViewSpecs(source.boundsCenter);
    final missing:Array<{viewKey:String, spec:DrawingViewSpec}> = [];
    final readyViews:Array<ProjectedDrawingView> = [];
    for (spec in specs) {
      final vKey = viewCacheKey(source.key, spec);
      final hit = projectedViewCache.get(vKey);
      if (hit != null) {
        projectionCacheHits++;
        readyViews.push(hit);
      } else {
        missing.push({viewKey: vKey, spec: spec});
      }
    }
    if (missing.length == 0) {
      projecting = false;
      return finalizeSheet(source, readyViews, key);
    }

    // Dispatch only the uncached views off-thread using latest-wins coalescing.
    projecting = true;
    final snapPart = source.part;
    final snapScale = source.metresPerUnit;
    final snapSourceKey = source.key;
    projectionWorker.submit(scheduler, () -> {
      final outcomes:Array<AsyncProjectionOutcome> = [];
      for (item in missing) {
        try {
          final proj = DrawingProjection.project(snapPart, snapScale, item.spec);
          outcomes.push({sourceKey: snapSourceKey, viewKey: item.viewKey, projected: Ok(proj)});
        } catch (failure:Exception) {
          outcomes.push({sourceKey: snapSourceKey, viewKey: item.viewKey, projected: Err(failure.message)});
        }
      }
      return outcomes;
    }, outcomes -> {
      projecting = false;
      for (o in outcomes) {
        if (o.sourceKey != cachedSourceKey) continue;
        switch o.projected {
          case Ok(proj):
            projectionRunCount++;
            projectedViewCache.set(o.viewKey, proj);
          case Err(msg):
            lastError = msg;
        }
      }
      cachedKey = "";
      revision++;
      if (onReady != null) onReady();
    }, err -> {
      projecting = false;
      lastError = err;
      revision++;
      if (onReady != null) onReady();
    }, "drawing-projection");

    // Keep displaying the last composed sheet while the background projection finishes.
    if (existing != null) return Ok(existing);
    return Err("Projecting 2D engineering views…");
  }

  /** Render the current engineering drawing sheet to physical-size SVG text. */
  public function renderSvg(scene:EditorScene, ?blueprint:BlueprintAssemblySession):Result<String, String> {
    final sheet = try compose(scene, blueprint);
    return SheetSvg.render(sheet);
  }

  /** Render the current engineering drawing sheet to PDF/A-2b bytes. */
  public function renderPdf(scene:EditorScene, ?blueprint:BlueprintAssemblySession):Result<Bytes, String> {
    final sheet = try compose(scene, blueprint);
    return SheetPdf.render([sheet], sheetNumber);
  }

  /** Render the current engineering drawing sheet to R12 ASCII DXF text via `SheetDxf`. */
  public function renderDxf(scene:EditorScene, ?blueprint:BlueprintAssemblySession):Result<String, String> {
    final sheet = try compose(scene, blueprint);
    return SheetDxf.render(sheet);
  }

  /** Write the current engineering drawing sheet directly to `.pdf`, `.svg`, or `.dxf`. */
  public function exportFile(scene:EditorScene, ?blueprint:BlueprintAssemblySession,
      path:String):Result<Void, String> {
    final sheet = try compose(scene, blueprint);
    return writeSheetToFile(sheet, path);
  }

  /** Serialize and write an already-composed `drawingkit.Sheet` to `.pdf`, `.svg`, or `.dxf` (safe off-thread). */
  public static function writeSheetToFile(sheet:Sheet, path:String):Result<Void, String> {
    return DrawingSvgExporter.writeFile(sheet, path);
  }

  function finalizeSheet(source:DrawingSourceSnapshot, views:Array<ProjectedDrawingView>,
      key:String):Result<Sheet, String> {
    final opts = new MechanicalSheetOptions(sheetId: sheetNumber,
      project: source.title,
      title: source.title + " · Engineering Drawing",
      number: sheetNumber,
      format:,
      portrait:,
      scale: scaleFactor > 0.0 ? scaleFactor : null,
      details: new SheetDetails(drawnBy, checkedBy, "Issued"),
      revision: new DrawingRevision(revisionCode, "Current", "Associative 2D drawing"),
      bomTitle: "PARTS LIST",
      bomRows: showBom ? source.bomRows : null,
      showDimensions:);

    final built = switch DrawingSvgExporter.toSheetWithScale(views, opts) {
      case Ok(s): s;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final sheet = built.sheet;
    cachedScaleFactor = built.scale;

    applyViewportOffsets(sheet);
    final transforms = MechanicalDrawingGeometry.computeViewTransforms(sheet, views, built.scale, showDimensions);
    sectionCutParentViewId = includeSection
      ? MechanicalDrawingGeometry.appendSectionCutLine(sheet, transforms, sectionAxis, source.boundsCenter)
      : null;

    // Build any user-authored circular Detail Views (`Detail B`, …) and apply their offsets if dragged.
    for (dv in detailViews) {
      final parentTr = transforms.get(dv.parentViewId);
      if (parentTr == null) continue;
      final detailVp = MechanicalDrawingGeometry.buildDetailViewport(sheet, parentTr, dv.id, dv.label,
        dv.cxModel, dv.cyModel, dv.radiusModel, dv.magnification);
      if (detailVp != null) {
        sheet.views.push(detailVp);
        applySingleViewportOffset(sheet, sheet.views.length - 1);
      }
    }

    lastTransforms = transforms;
    lastSnapTargets = MechanicalDrawingGeometry.extractSnapTargets(transforms);

    appendAutoBalloons(sheet, source.bomRows);
    appendAnnotations(sheet, transforms);

    lastError = "";
    cachedKey = key;
    cachedSheet = sheet;
    return Ok(sheet);
  }

  function pushUndo():Void {
    undoStack.push(toHxon());
    if (undoStack.length > MAX_HISTORY) undoStack.shift();
    redoStack.truncate(0);
  }

  function applyHxonSnapshot(source:String):Result<Void, String> {
    final parsed = try MechanicalDrawingDocument.parseHxon(source);
    applyState(parsed);
    invalidateSheet();
    return Ok();
  }

  function snapshotState():MechanicalDrawingState {
    final offsets:Array<{id:String, dx:Float, dy:Float}> = [];
    for (k => v in viewportOffsets) offsets.push({id: k, dx: v.dx, dy: v.dy});
    return {
      sheetNumber: sheetNumber,
      format: format,
      portrait: portrait,
      scaleFactor: scaleFactor,
      sectionAxis: sectionAxis,
      includeFront: includeFront,
      includeTop: includeTop,
      includeRight: includeRight,
      includeIso: includeIso,
      includeSection: includeSection,
      showHiddenLines: showHiddenLines,
      showDimensions: showDimensions,
      showBom: showBom,
      showBalloons: showBalloons,
      drawnBy: drawnBy,
      checkedBy: checkedBy,
      revisionCode: revisionCode,
      viewportOffsets: offsets,
      balloons: balloons.copy(),
      gdtFrames: gdtFrames.copy(),
      dimensions: dimensions.copy(),
      assocDimensions: assocDimensions.copy(),
      diameterDims: diameterDims.copy(),
      detailViews: detailViews.copy()
    };
  }

  function applyState(s:MechanicalDrawingState):Void {
    sheetNumber = s.sheetNumber;
    format = s.format;
    portrait = s.portrait;
    scaleFactor = s.scaleFactor;
    sectionAxis = s.sectionAxis;
    includeFront = s.includeFront;
    includeTop = s.includeTop;
    includeRight = s.includeRight;
    includeIso = s.includeIso;
    includeSection = s.includeSection;
    showHiddenLines = s.showHiddenLines;
    showDimensions = s.showDimensions;
    showBom = s.showBom;
    showBalloons = s.showBalloons;
    drawnBy = s.drawnBy;
    checkedBy = s.checkedBy;
    revisionCode = s.revisionCode;
    viewportOffsets.clear();
    for (o in s.viewportOffsets) viewportOffsets.set(o.id, {dx: o.dx, dy: o.dy});
    balloons.truncate(0);
    for (b in s.balloons) balloons.push(b);
    gdtFrames.truncate(0);
    for (g in s.gdtFrames) gdtFrames.push(g);
    dimensions.truncate(0);
    for (d in s.dimensions) dimensions.push(d);
    assocDimensions.truncate(0);
    for (ad in s.assocDimensions) assocDimensions.push(ad);
    diameterDims.truncate(0);
    for (dd in s.diameterDims) diameterDims.push(dd);
    detailViews.truncate(0);
    for (dv in s.detailViews) detailViews.push(dv);
    nextAnnotationId = Math.max(nextAnnotationId,
      balloons.length + gdtFrames.length + dimensions.length + assocDimensions.length + diameterDims.length
      + detailViews.length + 1).toInt();
  }

  function buildCacheKey(sourceKey:String):String {
    var offKey = "";
    for (k => v in viewportOffsets) offKey += '$k:${Math.fround(v.dx * 100.0)},${Math.fround(v.dy * 100.0)};';
    return '$sourceKey|$includeFront:$includeTop:$includeRight:$includeIso:$includeSection:$sectionAxis'
      + '|$showHiddenLines:$showDimensions:$showBom:$showBalloons'
      + '|$format:$portrait:$scaleFactor:$sheetNumber:$drawnBy:$checkedBy:$revisionCode'
      + '|$offKey|b${balloons.length}:g${gdtFrames.length}:d${dimensions.length}'
      + ':ad${assocDimensions.length}:dd${diameterDims.length}:dv${detailViews.length}:$revision';
  }

  function viewCacheKey(sourceKey:String, spec:DrawingViewSpec):String {
    final secKey = spec.section == null ? "" : 'sec$sectionAxis';
    return '$sourceKey|${spec.id}|h:${spec.showHiddenLines == true}|$secKey';
  }

  function buildViewSpecs(center:Array<Float>):Array<DrawingViewSpec> {
    return DrawingProjection.standardViewSpecs(center, includeFront, includeTop, includeRight, includeIso,
      includeSection, sectionAxis, showHiddenLines);
  }

  function applyViewportOffsets(sheet:Sheet):Void {
    for (i in 0...sheet.views.length) applySingleViewportOffset(sheet, i);
  }

  function applySingleViewportOffset(sheet:Sheet, i:Int):Void {
    final v = sheet.views[i];
    final off = viewportOffsets.get(v.id);
    if (off == null || (Math.abs(off.dx) < 1e-6 && Math.abs(off.dy) < 1e-6)) return;
    final nx = Math.max(10.0, Math.min(sheet.width - 10.0 - v.width, v.x + off.dx));
    final ny = Math.max(10.0, Math.min(sheet.height - 32.0 - v.height, v.y + off.dy));
    final content = new PaperContent(v.width, v.height, v.marks.copy(), v.markStyles);
    sheet.views[i] = new Viewport(v.id, "", nx, ny, v.scale, 0, 0, 0, 0, content:);
  }

  function appendAutoBalloons(sheet:Sheet, bomRows:Array<DrawingBomRow>):Void {
    if (!showBalloons || bomRows.length == 0 || sheet.views.length == 0) return;
    final primary = sheet.views.find(v -> v.id != "bom") ?? sheet.views[0];
    final count:Int = bomRows.length < 6 ? bomRows.length : 6;
    for (i in 0...count) {
      final row = bomRows[i];
      final tx = primary.x + primary.width * (0.25 + 0.1 * i);
      final ty = primary.y + primary.height * 0.35;
      final bx = primary.x + primary.width + 6.0;
      final by = primary.y + 8.0 + i * 9.5;
      drawBalloonMarks(sheet, row.item, bx, by, tx, ty);
    }
  }

  function appendAnnotations(sheet:Sheet, transforms:Map<String, DrawingViewTransform>):Void {
    for (b in balloons) drawBalloonMarks(sheet, b.itemNumber, b.x, b.y, b.targetX, b.targetY);
    for (g in gdtFrames) drawGdtMarks(sheet, g);
    for (d in dimensions) drawDimensionMarks(sheet, d);
    for (ad in assocDimensions) {
      final tr = transforms.get(ad.viewId);
      if (tr == null) continue;
      final p1 = MechanicalDrawingGeometry.modelToPaper(tr, ad.x1Model, ad.y1Model);
      final p2 = MechanicalDrawingGeometry.modelToPaper(tr, ad.x2Model, ad.y2Model);
      final mdx = ad.x2Model - ad.x1Model, mdy = ad.y2Model - ad.y1Model;
      final distMm = Math.sqrt(mdx * mdx + mdy * mdy);
      drawDimensionMarks(sheet, {
        id: ad.id,
        x1: p1.x,
        y1: p1.y,
        x2: p2.x,
        y2: p2.y,
        offsetMm: ad.offsetMm,
        label: formatNum(distMm) + " mm"
      });
    }
    for (dd in diameterDims) {
      final tr = transforms.get(dd.viewId);
      if (tr == null) continue;
      final center = MechanicalDrawingGeometry.modelToPaper(tr, dd.cxModel, dd.cyModel);
      final paperR = dd.radiusModel * tr.scaleFactor;
      final ang = Math.atan2(dd.leaderDy, dd.leaderDx);
      final rimX = center.x + Math.cos(ang) * paperR;
      final rimY = center.y + Math.sin(ang) * paperR;
      final endX = rimX + dd.leaderDx;
      final endY = rimY + dd.leaderDy;
      final dimStyle = new MarkStyle(styleName: "dimension");
      // Centre cross + leader line + horizontal landing + Ø/R value.
      addSheetMark(sheet, Line(center.x - 2.0, center.y, center.x + 2.0, center.y, Sheet.accent, 0.16),
        new MarkStyle(styleName: "centre"));
      addSheetMark(sheet, Line(center.x, center.y - 2.0, center.x, center.y + 2.0, Sheet.accent, 0.16),
        new MarkStyle(styleName: "centre"));
      addSheetMark(sheet, Line(rimX, rimY, endX, endY, Sheet.accent, 0.2), dimStyle);
      final landingDir = dd.leaderDx >= 0.0 ? 1.0 : -1.0;
      addSheetMark(sheet, Line(endX, endY, endX + landingDir * 12.0, endY, Sheet.accent, 0.2), dimStyle);
      final label = dd.isDiameter
        ? '∅${formatNum(dd.radiusModel * 2.0)} mm'
        : 'R${formatNum(dd.radiusModel)} mm';
      addSheetMark(sheet, Label(endX + landingDir * 6.0, endY - 2.0, label, 2.5, Sheet.accent), dimStyle);
    }
  }

  static function drawBalloonMarks(sheet:Sheet, item:String, bx:Float, by:Float, tx:Float, ty:Float):Void {
    final r = 3.6;
    final dx = tx - bx, dy = ty - by;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len > r + 0.5) {
      final sx = bx + (dx / len) * r;
      final sy = by + (dy / len) * r;
      addSheetMark(sheet, Line(sx, sy, tx, ty, "#334155", 0.2), new MarkStyle(styleName: "callout-leader"));
    }
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...16) {
      final a = (k / 16.0) * Math.PI * 2.0;
      pts.push({x: bx + Math.cos(a) * r, y: by + Math.sin(a) * r});
    }
    addSheetMark(sheet, Polygon(pts, "#ffffff", 0.25), new MarkStyle(styleName: "callout-label"));
    addSheetMark(sheet, Label(bx, by, item, 2.5, Sheet.dark), new MarkStyle(styleName: "callout-label"));
  }

  static function drawGdtMarks(sheet:Sheet, g:DrawingGdtFrame):Void {
    final cells = [g.symbol, g.tolerance];
    if (g.datumA.trim() != "") cells.push(g.datumA.trim());
    if (g.datumB.trim() != "") cells.push(g.datumB.trim());
    final h = 6.0;
    final widths = [for (c in cells) Math.max(6.0, c.codePointCount() * 2.1 + 3.0)];
    addSheetMark(sheet, Line(g.x, g.y + h * 0.5, g.targetX, g.targetY, "#334155", 0.2),
      new MarkStyle(styleName: "callout-leader"));
    var cursor = g.x;
    for (i in 0...cells.length) {
      final cw = widths[i];
      addSheetMark(sheet, Box(cursor, g.y, cw, h, "#ffffff", 0.25), new MarkStyle(styleName: "callout-label"));
      addSheetMark(sheet, Label(cursor + cw * 0.5, g.y + h * 0.5, cells[i], 2.4, Sheet.dark),
        new MarkStyle(styleName: "callout-label"));
      cursor += cw;
    }
  }

  static function drawDimensionMarks(sheet:Sheet, d:DrawingLinearDim):Void {
    final dx = d.x2 - d.x1, dy = d.y2 - d.y1;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4) return;
    final nx = -dy / len, ny = dx / len;
    final ax = d.x1 + nx * d.offsetMm, ay = d.y1 + ny * d.offsetMm;
    final bx = d.x2 + nx * d.offsetMm, by = d.y2 + ny * d.offsetMm;
    final dimStyle = new MarkStyle(styleName: "dimension");
    addSheetMark(sheet, Line(d.x1, d.y1, ax, ay, Sheet.accent, 0.16), dimStyle);
    addSheetMark(sheet, Line(d.x2, d.y2, bx, by, Sheet.accent, 0.16), dimStyle);
    addSheetMark(sheet, Line(ax, ay, bx, by, Sheet.accent, 0.22), dimStyle);
    final mx = (ax + bx) * 0.5, my = (ay + by) * 0.5 - 2.2;
    addSheetMark(sheet, Label(mx, my, d.label, 2.5, Sheet.accent), dimStyle);
  }

  static function addSheetMark(sheet:Sheet, mark:Mark, ?style:MarkStyle):Void {
    final idx = sheet.marks.length;
    sheet.marks.push(mark);
    if (style != null) sheet.markStyles.set(idx, style);
  }

  /** Cheaply inspect the active source identity key before tessellating anything. */
  function currentSourceKey(scene:EditorScene, blueprint:Null<BlueprintAssemblySession>):Null<String> {
    final part = scene.part;
    if (part != null) {
      final doc = part.current.partDocument;
      if (doc == null) return null;
      final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
      final id = doc.part.header.id ?? label;
      return "hxon:" + part.revision + ":" + id;
    }
    if (blueprint != null && !blueprint.closed) {
      final eval = blueprint.evaluated();
      if (eval != null && eval.resolved.length > 0)
        return "bp:" + blueprint.revision + ":exp" + blueprint.explodeRevision + ":" + eval.name;
    }
    final selected = scene.object(scene.selectedId);
    if (selected != null && scene.isCadPart(selected.id)) {
      final cad = scene.cadSession(selected.id);
      if (cad.document.outputFeatureOrNull()?.currentShape() != null) return "cad:" + selected.id + ":" + cad.revision;
    }
    return null;
  }

  /** Resolve or return the cached tessellated `DrawingSourceSnapshot` for the current part/assembly. */
  function resolveSource(scene:EditorScene,
      blueprint:Null<BlueprintAssemblySession>):Result<DrawingSourceSnapshot, String> {
    final probeKey = currentSourceKey(scene, blueprint);
    final cached = cachedSource;
    if (probeKey != null && cached != null && cachedSourceKey == probeKey) {
      sourceCacheHits++;
      return Ok(cached);
    }
    final fresh = extractSource(scene, blueprint)?;
    sourceExtractCount++;
    if (cachedSourceKey != fresh.key) projectedViewCache.clear();
    cachedSourceKey = fresh.key;
    cachedSource = fresh;
    return Ok(fresh);
  }

  function extractSource(scene:EditorScene,
      blueprint:Null<BlueprintAssemblySession>):Result<DrawingSourceSnapshot, String> {
    // 1. `.part.hxon` parametric part
    final part = scene.part;
    if (part != null) {
      final doc = part.current.partDocument;
      if (doc == null) return Err("Open part has no evaluated CAD geometry");
      final shape = doc.result();
      final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
      final id = doc.part.header.id ?? label;
      final extracted = CadExportHelpers.shapeToSceneArtifactPart(id, label, shape);
      final sheetMat = doc.sheetFeature()?.sheet()?.material?.id ?? "";
      return Ok({
        key: "hxon:" + part.revision + ":" + id,
        part: extracted.part,
        metresPerUnit: doc.document.metresPerUnit,
        boundsCenter: extracted.boundsCenter,
        title: label,
        bomRows: [new DrawingBomRow("1", id, label, "1", sheetMat)]
      });
    }

    // 2. `.assembly.hxon` parametric blueprint assembly
    if (blueprint != null && !blueprint.closed) {
      final eval = blueprint.evaluated();
      if (eval != null && eval.resolved.length > 0) {
        final items:Array<{
          mesh:Mesh, ox:Float, oy:Float, oz:Float,
          xx:Float, xy:Float, xz:Float,
          yx:Float, yy:Float, yz:Float,
          zx:Float, zy:Float, zz:Float
        }> = [];
        final meshesByHash = new Map<String, Mesh>();
        final counts = new Map<String, {partId:String, desc:String, qty:Int}>();
        final order:Array<String> = [];
        for (occ in eval.resolved) {
          final compiled = blueprint.compiled(occ.id);
          if (compiled == null) continue;
          var mesh = meshesByHash.get(compiled.blueprintHash);
          if (mesh == null) {
            mesh = compiled.part.shape.tessellate(0.12, 0.45);
            meshesByHash.set(compiled.blueprintHash, mesh);
          }
          final p = blueprint.displayPose(occ);
          items.push({
            mesh: mesh,
            ox: p.ox, oy: p.oy, oz: p.oz,
            xx: p.xx, xy: p.xy, xz: p.xz,
            yx: p.yx, yy: p.yy, yz: p.yz,
            zx: p.zx, zy: p.zy, zz: p.zz
          });
          final key = occ.componentId;
          final existing = counts.get(key);
          if (existing == null) {
            counts.set(key, {partId: key, desc: occ.label, qty: 1});
            order.push(key);
          } else {
            counts.set(key, {partId: existing.partId, desc: existing.desc, qty: existing.qty + 1});
          }
        }
        if (items.length > 0) {
          final merged = Mesh.mergeTransformed(items);
          final lo = merged.bounds.get_min(), hi = merged.bounds.get_max();
          final center = [
            (lo.get_x() + hi.get_x()) * 0.5,
            (lo.get_y() + hi.get_y()) * 0.5,
            (lo.get_z() + hi.get_z()) * 0.5
          ];
          final title = eval.name;
          final artifact = CadExportHelpers.meshToSceneArtifactPart(title, title, merged.mesh);
          final bom:Array<DrawingBomRow> = [];
          for (i in 0...order.length) {
            final row = counts.get(order[i]);
            if (row != null) bom.push(new DrawingBomRow('${i + 1}', row.partId, row.desc, '${row.qty}', ""));
          }
          return Ok({
            key: "bp:" + blueprint.revision + ":exp" + blueprint.explodeRevision + ":" + title,
            part: artifact,
            metresPerUnit: 0.001,
            boundsCenter: center,
            title: title,
            bomRows: bom
          });
        }
      }
    }

    // 3. Fallback: selected legacy CAD part in scene
    final selected = scene.object(scene.selectedId);
    if (selected != null && scene.isCadPart(selected.id)) {
      final cad = scene.cadSession(selected.id);
      final shape = cad.document.outputFeatureOrNull()?.currentShape();
      if (shape != null) {
        final extracted = CadExportHelpers.shapeToSceneArtifactPart(selected.id, selected.label, shape);
        return Ok({
          key: "cad:" + selected.id + ":" + cad.revision,
          part: extracted.part,
          metresPerUnit: cad.document.metresPerUnit,
          boundsCenter: extracted.boundsCenter,
          title: selected.label,
          bomRows: [new DrawingBomRow("1", selected.id, selected.label, "1", "")]
        });
      }
    }

    return Err("Open a .part.hxon part or .assembly.hxon assembly to generate a 2D engineering drawing.");
  }

  static function formatNum(v:Float):String {
    final r = v.roundTo(1);
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
