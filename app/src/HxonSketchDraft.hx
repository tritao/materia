package app;

import app.editor.ProjectGeometryTool;
import app.editor.ProjectionFaces;
import app.editor.SketchDraft;
import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.HxonEdgeProjection;
import cadkit.parametric.HxonSketchPatch;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExternalProjection;
import cadkit.sketch.edit.SketchActionResult;

/** Binds one shared editor draft to its original HXON projection. */
class HxonSketchDraft {
  public final draft:SketchDraft;
  final base:String;
  public final view:PartSketch;
  public final newBlock:Null<String>;
  final projections:Array<HxonEdgeProjection> = [];
  var serial = 0;

  public function new(part:HxonPartProject, view:PartSketch, ?newBlock:String, ?supportId:String) {
    this.newBlock = newBlock;
    this.view = view;
    base = part.current.source;
    draft = new SketchDraft(view.sketch, true);
    final doc = part.current.partDocument;
    if (doc == null) return;
    // A face sketch references its own support, even if a different solid appears later.
    final feature = doc.featureByBlockId(view.id);
    final support = supportId != null ? doc.featureByBlockId(supportId)
      : feature is ConstrainedSketchFeature ? feature.support : null;
    for (node in part.current.sceneTree()) {
      if (support == null && node.id == view.id) break;
      if (!node.hasExplicitId) continue;
      final source = doc.featureByBlockId(node.id);
      if (support != null && source != support) continue;
      if (source == null || !source.active || source.currentShape()?.hasSolidBoundary() != true) continue;
      final body:Feature = source;
      draft.projectGeometry = face -> picker(part, node.id, node.label, body, face);
    }
  }

  static function sampleEdges(shape:Shape, scale:Float):Array<Array<Vector>> {
    final edges:Array<Array<Vector>> = [];
    for (i in 0...shape.edges().count()) {
      final edge = shape.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      final steps = switch edge.curveKind() {
        case CadKit.CurveKind.Line: 1;
        case CadKit.CurveKind.Circle: 64;
        default: 0;
      };
      edges.push(steps == 0
        ? [] : [for (j in 0...(steps + 1)) Vector.fromNative(edge.positionAt(j / steps)).scale(scale)]);
    }
    return edges;
  }

  function picker(part:HxonPartProject, sourceId:String, label:String, source:Feature, face:Bool):ProjectGeometryTool {
    final shape = source.currentShape() ?? throw new Exception("Missing source solid");
    final scale = view.space.millimetresPerUnit * spatialkit.LengthUnit.METRES_PER_MM;
    final faces = face ? new ProjectionFaces(shape.tessellateRelative(0.001), scale, index -> {
      final boundary = shape.subshape(CadKit.ShapeKind.Face, index);
      defer boundary.close();
      return sampleEdges(boundary, scale);
    }) : null;
    return new ProjectGeometryTool(label, face ? [] : sampleEdges(shape, scale), index -> {
      final doc = part.current.partDocument;
      if (!draft.active || doc == null || part.current.source != base || part.revision != view.revision)
        return SketchActionResult.failure("The part changed while editing");
      try {
        final picked = shape.subshape(face ? CadKit.ShapeKind.Face : CadKit.ShapeKind.Edge, index);
        defer picked.close();
        if (!face) return project(doc, sourceId, source, [picked], false);
        if (picked.surfaceKind() == CadKit.SurfaceKind.Plane
          && Math.abs(Vector.fromNative(picked.faceNormal()).dot(view.sketch.plane.normal)) < 1e-9)
          return SketchActionResult.failure("This face projects to a line. Pick an edge instead.");
        final document:cadkit.parametric.DocumentHxon = doc;
        return ExternalProjection.withOutline(picked, view.sketch.plane, 1,
          edges -> project(document, sourceId, source, edges, true));
      } catch (problem:Exception) {
        return SketchActionResult.failure(problem.message);
      }
    }, faces);
  }

  /** Resolve the entire boundary before starting a single undoable edit. */
  function project(doc:cadkit.parametric.DocumentHxon, sourceId:String, source:Feature,
      edges:Array<Shape>, face:Bool):SketchActionResult {
    final editor = draft.editor;
    final feature = doc.featureByBlockId(view.id);
    final existing = feature is ConstrainedSketchFeature ? feature.externals() : [];
    for (pending in projections) if (pending.present(editor.peek())) existing.push(pending.external);
    final batch:Array<HxonEdgeProjection> = [];
    var next = serial;
    for (edge in edges) {
      if (existing.find(item -> item.source == source && item.fingerprint != null && item.fingerprint.score(edge) >= 0)
        != null)
        continue;
      var id = "e" + next++;
      while (doc.blockById(id) != null) id = "e" + next++;
      batch.push(new HxonEdgeProjection(id, sourceId, source, edge, editor.peek()));
    }
    if (batch.length == 0)
      return SketchActionResult.failure(face ? "This outline is already projected" : "This edge is already projected");
    final result = editor.apply(face ? "Project face" : "Project edge", sketch -> {
      for (projection in batch) projection.append(sketch);
    });
    if (result.ok) {
      serial = next;
      for (projection in batch) {
        projections.push(projection);
        editor.selection.selectEntity(projection.external.id, projection != batch[0]);
      }
    }
    return result;
  }

  public function patch(part:HxonPartProject):Result<HxonSketchPatch, String> {
    final doc = part.current.partDocument;
    if (doc == null || part.activeSketch != view || part.revision != view.revision || part.current.source != base)
      return Err("The part changed while editing");
    if (part.scene.sketchRemoval() != null) return Err("Confirm or cancel the removal first");
    if (draft.editor.editingDimension != null) return Err("Press Enter or Escape to finish typing");
    final solved = draft.sketch.solution;
    if (!draft.active || !draft.sketch.isSolved || solved == null) return Err("Resolve the sketch before applying");
    final candidate = draft.sketch.snapshot();
    if (newBlock != null && candidate.viewEntities().find(e -> !e.construction) == null)
      return Err(view.openPath
        ? "Draw a connected path before applying" : "Draw a closed profile before applying");
    return HxonSketchPatch.build(doc, view.id, view.sketch, candidate, solved, projections, newBlock);
  }
}
