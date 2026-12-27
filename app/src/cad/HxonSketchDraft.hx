package app.cad;

import app.editor.sketch.ProjectGeometryTool;
import app.editor.sketch.ProjectionFaces;
import app.editor.sketch.SketchDraft;
import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.HxonEdgeProjection;
import cadkit.parametric.HxonSketchPatch;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExternalProjection;
import cadkit.scene.PartSketch;
import cadkit.sketch.edit.SketchActionResult;

private typedef ProjectionSource = {
  final id:String;
  final label:String;
  final feature:Feature;
}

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
    // A face sketch references its own support, even if a different solid appears later;
    // free/datum sketches can project edges or faces from any upstream solid body.
    final feature = doc.featureByBlockId(view.id);
    final support = supportId != null ? doc.featureByBlockId(supportId)
      : feature is ConstrainedSketchFeature ? feature.support : null;
    final sources:Array<ProjectionSource> = [];
    for (node in part.current.sceneTree()) {
      if (support == null && node.id == view.id) break;
      if (!node.hasExplicitId) continue;
      final source = doc.featureByBlockId(node.id);
      if (support != null && source != support) continue;
      if (source == null || !source.active || source.currentShape()?.hasSolidBoundary() != true) continue;
      sources.push({id: node.id, label: node.label, feature: source});
    }
    if (sources.length > 0)
      draft.projectGeometry = face -> picker(part, sources, face);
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

  function picker(part:HxonPartProject, sources:Array<ProjectionSource>, face:Bool):ProjectGeometryTool {
    final scale = view.space.millimetresPerUnit * spatialkit.LengthUnit.METRES_PER_MM;
    final label = sources.length == 1 ? sources[0].label : "part bodies";
    if (!face) {
      final allEdges:Array<Array<Vector>> = [];
      final owners:Array<{source:ProjectionSource, shape:Shape, localIndex:Int}> = [];
      for (src in sources) {
        final shape = src.feature.currentShape();
        if (shape == null) continue;
        final sampled = sampleEdges(shape, scale);
        for (i in 0...sampled.length) {
          allEdges.push(sampled[i]);
          owners.push({source: src, shape: shape, localIndex: i});
        }
      }
      return new ProjectGeometryTool(label, allEdges, index -> {
        final doc = part.current.partDocument;
        if (!draft.active || doc == null || part.current.source != base || part.revision != view.revision)
          return SketchActionResult.failure("The part changed while editing");
        if (index < 0 || index >= owners.length) return SketchActionResult.failure("No edge under pointer");
        final hit = owners[index];
        try {
          final picked = hit.shape.subshape(CadKit.ShapeKind.Edge, hit.localIndex);
          defer picked.close();
          return project(doc, hit.source.id, hit.source.feature, [picked], false);
        } catch (problem:Exception) {
          return SketchActionResult.failure(problem.message);
        }
      });
    }

    final faceEntries:Array<{mesh:cadkit.Mesh, scale:Float, faceCount:Int,
      outline:(Int) -> Array<Array<Vector>>}> = [];
    final faceOwners:Array<{source:ProjectionSource, shape:Shape, localIndex:Int}> = [];
    for (src in sources) {
      final shape = src.feature.currentShape();
      if (shape == null) continue;
      final mesh = shape.tessellateRelative(0.001);
      final faceCount = shape.subshapeCount(CadKit.ShapeKind.Face);
      final bodyShape:Shape = shape;
      faceEntries.push({mesh: mesh,
        scale: scale,
        faceCount: faceCount,
        outline: localIdx -> {
          final boundary = bodyShape.subshape(CadKit.ShapeKind.Face, localIdx);
          defer boundary.close();
          return sampleEdges(boundary, scale);
        }
      });
      for (i in 0...faceCount) faceOwners.push({source: src, shape: bodyShape, localIndex: i});
    }
    final faces = ProjectionFaces.multi(faceEntries);
    return new ProjectGeometryTool(label, [], index -> {
      final doc = part.current.partDocument;
      if (!draft.active || doc == null || part.current.source != base || part.revision != view.revision)
        return SketchActionResult.failure("The part changed while editing");
      if (index < 0 || index >= faceOwners.length) return SketchActionResult.failure("No face under pointer");
      final hit = faceOwners[index];
      try {
        final picked = hit.shape.subshape(CadKit.ShapeKind.Face, hit.localIndex);
        defer picked.close();
        if (picked.surfaceKind() == CadKit.SurfaceKind.Plane
          && Math.abs(Vector.fromNative(picked.faceNormal()).dot(view.sketch.plane.normal)) < 1e-9) {
          return SketchActionResult.failure("This face projects to a line. Pick an edge instead.");
        }
        final document:cadkit.parametric.DocumentHxon = doc;
        return ExternalProjection.withOutline(picked, view.sketch.plane, 1,
          edges -> project(document, hit.source.id, hit.source.feature, edges, true));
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
    for (pending in projections) {
      if (pending.present(editor.peek())) existing.push(pending.external);
    }
    final batch:Array<HxonEdgeProjection> = [];
    var next = serial;
    for (edge in edges) {
      if (existing.find(item -> item.source == source && item.fingerprint != null && item.fingerprint.score(edge) >= 0)
        != null) {
        continue;
      }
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
    if (newBlock != null && candidate.viewEntities().find(e -> !e.construction) == null) {
      return Err(view.openPath
        ? "Draw a connected path before applying" : "Draw a closed profile before applying");
    }
    return HxonSketchPatch.build(doc, view.id, view.sketch, candidate, solved, projections, newBlock);
  }
}
