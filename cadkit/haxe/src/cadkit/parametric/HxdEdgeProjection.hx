package cadkit.parametric;

import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.features.ExternalGeometry;
import cadkit.parametric.features.ExternalProjection;
import cadkit.sketch.ConstrainedSketch;

/** One unpublished edge selection. Only the query is written to HXD. */
class HxdEdgeProjection {
  public final external:ExternalGeometry;
  public final block:String;
  final items:ConstrainedSketch;

  public function new(id:String, sourceId:String, source:Feature, edge:Shape, sketch:ConstrainedSketch) {
    final shape = source.currentShape() ?? throw new ParametricError("Missing projection source");
    final curve = ExternalProjection.edge(edge, sketch.plane, 1);
    final geometry = curve.shape == "line" ? "line" : "circle";
    final direction = geometry == "line" ? Vector.fromNative(edge.tangentAt()).normalized() : null;
    final recipe = identify(shape, edge, geometry, direction);
    external = new ExternalGeometry(id, "edge", curve.shape, source, "reference", 0, TopologyFingerprint.capture(edge));
    items = new ConstrainedSketch(sketch.plane, sketch.units);
    ExternalProjection.build(external, curve, items);
    final parallel = direction == null ? "" : ' edge_parallel = [${direction.x}, ${direction.y}, ${direction.z}]';
    block = 'projectEdge #$id { source = "$sourceId" edge_geometry = "$geometry"$parallel$recipe }';
  }

  /** Prefer simple extrema. A transient topology index must never become the saved reference. */
  static function identify(shape:Shape, edge:Shape, geometry:String, direction:Null<Vector>):String {
    final axes = [[1,0,0], [0,1,0], [0,0,1], [1,1,0], [1,-1,0], [1,0,1], [1,0,-1],
      [0,1,1], [0,1,-1], [1,1,1], [1,1,-1], [1,-1,1], [1,-1,-1]];
    for (axis in axes) for (position in ["min", "max"]) {
      final recipe = new SelectionRecipe("edge", geometry, direction, position, new Vector(axis[0], axis[1], axis[2]));
      try {
        final found = recipe.resolve(shape)[0];
        defer found.close();
        if (found.sameAs(edge)) return ' edge_position = "$position" edge_axis = [${axis.join(", ")}]';
      } catch (problem:ParametricError) {
        if (problem.referenceState != ReferenceState.Ambiguous) throw problem;
      }
    }
    throw new ParametricError("No unique selector for this edge. Choose another edge.");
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
