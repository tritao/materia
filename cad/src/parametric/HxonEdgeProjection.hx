package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.parametric.features.ExternalGeometry;
import materia.cad.parametric.features.ExternalProjection;
import materia.cad.sketch.ConstrainedSketch;

/** One unpublished edge selection. Only the query is written to HXON. */
class HxonEdgeProjection {
  public final external:ExternalGeometry;
  public final block:String;
  final items:ConstrainedSketch;

  public function new(id:String, sourceId:String, source:Feature, edge:Shape, sketch:ConstrainedSketch) {
    final shape = source.currentShape() ?? throw ParametricError("Missing projection source");
    final curve = ExternalProjection.edge(edge, sketch.plane, 1);
    external = ExternalGeometry(id, "edge", curve.shape, source, "reference", {
      fingerprint: TopologyFingerprint.capture(edge)
    });
    items = ConstrainedSketch(sketch.plane, sketch.units);
    ExternalProjection.build(external, curve, items);
    block = 'projectEdge #$id { source = "$sourceId" ${HxonEdgeSelector.fields(shape, edge)} }';
  }

  public function append(sketch:ConstrainedSketch):Void {
    for (point in items.viewPoints()) sketch.addPoint(point);
    for (entity in items.viewEntities()) sketch.addEntity(entity);
    for (constraint in items.viewConstraints()) sketch.addConstraint(constraint);
  }

  /** Undo removes all generated items. Partial removal must still go through the read-only checks. */
  public function present(sketch:ConstrainedSketch):Bool {
    final points = external.pointIds();
    final constraints = external.constraintIds();
    return sketch.viewEntities().find(e -> e.id == external.id) != null
      || sketch.viewPoints().find(p -> points.contains(p.id)) != null
      || sketch.viewConstraints().find(c -> constraints.contains(c.id)) != null;
  }
}
