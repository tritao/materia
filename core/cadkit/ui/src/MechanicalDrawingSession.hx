package cadkit.ui;

import app.core.drawing.PaperSheetCanvas.PaperSnapReticle;
import app.core.drawing.SheetToolController;
import app.core.drawing.SheetToolController.SheetAnnotationTool;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import cadkit.Shape;
import cadkit.commands.CadExportHelpers;
import cadkit.ui.FastPreviewController.LatestWinsAsyncWorker;
import componentkit.commands.BlueprintAssemblyExport;
import drawingkit.Sheet;
import drawingkit.Sheet.DrawingRevision;
import drawingkit.Sheet.SheetDetails;
import drawingkit.SheetAnnotations.AssocDimSpec;
import drawingkit.SheetAnnotations.BalloonSpec;
import drawingkit.SheetAnnotations.DatumSpec;
import drawingkit.SheetAnnotations.DetailCalloutSpec;
import drawingkit.SheetAnnotations.DiameterDimSpec;
import drawingkit.SheetAnnotations.GdtSpec;
import drawingkit.SheetAnnotations.LinearDimSpec;
import drawingkit.SheetAnnotations.SectionCutSpec;
import drawingkit.SheetAnnotations.SurfaceFinishSpec;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSnap;
import drawingkit.SheetSnap.SheetSnapTarget;
import drawingkit.SheetSvg;
import materia.project.SceneArtifact.SceneArtifactPart;
import projectkit.drawing.DrawingCamera;
import projectkit.drawing.DrawingProjection;
import projectkit.drawing.DrawingProjection.DrawingAnalyticalCircle;
import projectkit.drawing.DrawingProjection.DrawingSectionSpec;
import projectkit.drawing.DrawingProjection.DrawingViewSpec;
import projectkit.drawing.DrawingProjection.ProjectedDrawingView;
import projectkit.drawing.DrawingSvgExporter;
import projectkit.drawing.DrawingSvgExporter.DrawingBomRow;
import projectkit.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import projectkit.drawing.HoleCalloutExtractor.DrawingFeatureMetadata;
import projectkit.drawing.MechanicalDrawingDocument;
import projectkit.drawing.MechanicalDrawingDocument.DrawingSectionViewInput;
import projectkit.drawing.MechanicalDrawingDocument.MechanicalDrawingState;
import std.Observable;
import std.async.Scheduler;
import std.bytes.Bytes;
import std.fs.Files;

/** Active interactive placement tool inside the 2D Mechanical Drawings panel. */
enum DrawingTool {
  Select;
  Balloon;
  Gdt;
  SurfaceFinish;
  Datum;
  LinearDimension;
  Diameter;
  DetailView;
}

/** Reference to a user-editable draggable annotation on the 2D engineering sheet. */
enum DraggableAnnotationRef {
  Dim(id:String);
  AssocDim(id:String);
  DiameterDim(id:String);
  Balloon(id:String);
  Gdt(id:String);
  SurfaceFinish(id:String);
  Datum(id:String);
}

/** Evaluated geometry + BOM snapshot fed into `DrawingProjection` and `DrawingSvgExporter`. */
typedef DrawingSourceSnapshot = {
  final key:String;
  final part:SceneArtifactPart;
  final analyticalCircles:Array<DrawingAnalyticalCircle>;
  final ?features:DrawingFeatureMetadata;
  final metresPerUnit:Float;
  final boundsCenter:Array<Float>;
  final title:String;
  final bomRows:Array<DrawingBomRow>;
  final blueprintDrawingRevision:Int;
}

/** Single-part geometry extracted from a host CAD scene for 2D drawing projection. */
typedef DrawingPartInput = {
  final key:String;
  final id:String;
  final label:String;
  final shape:Shape;
  final metresPerUnit:Float;
  final material:String;
  final ?features:DrawingFeatureMetadata;
}

/** Per-component detail sheet input supplied by a multi-part assembly source. */
typedef DrawingDetailPartInput = {
  final projectName:String;
  final componentId:String;
  final label:String;
  final shape:Shape;
}

/** Minimal CAD scene contract read by `MechanicalDrawingSession` without coupling `cadkit.ui` to `app`. */
interface DrawingSceneSource {
  public function drawingPartKey():Null<String>;
  public function drawingPartExtract():Result<Null<DrawingPartInput>, String>;
  public function drawingSelectedCadKey():Null<String>;
  public function drawingSelectedCadExtract():Null<DrawingPartInput>;
}

/** Minimal assembly session contract read by `MechanicalDrawingSession` without coupling `cadkit.ui` to `simkit-blueprint-ui`. */
interface DrawingAssemblySource {
  public private(set) var closed:Bool;
  public private(set) var drawingRevision:Int;
  public private(set) var fastPreviewActive:Bool;

  public function drawingAssemblyKey():Null<String>;
  public function extractMainDrawingSource():Result<Null<DrawingSourceSnapshot>, String>;
  public function extractDetailPartSources():Array<DrawingDetailPartInput>;
  public function currentExplodeFactor():Float return 0.0;
  public function setExplodeFactor(_factor:Float):Void {}
  public function suggestedDrawingFileName(_ext:String):Null<String> return null;
  public function exportComposedDrawing(_sheet:Sheet, _path:String, _ext:String, _fallbackName:String,
      _bomLineCount:Int):Null<Result<Void, String>> return null;
  public function recordDrawingExportOutcome(_outcome:Result<Void, String>, _path:String, _ext:String,
      _fallbackName:String, _bomLineCount:Int):Void {}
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
  /** Host extension slot key storing the per-host 2D mechanical drawing session. */
  public static final HOST_KEY = ExtensionKey<MechanicalDrawingSession>("cad.drawing-session",
    raw -> raw as? MechanicalDrawingSession);

  /** Returns the per-host 2D mechanical drawing session, creating and registering it on first access. */
  public static function of(host:WorkbenchHost):MechanicalDrawingSession
    return host.extensions.getOrCreate(HOST_KEY, () -> MechanicalDrawingSession());

  static inline final MAX_HISTORY:Int = 64;

  public final camera = DrawingCamera();

  // Sheet layout & view options
  public var sourcePath:String = "";
  public var explodeFactor:Float = 0.0;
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
  public var showCenterlines:Bool = true;
  public var showCallouts:Bool = true;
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
  public var gdtDatumC:String = "";
  public var gdtModifier:String = "";
  public var surfaceFinishRa:String = "Ra 1.6";
  public var surfaceFinishProcess:String = "machined";
  public var datumLabel:String = "A";
  public var selectedViewportId:String = "";
  public var selectedAnnotation:Null<DraggableAnnotationRef> = null;
  public var pendingDimStart:Null<{x:Float, y:Float}> = null;

  // Live annotation drag state (transient, committed as one undo step on release)
  @:unobservable var draggingAnnotation:Null<DraggableAnnotationRef> = null;
  @:unobservable var dragStartSnapshot:Null<String> = null;
  @:unobservable var dragStartPaperX:Float = 0.0;
  @:unobservable var dragStartPaperY:Float = 0.0;
  @:unobservable var dragOrigOffsetMm:Float = 0.0;
  @:unobservable var dragOrigPosX:Float = 0.0;
  @:unobservable var dragOrigPosY:Float = 0.0;

  // User layout offsets, annotations & detail views
  public final viewportOffsets:Map<String, {dx:Float, dy:Float}> = [];
  public final balloons:Array<BalloonSpec> = [];
  public final gdtFrames:Array<GdtSpec> = [];
  public final surfaceFinishes:Array<SurfaceFinishSpec> = [];
  public final datums:Array<DatumSpec> = [];
  public final dimensions:Array<LinearDimSpec> = [];
  public final assocDimensions:Array<AssocDimSpec> = [];
  public final diameterDims:Array<DiameterDimSpec> = [];
  public final sectionViews:Array<SectionCutSpec> = [];
  public final detailViews:Array<DetailCalloutSpec> = [];

  /** Parent viewport id where the `A—A` cutting-plane line was drawn on the last compose, if any. */
  @:unobservable public var sectionCutParentViewId:Null<String> = null;

  /** Incremented whenever view options, layout offsets, annotations, or async projections change. */
  public var revision:Int = 0;
  @:unobservable public var lastError:String = "";
  @:unobservable public var projecting:Bool = false;

  // Cache diagnostics (useful for tests and profiling)
  @:unobservable public var sourceExtractCount:Int = 0;
  @:unobservable public var sourceCacheHits:Int = 0;
  @:unobservable public var projectionRunCount:Int = 0;
  @:unobservable public var projectionCacheHits:Int = 0;
  /** Last committed `BlueprintAssemblySession.drawingRevision` composed onto this sheet (`-1` when none/cleared). */
  @:unobservable public private(set) var lastDrawingRevision:Int = -1;

  // Undo / redo stacks storing canonical `.drawing.hxon` snapshots
  @:unobservable final undoStack:Array<String> = [];
  @:unobservable final redoStack:Array<String> = [];

  // Two-level caches + composed sheet cache
  @:unobservable var cachedSourceKey:String = "";
  @:unobservable var cachedSource:Null<DrawingSourceSnapshot> = null;
  @:unobservable var lastBlueprintSession:Null<DrawingAssemblySource> = null;
  @:unobservable final projectedViewCache:Map<String, ProjectedDrawingView> = [];
  @:unobservable var cachedKey:String = "";
  @:unobservable var cachedSheet:Null<Sheet> = null;
  @:unobservable var lastComposedSheet:Null<Sheet> = null;
  @:unobservable var lastBomRows:Array<DrawingBomRow> = [];
  @:unobservable var cachedScaleFactor:Float = 1.0;
  @:unobservable var lastSnapTargets:Array<SheetSnapTarget> = [];
  @:unobservable var nextAnnotationId:Int = 1;

  // Off-thread latest-wins worker for heavy projections
  @:unobservable final projectionWorker = LatestWinsAsyncWorker<Array<AsyncProjectionOutcome>>();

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
    final clamped = if (axis < 0) 0 else if (axis > 2) 2 else axis;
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
      case "centerlines": showCenterlines = !showCenterlines;
      case "callouts": showCallouts = !showCallouts;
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
    balloons.push(BalloonSpec(id, itemNumber, x, y, targetX, targetY));
    invalidateSheet();
    return id;
  }

  /** Place an ISO 1101 GD&T feature-control frame at `(x, y)` with leader to `(targetX, targetY)` in paper mm. */
  public function addGdtFrame(x:Float, y:Float, targetX:Float, targetY:Float,
      ?options:{?symbol:String, ?tolerance:String, ?datumA:String, ?datumB:String,
    ?datumC:String, ?modifier:String}):String {
    pushUndo();
    final id = "gdt_" + (nextAnnotationId++);
    gdtFrames.push(GdtSpec(id, options?.symbol ?? gdtSymbol, options?.tolerance ?? gdtTolerance,
      options?.datumA ?? gdtDatumA, options?.datumB ?? gdtDatumB, x, y, targetX, targetY,
      options?.datumC ?? gdtDatumC, options?.modifier ?? gdtModifier));
    invalidateSheet();
    return id;
  }

  /** Place an ISO 1302 surface finish checkmark callout at `(x, y)` pointing at `(targetX, targetY)` in paper mm. */
  public function addSurfaceFinish(x:Float, y:Float, targetX:Float, targetY:Float,
      ?ra:String, ?process:String):String {
    pushUndo();
    final id = "sf_" + (nextAnnotationId++);
    surfaceFinishes.push(SurfaceFinishSpec(id, ra ?? surfaceFinishRa, process ?? surfaceFinishProcess,
      x, y, targetX, targetY));
    invalidateSheet();
    return id;
  }

  /** Place an ISO 5459 datum feature triangle (`▼ [label]`) at `(x, y)` touching `(targetX, targetY)` in paper mm. */
  public function addDatum(label:String, x:Float, y:Float, targetX:Float, targetY:Float):String {
    pushUndo();
    final id = "datum_" + (nextAnnotationId++);
    datums.push(DatumSpec(id, label, x, y, targetX, targetY));
    invalidateSheet();
    return id;
  }

  /** Add a declarative ISO 128-40 cutting-plane section callout on `parentViewId`. */
  public function addSectionView(spec:SectionCutSpec):Void {
    pushUndo();
    sectionViews.push(spec);
    invalidateSheet();
  }

  /**
   * Author the live section: its `section_view` line replaces any with the same label, and the sheet gets the view
   * that line cuts.
   */
  public function addLiveSectionView(input:DrawingSectionViewInput):Void {
    pushUndo();
    final label = input.header.labels.length > 0 ? input.header.labels[0] : "A";
    var index = sectionViews.length - 1;
    while (index >= 0) {
      if (sectionViews[index].label == label) sectionViews.splice(index, 1);
      index--;
    }
    sectionViews.push(SectionCutSpec(label, input.parent, input.x1, input.y1, input.x2, input.y2, input.lookX,
      input.lookY));
    includeSection = true;
    switch input.parent {
      case "Top": includeTop = true;
      case "Front": includeFront = true;
      case "Right": includeRight = true;
      default:
    }
    final normal = sectionNormal(input.parent, input.lookX, input.lookY);
    if (normal != null) sectionAxis = dominantAxis(normal);
    invalidateSheet();
  }

  static function dominantAxis(normal:Array<Float>):Int {
    if (Math.abs(normal[2]) > 0.7) return 2;
    return Math.abs(normal[1]) > 0.7 ? 1 : 0;
  }

  /** The `section_view` that the projected Section A-A follows, when the sheet has one. */
  function cutOfSectionA():Null<SectionCutSpec>
    return includeSection
      ? sectionViews.find(cut -> cut.label == "A" && sectionNormal(cut.parentViewId, cut.lookDirX,
      cut.lookDirY) != null) : null;

  /** The model direction a cutting line's arrows point, from its parent view's paper directions. */
  static function sectionNormal(parent:String, lookX:Float, lookY:Float):Null<Array<Float>> {
    final length = Math.sqrt(lookX * lookX + lookY * lookY);
    if (!(length > 1e-9)) return null;
    final x = lookX / length;
    final y = lookY / length;
    return switch parent {
      case "Top": [x, y, 0.0];
      case "Front": [x, 0.0, y];
      case "Right": [0.0, x, y];
      default: null;
    };
  }

  /** Point Section A-A along `cut`: seen from the side that is removed, cut where the line is. */
  static function followCut(spec:DrawingViewSpec, cut:SectionCutSpec):DrawingViewSpec {
    final look = sectionNormal(cut.parentViewId, cut.lookDirX, cut.lookDirY);
    final origin = switch cut.parentViewId {
      case "Top": [cut.startModelX, cut.startModelY, 0.0];
      case "Front": [cut.startModelX, 0.0, cut.startModelY];
      default: [0.0, cut.startModelX, cut.startModelY];
    };
    if (look == null) return spec;
    final direction = [-look[0], -look[1], -look[2]];
    var up = Math.abs(direction[2]) < 0.999 ? [0.0, 0.0, 1.0] : [0.0, 1.0, 0.0];
    final along = up[0] * direction[0] + up[1] * direction[1] + up[2] * direction[2];
    up = [for (axis in 0...3) up[axis] - direction[axis] * along];
    final size = Math.sqrt(up[0] * up[0] + up[1] * up[1] + up[2] * up[2]);
    return {
      id: spec.id,
      direction: direction,
      up: [for (value in up) value / size],
      showHiddenLines: false,
      section: DrawingSectionSpec(origin, direction, false)
    };
  }

  /** Place a linear dimension between two paper-mm points, auto-scaled into model mm. */
  public function addLinearDimension(x1:Float, y1:Float, x2:Float, y2:Float, offsetMm:Float = 8.0,
      ?customLabel:String):String {
    pushUndo();
    final id = "dim_" + (nextAnnotationId++);
    final paperDist = Math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));
    final modelMm = cachedScaleFactor > 1e-6 ? paperDist / cachedScaleFactor : paperDist;
    final label = customLabel ?? (formatNum(modelMm) + " mm");
    dimensions.push(LinearDimSpec(id, x1, y1, x2, y2, offsetMm, label));
    invalidateSheet();
    return id;
  }

  public function clearAnnotations():Void {
    if (balloons.length == 0 && gdtFrames.length == 0 && surfaceFinishes.length == 0
      && datums.length == 0 && dimensions.length == 0 && assocDimensions.length == 0
      && diameterDims.length == 0 && sectionViews.length == 0 && detailViews.length == 0) {
      return;
    }
    pushUndo();
    selectedAnnotation = null;
    cancelAnnotationDrag();
    balloons.truncate(0);
    gdtFrames.truncate(0);
    surfaceFinishes.truncate(0);
    datums.truncate(0);
    dimensions.truncate(0);
    assocDimensions.truncate(0);
    diameterDims.truncate(0);
    sectionViews.truncate(0);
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

  function annotationTool():SheetAnnotationTool return switch activeTool {
    case Select: SheetAnnotationTool.Select;
    case LinearDimension: SheetAnnotationTool.SnappedDim;
    case DetailView: SheetAnnotationTool.Detail;
    case Diameter: SheetAnnotationTool.Diameter;
    case Balloon: SheetAnnotationTool.Balloon;
    case Gdt | SurfaceFinish | Datum: SheetAnnotationTool.Gdt;
  };

  /** Resolve a live snap reticle for the active placement tool at paper coordinate `(paperX, paperY)`. */
  public function resolveSnapReticle(paperX:Float, paperY:Float):Null<PaperSnapReticle> {
    return SheetToolController.resolveReticle(cachedSheet ?? lastComposedSheet, lastSnapTargets, annotationTool(),
      paperX, paperY, pendingDimStart);
  }

  /**
   * Compose a complete multi-sheet drawing pack:
   * - Sheet 1: main drawing (assembly multi-view + optional exploded Iso + BOM, or single part).
   * - Sheets 2..N (for `.assembly.hxon` assemblies): individual detail sheets for each unique component.
   */
  public function composePack(scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource):Result<Array<Sheet>, String> {
    final mainSheet = try compose(scene, blueprint);
    final pages:Array<Sheet> = [mainSheet];

    if (blueprint != null && !blueprint.closed) {
      var pageIndex = 1;
      for (detail in blueprint.extractDetailPartSources()) {
        pageIndex++;
        final partSheetNum = sheetNumber + '-P$pageIndex';
        final extracted = CadExportHelpers.shapeToSceneArtifactPart(detail.componentId, detail.label, detail.shape);
        final partCircles = BlueprintAssemblyExport.extractAnalyticalCircles(detail.shape);
        final specs = DrawingProjection.standardViewSpecs(extracted.boundsCenter, {
          includeFront: true,
          includeTop: true,
          includeRight: true,
          includeIso: true,
          includeSection: false,
          sectionAxis: 1,
          showHiddenLines: showHiddenLines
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
          format:,
          portrait:,
          details: SheetDetails(drawnBy, checkedBy, "Issued"),
          revision: DrawingRevision(revisionCode, "Current", 'Part sheet for ${detail.componentId}'),
          bomTitle: "PART INFO",
          bomRows: [DrawingBomRow("1", detail.componentId, detail.label, "1", "")],
          showDimensions:,
          showCenterlines:,
          showCallouts:);
        if (DrawingSvgExporter.toSheet(partViews, opts) is Ok(partSheet)) pages.push(partSheet);
      }
    }
    return Ok(pages);
  }

  /** Export a full multi-sheet engineering drawing pack to a single multi-page PDF/A-2b file. */
  public function exportPackPdf(scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource,
      path:String):Result<Void, String> {
    final pages = try composePack(scene, blueprint);
    return SheetPdf.write(pages, path);
  }

  /** Cycle standard ISO 1101 GD&T geometric characteristic symbols. */
  public function cycleGdtSymbol():Void {
    final opts = ["⌖", "⊥", "∥", "⏥", "○", "◎", "⌭", "↗"];
    final idx = opts.indexOf(gdtSymbol);
    gdtSymbol = opts[(idx + 1) % opts.length];
    revision++;
  }

  /** Cycle ISO 1101 material condition modifiers (`""`, `Ⓜ`, `Ⓛ`, `Ⓢ`). */
  public function cycleGdtModifier():Void {
    final opts = ["", "Ⓜ", "Ⓛ", "Ⓢ"];
    final idx = opts.indexOf(gdtModifier);
    gdtModifier = opts[(idx + 1) % opts.length];
    revision++;
  }

  /** Cycle ISO 1302 surface finish processes (`machined`, `cast`, `any`). */
  public function cycleSurfaceFinishProcess():Void {
    final opts = ["machined", "cast", "any"];
    final idx = opts.indexOf(surfaceFinishProcess);
    surfaceFinishProcess = opts[(idx + 1) % opts.length];
    revision++;
  }

  /** Cycle common ISO 1302 surface roughness values. */
  public function cycleSurfaceFinishRa():Void {
    final opts = ["Ra 0.8", "Ra 1.6", "Ra 3.2", "Ra 6.3", "Ra 12.5"];
    final idx = opts.indexOf(surfaceFinishRa);
    surfaceFinishRa = opts[(idx + 1) % opts.length];
    revision++;
  }

  /** Cycle datum feature letter (`A`..`D`). */
  public function cycleDatumLabel():Void {
    final opts = ["A", "B", "C", "D"];
    final idx = opts.indexOf(datumLabel);
    datumLabel = opts[(idx + 1) % opts.length];
    revision++;
  }

  /** True when an interactive annotation drag is currently in progress. */
  public function isDraggingAnnotation():Bool return draggingAnnotation != null;

  /** Hit-test draggable annotations (balloons, GD&T frames, surface finish, datums, dimensions) in paper mm. */
  public function hitTestAnnotation(paperX:Float, paperY:Float,
      toleranceMm:Float = 5.0):Null<DraggableAnnotationRef> {
    for (i in 0...balloons.length) {
      final b = balloons[balloons.length - 1 - i];
      final dx = paperX - b.x;
      final dy = paperY - b.y;
      if (dx * dx + dy * dy <= (3.6 + toleranceMm * 0.5) * (3.6 + toleranceMm * 0.5)) {
        return Balloon(b.id);
      }
    }
    for (i in 0...datums.length) {
      final d = datums[datums.length - 1 - i];
      if (Math.abs(paperX - d.x) <= 2.8 + toleranceMm * 0.5
        && Math.abs(paperY - d.y) <= 2.8 + toleranceMm * 0.5) {
        return Datum(d.id);
      }
    }
    for (i in 0...gdtFrames.length) {
      final g = gdtFrames[gdtFrames.length - 1 - i];
      final frameW = Math.max(24.0, (g.tolerance.codePointCount() + 4) * 2.5 + 14.0);
      if (paperX >= g.x - 1.5 && paperX <= g.x + frameW && paperY >= g.y - 1.5 && paperY <= g.y + 7.5) {
        return Gdt(g.id);
      }
    }
    for (i in 0...surfaceFinishes.length) {
      final sf = surfaceFinishes[surfaceFinishes.length - 1 - i];
      if (paperX >= sf.x - 3.0 && paperX <= sf.x + 14.0 && paperY >= sf.y - 9.0 && paperY <= sf.y + 2.0) {
        return SurfaceFinish(sf.id);
      }
    }
    for (i in 0...dimensions.length) {
      final d = dimensions[dimensions.length - 1 - i];
      final pt = linearDimMidpoint(d.x1, d.y1, d.x2, d.y2, d.offsetMm);
      if (pt != null) {
        final dx = paperX - pt.x;
        final dy = paperY - pt.y;
        if (dx * dx + dy * dy <= toleranceMm * toleranceMm + 16.0) return Dim(d.id);
      }
    }
    final sheet = cachedSheet ?? lastComposedSheet;
    if (sheet != null) {
      for (i in 0...assocDimensions.length) {
        final ad = assocDimensions[assocDimensions.length - 1 - i];
        final vp = sheet.viewportById(ad.viewId);
        if (vp == null) continue;
        final p1 = vp.modelToPaper(ad.x1Model, ad.y1Model);
        final p2 = vp.modelToPaper(ad.x2Model, ad.y2Model);
        if (p1 == null || p2 == null) continue;
        final pt = linearDimMidpoint(p1.x, p1.y, p2.x, p2.y, ad.offsetMm);
        if (pt != null) {
          final dx = paperX - pt.x;
          final dy = paperY - pt.y;
          if (dx * dx + dy * dy <= toleranceMm * toleranceMm + 16.0) return AssocDim(ad.id);
        }
      }
      for (i in 0...diameterDims.length) {
        final dd = diameterDims[diameterDims.length - 1 - i];
        final vp = sheet.viewportById(dd.viewId);
        final tr = vp?.transform;
        if (vp == null || tr == null) continue;
        final center = vp.modelToPaper(dd.cxModel, dd.cyModel);
        if (center == null) continue;
        final paperR = dd.radiusModel * tr.scaleFactor;
        final ang = Math.atan2(dd.leaderDy, dd.leaderDx);
        final endX = center.x + Math.cos(ang) * paperR + dd.leaderDx;
        final endY = center.y + Math.sin(ang) * paperR + dd.leaderDy;
        final landingX = endX + (dd.leaderDx >= 0.0 ? 6.0 : -6.0);
        if (Math.abs(paperX - landingX) <= 8.0 + toleranceMm && Math.abs(paperY - endY) <= 4.0 + toleranceMm) {
          return DiameterDim(dd.id);
        }
      }
    }
    return null;
  }

  /** Begin an interactive live drag on `ref` starting at `(paperX, paperY)`. */
  public function beginAnnotationDrag(ref:DraggableAnnotationRef, paperX:Float, paperY:Float):Bool {
    final pos = readAnnotationOrigin(ref);
    if (pos == null) return false;
    draggingAnnotation = ref;
    selectedAnnotation = ref;
    dragStartSnapshot = toHxon();
    dragStartPaperX = paperX;
    dragStartPaperY = paperY;
    dragOrigPosX = pos.x;
    dragOrigPosY = pos.y;
    dragOrigOffsetMm = pos.offsetMm;
    return true;
  }

  /** Update an in-progress live annotation drag with optional grid snapping (paper mm). */
  public function updateAnnotationDrag(paperX:Float, paperY:Float, snapGridMm:Float = 1.0):Bool {
    final ref = draggingAnnotation;
    if (ref == null) return false;
    final dx = paperX - dragStartPaperX;
    final dy = paperY - dragStartPaperY;
    final applied = applyAnnotationPosition(ref, dragOrigPosX + dx, dragOrigPosY + dy, dx, dy,
      dragOrigOffsetMm, snapGridMm);
    if (applied) invalidateSheet();
    return applied;
  }

  /** Commit an active annotation drag as a single undoable step (ignoring sub-0.2 mm jitter). */
  public function commitAnnotationDrag():Bool {
    final ref = draggingAnnotation;
    final snap = dragStartSnapshot;
    draggingAnnotation = null;
    dragStartSnapshot = null;
    if (ref == null || snap == null) return false;
    final after = toHxon();
    if (after == snap) return false;
    undoStack.push(snap);
    if (undoStack.length > MAX_HISTORY) undoStack.shift();
    redoStack.truncate(0);
    revision++;
    return true;
  }

  /** Cancel an active annotation drag and restore its pre-drag coordinates cleanly. */
  public function cancelAnnotationDrag():Void {
    final snap = dragStartSnapshot;
    draggingAnnotation = null;
    dragStartSnapshot = null;
    if (snap != null) {
      _ = applyHxonSnapshot(snap);
    }
  }

  /** Programmatically move a draggable annotation by `(dxMm, dyMm)` paper mm (undoable, optional grid snap). */
  public function moveAnnotation(ref:DraggableAnnotationRef, dxMm:Float, dyMm:Float,
      snapGridMm:Float = 0.0):Bool {
    if (!Math.isFinite(dxMm) || !Math.isFinite(dyMm)) return false;
    final pos = readAnnotationOrigin(ref);
    if (pos == null) return false;
    pushUndo();
    final applied = applyAnnotationPosition(ref, pos.x + dxMm, pos.y + dyMm, dxMm, dyMm,
      pos.offsetMm, snapGridMm);
    if (!applied) {
      undoStack.pop();
      return false;
    }
    invalidateSheet();
    return true;
  }

  function readAnnotationOrigin(ref:DraggableAnnotationRef):Null<{x:Float, y:Float, offsetMm:Float}> {
    return switch ref {
      case Balloon(id):
        final b = balloons.find(item -> item.id == id);
        b == null ? null : {x: b.x, y: b.y, offsetMm: 0.0};
      case Gdt(id):
        final g = gdtFrames.find(item -> item.id == id);
        g == null ? null : {x: g.x, y: g.y, offsetMm: 0.0};
      case SurfaceFinish(id):
        final sf = surfaceFinishes.find(item -> item.id == id);
        sf == null ? null : {x: sf.x, y: sf.y, offsetMm: 0.0};
      case Datum(id):
        final d = datums.find(item -> item.id == id);
        d == null ? null : {x: d.x, y: d.y, offsetMm: 0.0};
      case Dim(id):
        final d = dimensions.find(item -> item.id == id);
        d == null ? null : {x: d.x1, y: d.y1, offsetMm: d.offsetMm};
      case AssocDim(id):
        final ad = assocDimensions.find(item -> item.id == id);
        ad == null ? null : {x: ad.x1Model, y: ad.y1Model, offsetMm: ad.offsetMm};
      case DiameterDim(id):
        final dd = diameterDims.find(item -> item.id == id);
        dd == null ? null : {x: dd.leaderDx, y: dd.leaderDy, offsetMm: 0.0};
    };
  }

  function applyAnnotationPosition(ref:DraggableAnnotationRef, targetX:Float, targetY:Float,
      dx:Float, dy:Float, origOffsetMm:Float, snapGridMm:Float):Bool {
    function snapVal(v:Float):Float {
      return snapGridMm > 1e-4 ? Math.fround(v / snapGridMm) * snapGridMm : v;
    }
    final sheet = cachedSheet ?? lastComposedSheet;
    final maxW = sheet != null ? sheet.width - 10.0 : 410.0;
    final maxH = sheet != null ? sheet.height - 32.0 : 265.0;
    final clampedX = Math.max(10.0, Math.min(maxW, snapVal(targetX)));
    final clampedY = Math.max(10.0, Math.min(maxH, snapVal(targetY)));

    return switch ref {
      case Balloon(id):
        for (i in 0...balloons.length) {
          final b = balloons[i];
          if (b.id != id) continue;
          balloons[i] = BalloonSpec(b.id, b.itemNumber, clampedX, clampedY, b.targetX, b.targetY);
          return true;
        }
        false;
      case Gdt(id):
        for (i in 0...gdtFrames.length) {
          final g = gdtFrames[i];
          if (g.id != id) continue;
          gdtFrames[i] = GdtSpec(g.id, g.symbol, g.tolerance, g.datumA, g.datumB, clampedX, clampedY,
            g.targetX, g.targetY, g.datumC, g.modifier);
          return true;
        }
        false;
      case SurfaceFinish(id):
        for (i in 0...surfaceFinishes.length) {
          final sf = surfaceFinishes[i];
          if (sf.id != id) continue;
          surfaceFinishes[i] = SurfaceFinishSpec(sf.id, sf.ra, sf.process, clampedX, clampedY,
            sf.targetX, sf.targetY);
          return true;
        }
        false;
      case Datum(id):
        for (i in 0...datums.length) {
          final d = datums[i];
          if (d.id != id) continue;
          datums[i] = DatumSpec(d.id, d.label, clampedX, clampedY, d.targetX, d.targetY);
          return true;
        }
        false;
      case Dim(id):
        for (i in 0...dimensions.length) {
          final d = dimensions[i];
          if (d.id != id) continue;
          final sdx = d.x2 - d.x1;
          final sdy = d.y2 - d.y1;
          final len = Math.sqrt(sdx * sdx + sdy * sdy);
          if (len < 1e-4) return false;
          final nx = -sdy / len;
          final ny = sdx / len;
          final newOff = snapVal(origOffsetMm + dx * nx + dy * ny);
          dimensions[i] = LinearDimSpec(d.id, d.x1, d.y1, d.x2, d.y2, newOff, d.label);
          return true;
        }
        false;
      case AssocDim(id):
        for (i in 0...assocDimensions.length) {
          final ad = assocDimensions[i];
          if (ad.id != id) continue;
          final vp = sheet?.viewportById(ad.viewId);
          final p1 = vp?.modelToPaper(ad.x1Model, ad.y1Model);
          final p2 = vp?.modelToPaper(ad.x2Model, ad.y2Model);
          if (p1 == null || p2 == null) return false;
          final sdx = p2.x - p1.x;
          final sdy = p2.y - p1.y;
          final len = Math.sqrt(sdx * sdx + sdy * sdy);
          if (len < 1e-4) return false;
          final nx = -sdy / len;
          final ny = sdx / len;
          final newOff = snapVal(origOffsetMm + dx * nx + dy * ny);
          assocDimensions[i] = AssocDimSpec(ad.id, ad.viewId, ad.x1Model, ad.y1Model, ad.x2Model, ad.y2Model,
            newOff);
          return true;
        }
        false;
      case DiameterDim(id):
        for (i in 0...diameterDims.length) {
          final dd = diameterDims[i];
          if (dd.id != id) continue;
          diameterDims[i] = DiameterDimSpec(dd.id, dd.viewId, dd.cxModel, dd.cyModel, dd.radiusModel,
            dd.isDiameter, snapVal(targetX), snapVal(targetY));
          return true;
        }
        false;
    };
  }

  static function linearDimMidpoint(x1:Float, y1:Float, x2:Float, y2:Float,
      offsetMm:Float):Null<{x:Float, y:Float}> {
    final dx = x2 - x1;
    final dy = y2 - y1;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4) return null;
    final nx = -dy / len;
    final ny = dx / len;
    return {
      x: (x1 + x2) * 0.5 + nx * offsetMm,
      y: (y1 + y2) * 0.5 + ny * offsetMm - 2.0
    };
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
  public function findSnapAt(paperX:Float, paperY:Float, maxPaperRadiusMm:Float = 6.0):Null<SheetSnapTarget> {
    return SheetSnap.nearest(lastSnapTargets, paperX, paperY, maxPaperRadiusMm);
  }

  /** All snap targets extracted on the most recently composed sheet. */
  public function snapTargets():Array<SheetSnapTarget> return lastSnapTargets;

  /**
   * Place a linear dimension snapping endpoints to projected view vertices/midpoints when near;
   * creates an associative model-space `AssocDimSpec` if both points land in the same view,
   * otherwise falls back to a paper-space `LinearDimSpec`.
   */
  public function addSnappedLinearDimension(x1Paper:Float, y1Paper:Float, x2Paper:Float, y2Paper:Float,
      offsetMm:Float = 8.0):String {
    return switch SheetToolController.resolveSnappedDim(cachedSheet ?? lastComposedSheet, lastSnapTargets, x1Paper,
      y1Paper, x2Paper, y2Paper, offsetMm) {
        case Assoc(viewId, x1Model, y1Model, x2Model, y2Model, off):
          pushUndo();
          final id = "adim_" + (nextAnnotationId++);
          assocDimensions.push(AssocDimSpec(id, viewId, x1Model, y1Model, x2Model, y2Model, off));
          invalidateSheet();
          id;
        case Paper(sx1, sy1, sx2, sy2, off):
          addLinearDimension(sx1, sy1, sx2, sy2, off);
      };
  }

  /**
   * Snap to the nearest detected circular bore/boss at `(paperX, paperY)` and attach an
   * associative `Ø` diameter (or `R` radius) callout.
   */
  public function addDiameterCalloutAt(paperX:Float, paperY:Float, isDiameter:Bool = true):Null<String> {
    final hit = SheetSnap.nearestCircle(lastSnapTargets, paperX, paperY, 10.0);
    if (hit == null || hit.radiusModel <= 0.1) return null;
    pushUndo();
    final id = "ddim_" + (nextAnnotationId++);
    diameterDims.push(DiameterDimSpec(id, hit.viewId, hit.modelX, hit.modelY, hit.radiusModel, isDiameter, 14.0,
      -10.0));
    invalidateSheet();
    return id;
  }

  /**
   * Add a magnified circular Detail View (`Detail B`, `Detail C`, …) centered on `(paperX, paperY)`
   * inside whichever orthographic view was clicked.
   */
  public function addDetailViewAt(paperX:Float, paperY:Float, radiusModelMm:Float = 14.0,
      magnification:Float = 2.5):Null<String> {
    final target = SheetToolController.resolveDetailTarget(cachedSheet ?? lastComposedSheet, lastSnapTargets, paperX,
      paperY);
    if (target == null) return null;
    pushUndo();
    final letterCode = "B".code + (detailViews.length % 24);
    final label = String.fromCharCode(letterCode);
    final id = "Detail " + label;
    detailViews.push(DetailCalloutSpec(id, label, target.viewId, target.cxModel, target.cyModel, radiusModelMm,
      magnification));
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
    lastComposedSheet = null;
    lastBlueprintSession = null;
    lastDrawingRevision = -1;
    lastBomRows = [];
    projectedViewCache.clear();
    invalidateSheet();
  }

  /** Cancel any in-flight off-thread projection work and release cached drawing data. */
  public function dispose():Void {
    invalidate();
  }

  /** Effective model-to-paper scale factor used on the last composed sheet. */
  public function effectiveScaleFactor():Float return cachedScaleFactor;

  /** BOM parts-list rows included on the most recently composed sheet. */
  public function currentBomRows():Array<DrawingBomRow> return lastBomRows.copy();

  /** Whether this session already holds a composed sheet for `blueprint`'s current committed `drawingRevision`. */
  public function isBlueprintUpToDate(blueprint:Null<DrawingAssemblySource>):Bool {
    if (blueprint == null || blueprint.closed) return lastBlueprintSession == null;
    return lastBlueprintSession == blueprint && lastDrawingRevision == blueprint.drawingRevision && cachedSheet != null;
  }

  /** Clear stale blueprint drawing state when switching away from or closing an ADR-006 assembly. */
  public function clearIfBlueprintInactive(blueprint:Null<DrawingAssemblySource>):Void {
    if (lastBlueprintSession == null) return;
    if (blueprint == null || blueprint.closed || blueprint != lastBlueprintSession) invalidate();
  }

  /**
   * Visibility-gated live dock sync:
   * - When `visible` is false, performs 0 extraction and 0 HLR projection work (while still clearing
   *   stale state if the previous ADR-006 assembly was closed or switched away).
   * - When `visible` is true and an ADR-006 assembly is mid-drag (`fastPreviewActive`), returns the
   *   cached committed sheet immediately with 0 HLR work until the edit commits.
   * - Otherwise delegates to `composeOrSchedule` for the current committed revision.
   */
  public function syncForDock(visible:Bool, scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource,
      ?scheduler:Scheduler, escaping ?onReady:() -> Void):Null<Result<Sheet, String>> {
    if (!visible) {
      clearIfBlueprintInactive(blueprint);
      return null;
    }
    final activeBp = reconcileBlueprintSession(blueprint);
    if (activeBp != null && activeBp.fastPreviewActive && lastBlueprintSession == activeBp
      && lastDrawingRevision == activeBp.drawingRevision) {
      final existing = cachedSheet ?? lastComposedSheet;
      if (existing != null) return Ok(existing);
    }
    return composeOrSchedule(scene, activeBp, scheduler, onReady);
  }

  /** Explicitly refresh and synchronously compose the sheet for the active source revision. */
  public function refresh(scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource):Result<Sheet, String> {
    final activeBp = reconcileBlueprintSession(blueprint);
    cachedSourceKey = "";
    cachedSource = null;
    projectedViewCache.clear();
    cachedKey = "";
    cachedSheet = null;
    return compose(scene, activeBp);
  }

  /**
   * Synchronous compose: uses cached source + cached view projections, computing any missing
   * projections immediately. Ideal for headless export and unit tests.
   */
  public function compose(scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource):Result<Sheet, String> {
    final activeBp = reconcileBlueprintSession(blueprint);
    final source = switch resolveSource(scene, activeBp) {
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
        final proj = DrawingProjection.project(source.part, source.metresPerUnit, spec, source.analyticalCircles,
          source.features);
        projectedViewCache.set(vKey, proj);
        views.push(proj);
      } catch (failure:Exception) {
        lastError = failure.message;
        return Err(failure.message);
      }
    }
    return finalizeSheet(source, views, key, activeBp);
  }

  /**
   * Non-blocking UI compose: returns immediately when cached, or schedules missing BVH
   * projections off-thread via `LatestWinsAsyncWorker` while returning the previous sheet
   * (if available) and invoking `onReady` on `scheduler` once projections finish.
   */
  public function composeOrSchedule(scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource,
      scheduler:Null<Scheduler>, escaping ?onReady:() -> Void):Result<Sheet, String> {
    final activeBp = reconcileBlueprintSession(blueprint);
    if (scheduler == null) return compose(scene, activeBp);
    final source = switch resolveSource(scene, activeBp) {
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
      return finalizeSheet(source, readyViews, key, activeBp);
    }

    // Dispatch only the uncached views off-thread using latest-wins coalescing.
    projecting = true;
    final snapPart = source.part;
    final snapCircles = source.analyticalCircles;
    final snapFeatures = source.features;
    final snapScale = source.metresPerUnit;
    final snapSourceKey = source.key;
    projectionWorker.submit(scheduler, () -> {
      final outcomes:Array<AsyncProjectionOutcome> = [];
      for (item in missing) {
        try {
          final proj = DrawingProjection.project(snapPart, snapScale, item.spec, snapCircles, snapFeatures);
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
  public function renderSvg(scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource):Result<String, String> {
    final sheet = try compose(scene, blueprint);
    return SheetSvg.render(sheet);
  }

  /** Render the current engineering drawing sheet to PDF/A-2b bytes. */
  public function renderPdf(scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource):Result<Bytes, String> {
    final sheet = try compose(scene, blueprint);
    return SheetPdf.render([sheet], sheetNumber);
  }

  /** Render the current engineering drawing sheet to R12 ASCII DXF text via `SheetDxf`. */
  public function renderDxf(scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource):Result<String, String> {
    final sheet = try compose(scene, blueprint);
    return SheetDxf.render(sheet);
  }

  /** Write the current engineering drawing sheet directly to `.pdf`, `.svg`, or `.dxf`. */
  public function exportFile(scene:DrawingSceneSource, ?blueprint:DrawingAssemblySource,
      path:String):Result<Void, String> {
    final sheet = try compose(scene, blueprint);
    return writeSheetToFile(sheet, path);
  }

  /** Serialize and write an already-composed `drawingkit.Sheet` to `.pdf`, `.svg`, or `.dxf` (safe off-thread). */
  public static function writeSheetToFile(sheet:Sheet, path:String):Result<Void, String> {
    return DrawingSvgExporter.writeFile(sheet, path);
  }

  function reconcileBlueprintSession(blueprint:Null<DrawingAssemblySource>):Null<DrawingAssemblySource> {
    final active = (blueprint != null && !blueprint.closed) ? blueprint : null;
    if (lastBlueprintSession != null && lastBlueprintSession != active) {
      projectionWorker.cancel();
      projecting = false;
      cachedSourceKey = "";
      cachedSource = null;
      lastComposedSheet = null;
      cachedKey = "";
      cachedSheet = null;
      lastBomRows = [];
      projectedViewCache.clear();
      lastBlueprintSession = null;
      lastDrawingRevision = -1;
    }
    return active;
  }

  function finalizeSheet(source:DrawingSourceSnapshot, views:Array<ProjectedDrawingView>,
      key:String, blueprint:Null<DrawingAssemblySource>):Result<Sheet, String> {
    final cut = cutOfSectionA();
    // An authored line already marks Section A-A, so the composer is not asked to add its own through the middle.
    final state = snapshotState(cut == null);
    final composed = switch MechanicalDrawingDocument.composeSheetWithFallback(state, views, source.boundsCenter,
      source.title, source.bomRows) {
        case Ok(res): res;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    cachedScaleFactor = composed.scale;
    sectionCutParentViewId = cut?.parentViewId ?? composed.sectionCutParentViewId;
    lastSnapTargets = composed.snapTargets;
    lastBomRows = source.bomRows.copy();
    lastError = "";
    cachedKey = key;
    cachedSheet = composed.sheet;
    lastComposedSheet = composed.sheet;
    if (blueprint != null && !blueprint.closed && source.blueprintDrawingRevision >= 0) {
      lastBlueprintSession = blueprint;
      lastDrawingRevision = source.blueprintDrawingRevision;
    }
    return Ok(composed.sheet);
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

  function snapshotState(centreCut:Bool = true):MechanicalDrawingState {
    final offsets:Array<{id:String, dx:Float, dy:Float}> = [];
    for (k => v in viewportOffsets) offsets.push({id: k, dx: v.dx, dy: v.dy});
    return {
      sheetNumber: sheetNumber,
      source: sourcePath,
      explodeFactor: explodeFactor,
      format: format,
      portrait: portrait,
      scaleFactor: scaleFactor,
      sectionAxis: sectionAxis,
      includeFront: includeFront,
      includeTop: includeTop,
      includeRight: includeRight,
      includeIso: includeIso,
      includeSection: includeSection && centreCut,
      showHiddenLines: showHiddenLines,
      showDimensions: showDimensions,
      showCenterlines: showCenterlines,
      showCallouts: showCallouts,
      showBom: showBom,
      showBalloons: showBalloons,
      drawnBy: drawnBy,
      checkedBy: checkedBy,
      revisionCode: revisionCode,
      viewportOffsets: offsets,
      balloons: balloons.copy(),
      gdtFrames: gdtFrames.copy(),
      surfaceFinishes: surfaceFinishes.copy(),
      datums: datums.copy(),
      dimensions: dimensions.copy(),
      assocDimensions: assocDimensions.copy(),
      diameterDims: diameterDims.copy(),
      sectionViews: sectionViews.copy(),
      detailViews: detailViews.copy()
    };
  }

  function applyState(s:MechanicalDrawingState):Void {
    sheetNumber = s.sheetNumber;
    sourcePath = s.source;
    explodeFactor = s.explodeFactor;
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
    showCenterlines = s.showCenterlines ?? true;
    showCallouts = s.showCallouts ?? true;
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
    surfaceFinishes.truncate(0);
    final sfList = s.surfaceFinishes;
    if (sfList != null) {
      for (sf in sfList) surfaceFinishes.push(sf);
    }
    datums.truncate(0);
    final dtList = s.datums;
    if (dtList != null) {
      for (dt in dtList) datums.push(dt);
    }
    dimensions.truncate(0);
    for (d in s.dimensions) dimensions.push(d);
    assocDimensions.truncate(0);
    for (ad in s.assocDimensions) assocDimensions.push(ad);
    diameterDims.truncate(0);
    for (dd in s.diameterDims) diameterDims.push(dd);
    sectionViews.truncate(0);
    final svList = s.sectionViews;
    if (svList != null) {
      for (sv in svList) sectionViews.push(sv);
    }
    detailViews.truncate(0);
    for (dv in s.detailViews) detailViews.push(dv);
    nextAnnotationId = Math.max(nextAnnotationId,
      balloons.length + gdtFrames.length + surfaceFinishes.length + datums.length + dimensions.length
      + assocDimensions.length + diameterDims.length + sectionViews.length + detailViews.length + 1).toInt();
  }

  function buildCacheKey(sourceKey:String):String {
    var offKey = "";
    for (k => v in viewportOffsets) offKey += '$k:${Math.fround(v.dx * 100.0)},${Math.fround(v.dy * 100.0)};';
    return '$sourceKey|$includeFront:$includeTop:$includeRight:$includeIso:$includeSection:$sectionAxis'
      + '|$showHiddenLines:$showDimensions:$showCenterlines:$showCallouts:$showBom:$showBalloons'
      + '|$format:$portrait:$scaleFactor:$sheetNumber:$drawnBy:$checkedBy:$revisionCode'
      + '|$offKey|b${balloons.length}:g${gdtFrames.length}:sf${surfaceFinishes.length}:dt${datums.length}'
      + ':d${dimensions.length}:ad${assocDimensions.length}:dd${diameterDims.length}'
      + ':sv${sectionViews.length}:dv${detailViews.length}:$revision';
  }

  function viewCacheKey(sourceKey:String, spec:DrawingViewSpec):String {
    final section = spec.section;
    final secKey = section == null ? "" : 'sec${section.origin.join(",")}:${section.normal.join(",")}';
    return '$sourceKey|${spec.id}|h:${spec.showHiddenLines == true}|$secKey';
  }

  function buildViewSpecs(center:Array<Float>):Array<DrawingViewSpec> {
    final specs = DrawingProjection.standardViewSpecs(center, {
      includeFront: includeFront,
      includeTop: includeTop,
      includeRight: includeRight,
      includeIso: includeIso,
      includeSection: includeSection,
      sectionAxis: sectionAxis,
      showHiddenLines: showHiddenLines
    });
    final cut = cutOfSectionA();
    return cut == null ? specs : [for (spec in specs) spec.section == null ? spec : followCut(spec, cut)];
  }

  /** Cheaply inspect the active source identity key before tessellating anything. */
  function currentSourceKey(scene:DrawingSceneSource, blueprint:Null<DrawingAssemblySource>):Null<String> {
    final partKey = scene.drawingPartKey();
    if (partKey != null) return partKey;
    if (blueprint != null && !blueprint.closed) {
      final asmKey = blueprint.drawingAssemblyKey();
      if (asmKey != null) return asmKey;
    }
    return scene.drawingSelectedCadKey();
  }

  /** Resolve or return the cached tessellated `DrawingSourceSnapshot` for the current part/assembly. */
  function resolveSource(scene:DrawingSceneSource,
      blueprint:Null<DrawingAssemblySource>):Result<DrawingSourceSnapshot, String> {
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
      final asmSource = try blueprint.extractMainDrawingSource();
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

  static function formatNum(v:Float):String {
    final r = v.roundTo(1);
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
