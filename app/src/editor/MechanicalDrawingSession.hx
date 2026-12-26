package app.editor;

import app.BlueprintAssemblySession;
import app.EditorScene;
import app.drawing.DrawingCamera;
import app.editor.FastPreviewController.LatestWinsAsyncWorker;
import app.editor.MechanicalDrawingDocument.MechanicalDrawingState;
import cadkit.Mesh;
import cadkit.Shape;
import cadkit.threads.Threads;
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
import materia.drawing.DrawingProjection;
import materia.drawing.DrawingProjection.DrawingSectionSpec;
import materia.drawing.DrawingProjection.DrawingViewSpec;
import materia.drawing.DrawingProjection.ProjectedDrawingView;
import materia.drawing.DrawingSvgExporter;
import materia.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.drawing.DrawingSvgExporter.MechanicalSheetOptions;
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
class MechanicalDrawingSession implements Observable {
  static inline var MAX_HISTORY:Int = 64;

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

  // User layout offsets & annotations (paper mm)
  public final viewportOffsets:Map<String, {dx:Float, dy:Float}> = [];
  public final balloons:Array<DrawingBalloon> = [];
  public final gdtFrames:Array<DrawingGdtFrame> = [];
  public final dimensions:Array<DrawingLinearDim> = [];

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
  var nextAnnotationId:Int = 1;

  // Off-thread latest-wins worker for heavy projections
  final projectionWorker = new LatestWinsAsyncWorker<Array<AsyncProjectionOutcome>>();

  public function new() {}

  public var canUndo(get, never):Bool;
  function get_canUndo():Bool return undoStack.length > 0;

  public var canRedo(get, never):Bool;
  function get_canRedo():Bool return redoStack.length > 0;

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
    if (balloons.length == 0 && gdtFrames.length == 0 && dimensions.length == 0) return;
    pushUndo();
    balloons.truncate(0);
    gdtFrames.truncate(0);
    dimensions.truncate(0);
    invalidateSheet();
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

  /** Invalidate all caches (source, projections, and composed sheet). */
  public function invalidate():Void {
    cachedSourceKey = "";
    cachedSource = null;
    projectedViewCache.clear();
    invalidateSheet();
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
      scheduler:Null<Scheduler>, escaping ?onReady:Void->Void):Result<Sheet, String> {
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
    final lower = path.toLowerCase();
    if (lower.endsWith(".pdf")) return SheetPdf.write([sheet], path);
    if (lower.endsWith(".svg")) {
      final text = try SheetSvg.render(sheet);
      return Files.writeAtomicText(path, text).mapErr(e -> 'Cannot write $path: ${e.describe()}');
    }
    if (lower.endsWith(".dxf")) return SheetDxf.write(sheet, path);
    return Err('Unsupported drawing export extension for "$path" (use .pdf, .svg, or .dxf)');
  }

  function finalizeSheet(source:DrawingSourceSnapshot, views:Array<ProjectedDrawingView>,
      key:String):Result<Sheet, String> {
    final opts = new MechanicalSheetOptions(
      sheetId: sheetNumber,
      project: source.title,
      title: source.title + " · Engineering Drawing",
      number: sheetNumber,
      format: format,
      portrait: portrait,
      scale: scaleFactor > 0.0 ? scaleFactor : null,
      details: new SheetDetails(drawnBy, checkedBy, "Issued"),
      revision: new DrawingRevision(revisionCode, "Current", "Associative 2D drawing"),
      bomTitle: "PARTS LIST",
      bomRows: showBom ? source.bomRows : null,
      showDimensions: showDimensions
    );

    final built = switch DrawingSvgExporter.toSheetWithScale(views, opts) {
      case Ok(s): s;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final sheet = built.sheet;
    cachedScaleFactor = built.scale;

    applyViewportOffsets(sheet);
    appendAutoBalloons(sheet, source.bomRows);
    appendAnnotations(sheet);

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
      dimensions: dimensions.copy()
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
    nextAnnotationId = Math.max(nextAnnotationId, balloons.length + gdtFrames.length + dimensions.length + 1).toInt();
  }

  function buildCacheKey(sourceKey:String):String {
    var offKey = "";
    for (k => v in viewportOffsets) offKey += '$k:${Math.round(v.dx * 100)},${Math.round(v.dy * 100)};';
    return '$sourceKey|$includeFront:$includeTop:$includeRight:$includeIso:$includeSection:$sectionAxis'
      + '|$showHiddenLines:$showDimensions:$showBom:$showBalloons'
      + '|$format:$portrait:$scaleFactor:$sheetNumber:$drawnBy:$checkedBy:$revisionCode'
      + '|$offKey|b${balloons.length}:g${gdtFrames.length}:d${dimensions.length}:$revision';
  }

  function viewCacheKey(sourceKey:String, spec:DrawingViewSpec):String {
    final secKey = spec.section == null ? "" : 'sec$sectionAxis';
    return '$sourceKey|${spec.id}|h:${spec.showHiddenLines == true}|$secKey';
  }

  function buildViewSpecs(center:Array<Float>):Array<DrawingViewSpec> {
    final specs:Array<DrawingViewSpec> = [];
    if (includeFront) specs.push({
      id: "Front",
      direction: [0.0, -1.0, 0.0],
      up: [0.0, 0.0, 1.0],
      showHiddenLines: showHiddenLines
    });
    if (includeTop) specs.push({
      id: "Top",
      direction: [0.0, 0.0, 1.0],
      up: [0.0, 1.0, 0.0],
      showHiddenLines: showHiddenLines
    });
    if (includeRight) specs.push({
      id: "Right",
      direction: [1.0, 0.0, 0.0],
      up: [0.0, 0.0, 1.0],
      showHiddenLines: showHiddenLines
    });
    if (includeIso) {
      final inv3 = 1.0 / Math.sqrt(3.0);
      final inv6 = 1.0 / Math.sqrt(6.0);
      specs.push({
        id: "Isometric",
        direction: [inv3, -inv3, inv3],
        up: [-inv6, inv6, 2.0 * inv6],
        showHiddenLines: false
      });
    }
    if (includeSection) {
      final normal = sectionAxis == 0 ? [1.0, 0.0, 0.0] : (sectionAxis == 1 ? [0.0, -1.0, 0.0] : [0.0, 0.0, 1.0]);
      final up = sectionAxis == 2 ? [0.0, 1.0, 0.0] : [0.0, 0.0, 1.0];
      specs.push({
        id: "Section A-A",
        direction: normal,
        up: up,
        showHiddenLines: false,
        section: new DrawingSectionSpec(center, normal, false)
      });
    }
    return specs;
  }

  function applyViewportOffsets(sheet:Sheet):Void {
    for (i in 0...sheet.views.length) {
      final v = sheet.views[i];
      final off = viewportOffsets.get(v.id);
      if (off == null || (Math.abs(off.dx) < 1e-6 && Math.abs(off.dy) < 1e-6)) continue;
      final nx = Math.max(10.0, Math.min(sheet.width - 10.0 - v.width, v.x + off.dx));
      final ny = Math.max(10.0, Math.min(sheet.height - 32.0 - v.height, v.y + off.dy));
      final content = new PaperContent(v.width, v.height, v.marks.copy(), v.markStyles);
      sheet.views[i] = new Viewport(v.id, "", nx, ny, v.scale, 0, 0, 0, 0, content: content);
    }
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

  function appendAnnotations(sheet:Sheet):Void {
    for (b in balloons) drawBalloonMarks(sheet, b.itemNumber, b.x, b.y, b.targetX, b.targetY);
    for (g in gdtFrames) drawGdtMarks(sheet, g);
    for (d in dimensions) drawDimensionMarks(sheet, d);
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
      if (eval != null && eval.resolved.length > 0) return "bp:" + blueprint.revision + ":" + eval.name;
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
    final fresh = switch extractSource(scene, blueprint) {
      case Ok(s): s;
      case Err(msg): return Err(msg);
    };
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
      final bounds = shape.bounds();
      final lo = bounds.get_min(), hi = bounds.get_max();
      final center = [
        (lo.get_x() + hi.get_x()) * 0.5,
        (lo.get_y() + hi.get_y()) * 0.5,
        (lo.get_z() + hi.get_z()) * 0.5
      ];
      final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
      final id = doc.part.header.id ?? label;
      final artifact = artifactFromShape(id, label, shape);
      final sheetMat = doc.sheetFeature()?.sheet()?.material?.id ?? "";
      return Ok({
        key: "hxon:" + part.revision + ":" + id,
        part: artifact,
        metresPerUnit: doc.document.metresPerUnit,
        boundsCenter: center,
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
        final counts = new Map<String, {partId:String, desc:String, qty:Int}>();
        final order:Array<String> = [];
        for (occ in eval.resolved) {
          final compiled = blueprint.compiled(occ.id);
          if (compiled == null) continue;
          final mesh = compiled.part.shape.tessellate(0.12, 0.45);
          final p = occ.pose;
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
            existing.qty++;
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
          final artifact:SceneArtifactPart = {
            id: title,
            name: title,
            red: 0.55,
            green: 0.62,
            blue: 0.70,
            vertexCount: merged.mesh.vertexCount,
            indexCount: merged.mesh.indexCount,
            vertices: merged.mesh.vertices,
            normals: merged.mesh.normals,
            indices: merged.mesh.indices,
            edgeSegments: merged.mesh.edgeSegments,
            edgeIds: merged.mesh.edgeIds,
            faceRanges: []
          };
          final bom:Array<DrawingBomRow> = [];
          for (i in 0...order.length) {
            final row = counts.get(order[i]);
            if (row != null) bom.push(new DrawingBomRow('${i + 1}', row.partId, row.desc, '${row.qty}', ""));
          }
          return Ok({
            key: "bp:" + blueprint.revision + ":" + title,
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
        final bounds = shape.bounds();
        final lo = bounds.get_min(), hi = bounds.get_max();
        final center = [
          (lo.get_x() + hi.get_x()) * 0.5,
          (lo.get_y() + hi.get_y()) * 0.5,
          (lo.get_z() + hi.get_z()) * 0.5
        ];
        return Ok({
          key: "cad:" + selected.id + ":" + cad.revision,
          part: artifactFromShape(selected.id, selected.label, shape),
          metresPerUnit: cad.document.metresPerUnit,
          boundsCenter: center,
          title: selected.label,
          bomRows: [new DrawingBomRow("1", selected.id, selected.label, "1", "")]
        });
      }
    }

    return Err("Open a .part.hxon part or .assembly.hxon assembly to generate a 2D engineering drawing.");
  }

  static function artifactFromShape(id:String, label:String, shape:Shape):SceneArtifactPart {
    final mesh = shape.tessellate(0.08, 0.4);
    final threads = Threads.renderData(shape);
    return {
      id: id,
      name: label,
      red: 0.55,
      green: 0.62,
      blue: 0.70,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      edgeIds: mesh.edgeIds,
      faceRanges: [],
      threads: threads.length > 0 ? threads : null
    };
  }

  static function formatNum(v:Float):String {
    final r = Math.fround(v * 10.0) / 10.0;
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
