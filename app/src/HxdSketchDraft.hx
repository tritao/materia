package app;

import app.editor.SketchDraft;
import app.editor.ProjectEdgeTool;
import cadkit.modeling.Vector;
import cadkit.parametric.HxdEdgeProjection;
import cadkit.parametric.Feature;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.edit.SketchActionResult;
import cadkit.parametric.HxdSketchPatch;

/** Binds one shared editor draft to its original HXD projection. */
class HxdSketchDraft {
  public final draft:SketchDraft;
  final base:String;
  final view:PartSketch;
  final projections:Array<HxdEdgeProjection> = [];
  var serial = 0;

  public function new(part:HxdPartProject, view:PartSketch) {
    this.view = view;
    base = part.current.source;
    draft = new SketchDraft(view.sketch, true);
    final doc = part.current.partDocument;
    if (doc == null) return;
    // The latest solid before this sketch is the body the user can build on.
    for (node in part.current.sceneTree()) {
      if (node.id == view.id) break;
      if (!node.hasExplicitId) continue;
      final source = doc.featureByBlockId(node.id);
      if (source == null || !source.active || source.currentShape()?.hasSolidBoundary() != true) continue;
      final body:Feature = source;
      draft.projectEdges = () -> picker(part, node.id, node.label, body);
    }
  }

  function picker(part:HxdPartProject, sourceId:String, label:String, source:Feature):ProjectEdgeTool {
    final shape = source.currentShape() ?? throw new Exception("Missing source solid");
    final scale = view.space.millimetresPerUnit * spatialkit.LengthUnit.METRES_PER_MM;
    final edges:Array<Array<Vector>> = [];
    for (i in 0...shape.edges().count()) {
      final edge = shape.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      final steps = switch edge.curveKind() {
        case CadKit.CurveKind.Line: 1;
        case CadKit.CurveKind.Circle: 64;
        default: 0;
      };
      edges.push(steps == 0 ? [] : [for (j in 0...(steps + 1)) Vector.fromNative(edge.positionAt(j / steps)).scale(scale)]);
    }
    return new ProjectEdgeTool(label, edges, index -> {
      final doc = part.current.partDocument;
      if (!draft.active || doc == null || part.current.source != base || part.revision != view.revision)
        return SketchActionResult.failure("The part changed while editing");
      try {
        final edge = shape.subshape(CadKit.ShapeKind.Edge, index);
        defer edge.close();
        var id = "e" + serial;
        while (doc.blockById(id) != null) id = "e" + (++serial);
        final editor = draft.editor;
        final projection = new HxdEdgeProjection(id, sourceId, source, edge, editor.peek());
        final feature = doc.featureByBlockId(view.id);
        final existing = feature is ConstrainedSketchFeature ? cast(feature, ConstrainedSketchFeature).externals() : [];
        for (pending in projections) if (pending.present(editor.peek())) existing.push(pending.external);
        for (item in existing) if (item.source == source && item.fingerprint != null && item.fingerprint.score(edge) >= 0)
          return SketchActionResult.failure("This edge is already projected");
        final result = editor.apply("Project edge", projection.append);
        if (result.ok) {
          serial++;
          projections.push(projection);
          editor.selection.selectEntity(id);
        }
        return result;
      } catch (problem:Exception) {
        return SketchActionResult.failure(problem.message);
      }
    });
  }

  public function patch(part:HxdPartProject):Result<HxdSketchPatch, String> {
    final doc = part.current.partDocument;
    if (doc == null || part.activeSketch != view || part.revision != view.revision || part.current.source != base)
      return Err("The part changed while editing");
    if (part.scene.sketchRemoval() != null) return Err("Confirm or cancel the removal first");
    if (draft.editor.editingDimension != null) return Err("Press Enter or Escape to finish typing");
    final solved = draft.sketch.solution;
    if (!draft.active || !draft.sketch.isSolved || solved == null) return Err("Resolve the sketch before applying");
    return HxdSketchPatch.build(doc, view.id, view.sketch, draft.sketch.snapshot(), solved, projections);
  }
}
