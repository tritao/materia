package app;

import CadKit;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.parametric.Document;
import cadkit.parametric.EvaluationCancelled;
import cadkit.parametric.TopologyFingerprint;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sheetmetal.FlatPattern;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetSolid;
import cadkit.sketch.ConstrainedSketch;
import nativekit.scene.GeometryData;

/** Long-lived editor owner for one authored CadKit document and its published viewport result. */
class CadDocumentSession {
  public final model:CadSessionModel;
  public final document:Document;
  public var revision(default, null):Int = 0;
  public var diagnostics(default, null):Array<String> = [];
  public var selectedTopology:Null<TopologyFingerprint> = null;
  public var previewResult(default, null):Null<Shape> = null;
  /** Box proxy of the published body; null while the part has no solid (empty, or only a sketch profile). */
  public var collisionBounds(default, null):Null<CadCollisionBounds> = null;
  public var lastPublicationSeconds(default, null):Float = 0;

  var flatPatternOwner:Null<SheetFeature> = null;
  var flatPatternSnapshot:Null<FlatPattern> = null;

  /** One immutable developed snapshot per published revision and selected sheet feature. */
  public function sheetFlatPattern(feature:SheetFeature):FlatPattern {
    ensureOpen();
    if (feature.document != document) throw "The sheet feature belongs to another document";
    if (flatPatternOwner == feature && flatPatternSnapshot != null) return flatPatternSnapshot;
    var next = FlatPattern.of(feature.sheet());
    flatPatternOwner = feature;
    flatPatternSnapshot = next;
    return next;
  }

  public var sheetFlatView(default, null):Bool = false;

  /** View state only; rebuilding derives the current flat solid from the authored sheet. */
  public function setSheetFlatView(flat:Bool):Void {
    ensureOpen();
    if (sheetFlatView == flat) return;
    var rawOutput = document.outputFeatureOrNull();
    var output:Null<SheetFeature> = (rawOutput is SheetFeature) ? (cast rawOutput:SheetFeature) : null;
    if (output == null) throw "The document output is not a sheet";
    var previous = sheetFlatView;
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

  public function new(model:CadSessionModel) {
    if (model == null) throw "CAD document sessions require a model";
    this.model = model;
    document = model.getDocument();
    var output = document.displayedFeature();
    if (output != null && output.currentShape() != null) publishCurrent(beginEvaluation());
  }

  public function geometry():GeometryData {
    ensureOpen();
    return publishedGeometry == null ? new GeometryData() : publishedGeometry;
  }

  /** Convex collision envelope of the published CAD result, in viewport metres
   * relative to its collision-bounds centre. Rebuilds derive it from the current
   * shape, rather than retaining geometry from an earlier document revision. */
  public function collisionHull():cadkit.ConvexHullVertices.CollisionHullResult {
    ensureOpen();
    var bounds = collisionBounds;
    if (bounds == null) throw "CAD collision bounds are unavailable";
    var source = copyPublishedShape();
    try {
      var mesh = source.tessellate(0.5, 0.75);
      var hull = cadkit.ConvexHullVertices.safeFromMesh(mesh.vertices, mesh.vertexCount, 0.5);
      var scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
      var centre = [bounds.center.x, bounds.center.y, bounds.center.z];
      var vertices = [for (i in 0...hull.vertices.length) hull.vertices[i] * scale - centre[i % 3]];
      source.close();
      return {vertices: vertices, warning: hull.warning, errorRatio: hull.errorRatio};
    } catch (error:Exception) {
      source.close();
      throw error;
    }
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
    var candidate = document.featureAt(featureIndex);
    if (!(candidate is ConstrainedSketchFeature)) throw "selected CAD feature is not a constrained sketch";
    return new CadSketchEditSession(this, cast(candidate, ConstrainedSketchFeature), draft);
  }

  /** Start an unattached sketch draft; no feature exists until a valid profile is applied. */
  public function beginNewSketchEdit(?plane:Plane, units:String = "mm", ?draft:ConstrainedSketch):CadSketchEditSession {
    ensureOpen();
    return new CadSketchEditSession(this, null, draft == null ? new ConstrainedSketch(plane, units) : draft);
  }

  public function performanceMetrics():CadPerformanceMetrics {
    ensureOpen();
    var nativeResources = CadKit.resourceCountsGetChecked();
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
  public function perform(edit:CadDocumentSession->Void):Void {
    ensureOpen();
    var ticket = beginEvaluation();
    final previousCancellationCheck = document.evaluationCancellationCheck;
    document.evaluationCancellationCheck = () -> {
      var previous = previousCancellationCheck;
      return !isEvaluationCurrent(ticket) || (previous != null && previous());
    };
    var authored = false;
    try {
      edit(this);
      authored = true;
      ensureEvaluationCurrent(ticket);
      var output = document.displayedFeature();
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
        } catch (_:Exception) {}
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
    var previous = document.rollbackIndex;
    var ticket = beginEvaluation();
    try {
      document.rollTo(index);
      document.recompute();
      ensureEvaluationCurrent(ticket);
      var shown = document.displayedFeature();
      if (shown == null || shown.currentShape() == null) publishEmpty(ticket);
      else publishCurrent(ticket);
      diagnostics = [];
    } catch (error:Exception) {
      diagnostics = ['$error'];
      document.rollTo(previous);
      try document.recompute() catch (_:Exception) {}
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
    var candidate = shape.cloneShape();
    if (ticket != previewGeneration || closed) {
      candidate.close();
      return false;
    }
    if (previewResult != null) previewResult.close();
    previewResult = candidate;
    return true;
  }

  public function setPreview(shape:Null<Shape>):Void {
    ensureOpen();
    if (shape == null) {
      cancelPreview();
      return;
    }
    var ticket = beginPreview();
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
    var publicationStarted = std.time.Clock.unixTime();
    var nextShape:Null<Shape> = null;
    var nextGeometry:Null<GeometryData> = null;
    var nextCollisionBounds:Null<CadCollisionBounds> = null;
    try {
      ensureEvaluationCurrent(ticket);
      var source = document.displayedShape();
      var rawOutput = document.outputFeatureOrNull();
      var sheetOutput:Null<SheetFeature> = (rawOutput is SheetFeature) ? (cast rawOutput:SheetFeature) : null;
      var candidate:Shape;
      if (sheetFlatView && sheetOutput != null) {
        var graph = sheetOutput.sheet();
        candidate = SheetSolid.build(graph, graph.flat());
      } else candidate = source.cloneShape();
      nextShape = candidate;
      nextGeometry = model.geometryFor(candidate, true);
      // Only a body with volume collides: a part showing just a sketch profile (a flat face) has no proxy.
      var solid = candidate.subshapeCount(CadKit.ShapeKind.Solid) > 0;
      if (solid) nextCollisionBounds = model.collisionBoundsFor(candidate);
      ensureEvaluationCurrent(ticket);
    } catch (error:Exception) {
      lastPublicationSeconds = std.time.Clock.unixTime() - publicationStarted;
      if (nextShape != null) nextShape.close();
      throw error;
    }

    if (nextGeometry == null) throw "CAD publication produced no geometry";
    var priorShape = publishedShape;
    publishedShape = nextShape;
    publishedGeometry = nextGeometry;
    collisionBounds = nextCollisionBounds;
    pendingFineGeometry = true;
    refinementFrameRequested = false;
    flatPatternOwner = null;
    flatPatternSnapshot = null;
    revision++;
    lastPublicationSeconds = std.time.Clock.unixTime() - publicationStarted;
    if (priorShape != null) priorShape.close();
  }

  function publishEmpty(ticket:Int):Void {
    var publicationStarted = std.time.Clock.unixTime();
    ensureEvaluationCurrent(ticket);
    var priorShape = publishedShape;
    publishedShape = null;
    publishedGeometry = null;
    collisionBounds = null;
    pendingFineGeometry = false;
    refinementFrameRequested = false;
    flatPatternOwner = null;
    flatPatternSnapshot = null;
    revision++;
    lastPublicationSeconds = std.time.Clock.unixTime() - publicationStarted;
    if (priorShape != null) priorShape.close();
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
    var source = publishedShape;
    if (source == null) return false;
    var nextGeometry = model.geometryFor(source, false);
    if (closed || !pendingFineGeometry) return false;
    publishedGeometry = nextGeometry;
    pendingFineGeometry = false;
    refinementFrameRequested = false;
    revision++;
    return true;
  }

  function ensureEvaluationCurrent(ticket:Int):Void {
    if (!isEvaluationCurrent(ticket)) throw new EvaluationCancelled();
  }

  function ensureOpen():Void {
    if (closed) throw "CAD document session is closed";
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    cancelPreview();
    if (publishedShape != null) publishedShape.close();
    publishedShape = null;
    publishedGeometry = null;
    collisionBounds = null;
    pendingFineGeometry = false;
    refinementFrameRequested = false;
    selectedTopology = null;
    model.close();
  }
}
