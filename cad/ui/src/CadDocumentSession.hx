package materia.cad.ui;

import CadKit;
import app.core.ui.SceneObjectModel;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.parametric.Document;
import materia.cad.parametric.EvaluationCancelled;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.scene.CadCollisionBounds;
import materia.cad.scene.CadPerformanceMetrics;
import materia.cad.scene.CadSceneGeometry;
import materia.cad.scene.CadSessionModel;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetFeature;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sketch.ConstrainedSketch;
import materia.scene.GeometryData;

/** Long-lived editor owner for one authored CadKit document and its published viewport result. */
class CadDocumentSession implements SceneObjectModel {
  public final document:Document;
  public private(set) var revision:Int = 0;
  public private(set) var diagnostics:Array<String> = [];
  public var selectedTopology:Null<TopologyFingerprint> = null;
  public private(set) var previewResult:Null<Shape> = null;
  /** Box proxy of the published body; null while the part has no solid (empty, or only a sketch profile). */
  public private(set) var collisionBounds:Null<CadCollisionBounds> = null;
  public private(set) var lastPublicationSeconds:Float = 0;

  var flatPatternOwner:Null<SheetFeature> = null;
  var flatPatternSnapshot:Null<FlatPattern> = null;

  /** One immutable developed snapshot per published revision and selected sheet feature. */
  public function sheetFlatPattern(feature:SheetFeature):FlatPattern {
    ensureOpen();
    if (feature.document != document) throw "The sheet feature belongs to another document";
    if (flatPatternOwner == feature && flatPatternSnapshot != null) return flatPatternSnapshot;
    final next = FlatPattern.of(feature.sheet());
    flatPatternOwner = feature;
    flatPatternSnapshot = next;
    return next;
  }

  public private(set) var sheetFlatView:Bool = false;

  /** View state only; rebuilding derives the current flat solid from the authored sheet. */
  public function setSheetFlatView(flat:Bool):Void {
    ensureOpen();
    if (sheetFlatView == flat) return;
    final output = document.outputFeatureOrNull() as? SheetFeature;
    if (output == null) throw "The document output is not a sheet";
    final previous = sheetFlatView;
    sheetFlatView = flat;
    try publishCurrent(beginEvaluation()) catch (error:Exception) {
      sheetFlatView = previous;
      throw error;
    }
  }

  var publishedShape:Null<Shape>;
  var publishedGeometry:Null<GeometryData>;
  var closed:Bool = false;
  var evaluationGeneration:Int = 0;
  var previewGeneration:Int = 0;
  var pendingFineGeometry:Bool = false;
  var refinementFrameRequested:Bool = false;

  public function new(public final model:CadSessionModel) {
    if (model == null) throw "CAD document sessions require a model";
    document = model.getDocument();
    final output = document.displayedFeature();
    if (output != null && output.currentShape() != null) publishCurrent(beginEvaluation());
  }

  public function geometry():GeometryData {
    ensureOpen();
    return publishedGeometry ?? GeometryData();
  }

  /** Convex collision envelope of the published CAD result, in viewport metres
   * relative to its collision-bounds centre. Rebuilds derive it from the current
   * shape, rather than retaining geometry from an earlier document revision. */
  public function collisionHull():materia.spatial.ConvexHullVertices.CollisionHullResult {
    ensureOpen();
    final bounds = collisionBounds;
    if (bounds == null) throw "CAD collision bounds are unavailable";
    final source = copyPublishedShape();
    defer source.close();
    final mesh = source.tessellate(0.5, 0.75);
    final hull = materia.spatial.ConvexHullVertices.safeFromMesh(mesh.vertices, mesh.vertexCount, 0.5);
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final centre = [bounds.center.x, bounds.center.y, bounds.center.z];
    final vertices = [for (i in 0...hull.vertices.length) hull.vertices[i] * scale - centre[i % 3]];
    return {vertices: vertices, warning: hull.warning, errorRatio: hull.errorRatio};
  }

  /** Return an owning snapshot that remains valid across the next recompute. */
  public function copyPublishedShape():Shape {
    ensureOpen();
    if (publishedShape == null) throw "CAD document has no published shape";
    return publishedShape.cloneShape();
  }

  public function encode():String {
    ensureOpen();
    return model.encode();
  }

  /** Open an isolated editable draft for a constrained-sketch feature. */
  public function beginSketchEdit(featureIndex:Int, ?draft:ConstrainedSketch):CadSketchEditSession {
    ensureOpen();
    final candidate = document.featureAt(featureIndex);
    if (!(candidate is ConstrainedSketchFeature)) throw "selected CAD feature is not a constrained sketch";
    return CadSketchEditSession(this, candidate, draft);
  }

  /** Start an unattached sketch draft; no feature exists until a valid profile is applied. */
  public function beginNewSketchEdit(?plane:Plane, units:String = "mm", ?draft:ConstrainedSketch):CadSketchEditSession {
    ensureOpen();
    return CadSketchEditSession(this, null, draft ?? ConstrainedSketch(plane, units));
  }

  public function performanceMetrics():CadPerformanceMetrics {
    ensureOpen();
    final nativeResources = CadKit.resourceCountsGetChecked();
    return {
      revision: revision,
      recomputeAttempts: document.recomputeAttemptCount,
      recomputeSeconds: document.lastRecomputeSeconds,
      evaluatedFeatures: document.lastRecomputeFeatureCount,
      sketchSolveSeconds: document.lastSketchSolveSeconds,
      sketchSolveCount: document.lastSketchSolveCount,
      sketchProfileSeconds: document.lastSketchProfileSeconds,
      tessellationSeconds: model.tessellationSeconds(),
      geometryConversionSeconds: model.geometryConversionSeconds(),
      publicationSeconds: lastPublicationSeconds,
      nativeShapeHandles: nativeResources.get_shapeCount(),
      nativeMeshHandles: nativeResources.get_meshCount(),
      nativeOperationHandles: nativeResources.get_operationCount()
    };
  }

  /** Run an authored edit, stage its render result, then clear CadKit-local history. */
  public function perform(edit:(CadDocumentSession) -> Void):Void {
    ensureOpen();
    final ticket = beginEvaluation();
    final previousCancellationCheck = document.evaluationCancellationCheck;
    document.evaluationCancellationCheck = () -> {
      final previous = previousCancellationCheck;
      return !isEvaluationCurrent(ticket) || (previous != null && previous());
    };
    var authored = false;
    try {
      edit(this);
      authored = true;
      ensureEvaluationCurrent(ticket);
      final output = document.displayedFeature();
      if (output == null || output.currentShape() == null) publishEmpty(ticket);
      else publishCurrent(ticket);
      document.evaluationCancellationCheck = previousCancellationCheck;
      document.clearHistory();
      diagnostics = [];
    } catch (error:Exception) {
      document.evaluationCancellationCheck = previousCancellationCheck;
      diagnostics = ['$error'];
      if (authored && document.undo()) {
        try {
          document.recompute();
          document.clearHistory();
        } catch (_:Exception) {
          // `error` is what is reported; the document stays as the undo left it.
        }
      }
      throw error;
    }
  }

  /**
   * Show the history after feature `index` (-1 for all of it) and publish that shape. The marker is view state, so it
   * is not an authored edit: nothing enters history, and a failure restores the previous marker.
   */
  public function rollTo(index:Int):Void {
    ensureOpen();
    final previous = document.rollbackIndex;
    final ticket = beginEvaluation();
    try {
      document.rollTo(index);
      document.recompute();
      ensureEvaluationCurrent(ticket);
      final shown = document.displayedFeature();
      if (shown == null || shown.currentShape() == null) publishEmpty(ticket);
      else publishCurrent(ticket);
      diagnostics = [];
    } catch (error:Exception) {
      diagnostics = ['$error'];
      document.rollTo(previous);
      try document.recompute() catch (_:Exception) {
        // `error` is what is reported; the timeline is back where it was.
      }
      throw error;
    }
  }

  /** Start a newer authored evaluation and return its cancellation ticket. */
  public function beginEvaluation():Int {
    ensureOpen();
    evaluationGeneration++;
    return evaluationGeneration;
  }

  /** Supersede any in-flight evaluation without touching the last published result. */
  public function cancelPendingEvaluation():Void {
    if (!closed) evaluationGeneration++;
  }

  public function isEvaluationCurrent(ticket:Int):Bool return !closed && ticket == evaluationGeneration;

  /** Start a preview generation. Older preview tickets can no longer publish. */
  public function beginPreview():Int {
    ensureOpen();
    previewGeneration++;
    return previewGeneration;
  }

  /** Retain and publish a preview only while its generation is still current. */
  public function publishPreview(ticket:Int, shape:Shape):Bool {
    ensureOpen();
    if (ticket != previewGeneration) return false;
    final candidate = shape.cloneShape();
    if (ticket != previewGeneration || closed) {
      candidate.close();
      return false;
    }
    previewResult?.close();
    previewResult = candidate;
    return true;
  }

  public function setPreview(shape:Null<Shape>):Void {
    ensureOpen();
    if (shape == null) {
      cancelPreview();
      return;
    }
    final ticket = beginPreview();
    publishPreview(ticket, shape);
  }

  public function cancelPreview(?ticket:Int):Void {
    if (ticket != null && ticket != previewGeneration) return;
    previewGeneration++;
    if (previewResult != null) {
      previewResult.close();
      previewResult = null;
    }
  }

  function publishCurrent(ticket:Int):Void {
    final publicationStarted = std.time.Clock.unixTime();
    var nextShape:Null<Shape> = null;
    var nextGeometry:Null<GeometryData> = null;
    var nextCollisionBounds:Null<CadCollisionBounds> = null;
    try {
      ensureEvaluationCurrent(ticket);
      final source = document.displayedShape();
      final sheetOutput = document.outputFeatureOrNull() as? SheetFeature;
      var candidate:Shape;
      if (sheetFlatView && sheetOutput != null) {
        final graph = sheetOutput.sheet();
        candidate = SheetSolid.build(graph, graph.flat());
      } else {
        candidate = source.cloneShape();
      }
      nextShape = candidate;
      nextGeometry = model.geometryFor(candidate, true);
      // Only a body with volume collides: a part showing just a sketch profile (a flat face) has no proxy.
      final solid = candidate.subshapeCount(CadKit.ShapeKind.Solid) > 0;
      if (solid) nextCollisionBounds = model.collisionBoundsFor(candidate);
      ensureEvaluationCurrent(ticket);
    } catch (error:Exception) {
      lastPublicationSeconds = std.time.Clock.unixTime() - publicationStarted;
      nextShape?.close();
      throw error;
    }

    if (nextGeometry == null) throw "CAD publication produced no geometry";
    final priorShape = publishedShape;
    publishedShape = nextShape;
    publishedGeometry = nextGeometry;
    collisionBounds = nextCollisionBounds;
    pendingFineGeometry = true;
    refinementFrameRequested = false;
    flatPatternOwner = null;
    flatPatternSnapshot = null;
    revision++;
    lastPublicationSeconds = std.time.Clock.unixTime() - publicationStarted;
    priorShape?.close();
  }

  function publishEmpty(ticket:Int):Void {
    final publicationStarted = std.time.Clock.unixTime();
    ensureEvaluationCurrent(ticket);
    final priorShape = publishedShape;
    publishedShape = null;
    publishedGeometry = null;
    collisionBounds = null;
    pendingFineGeometry = false;
    refinementFrameRequested = false;
    flatPatternOwner = null;
    flatPatternSnapshot = null;
    revision++;
    lastPublicationSeconds = std.time.Clock.unixTime() - publicationStarted;
    priorShape?.close();
  }

  public function needsGeometryRefinement():Bool return !closed && pendingFineGeometry && publishedShape != null;

  /** Defer refinement once so the just-published preview can be rendered. */
  public function requestRefinementFrame():Bool {
    if (!needsGeometryRefinement() || refinementFrameRequested) return false;
    refinementFrameRequested = true;
    return true;
  }

  /** Replace the coarse viewport mesh for the same published shape revision. */
  public function refinePublishedGeometry():Bool {
    if (!needsGeometryRefinement() || !refinementFrameRequested) return false;
    final source = publishedShape;
    if (source == null) return false;
    final nextGeometry = model.geometryFor(source, false);
    if (closed || !pendingFineGeometry) return false;
    publishedGeometry = nextGeometry;
    pendingFineGeometry = false;
    refinementFrameRequested = false;
    revision++;
    return true;
  }

  function ensureEvaluationCurrent(ticket:Int):Void {
    if (!isEvaluationCurrent(ticket)) throw EvaluationCancelled();
  }

  function ensureOpen():Void {
    if (closed) throw "CAD document session is closed";
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    cancelPreview();
    publishedShape?.close();
    publishedShape = null;
    publishedGeometry = null;
    collisionBounds = null;
    pendingFineGeometry = false;
    refinementFrameRequested = false;
    selectedTopology = null;
    model.close();
  }
}
