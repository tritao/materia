package cadkit.parametric.features;

import CadKit;
import cadkit.Operation;
import cadkit.Shape;
import cadkit.modeling.Model;
import cadkit.modeling.Vector;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.ParametricError;
import cadkit.parametric.SelectionRecipe;
import std.collections.ReadonlyArray;

class SweepFeature extends Feature {
  public final profile:Feature;
  public final path:Feature;

  public final pathEdge:Null<SelectionRecipe>;

  public function new(profile:Feature, path:Feature, ?pathEdge:SelectionRecipe) {
    super();
    this.profile = profile;
    this.path = path;
    if (pathEdge != null && (pathEdge.kind != "edge" || pathEdge.expectedCount != 1))
      throw new ParametricError("Choose one sweep path edge");
    this.pathEdge = pathEdge;
  }

  override public function serializationType():String {
    return "sweep";
  }

  override public function dependencies():Array<FeatureId> {
    return [profile.id, path.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [profile, path];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final section = context.shape(profile);
    final spine = context.shape(path);
    final wire = pathWire(spine);
    defer wire.close();
    if (path is ConstrainedSketchFeature && cast(path, ConstrainedSketchFeature).openPath)
      checkTangents(wire);
    return EvaluationResult.fromOperation(new Operation(CadKit.sweepOperationChecked(section.borrowHandle(),
      wire.borrowHandle()), [
        section,
        spine
      ]));
  }

  // MakePipe needs continuous tangents. Keep sharp corners editable in the sketch.
  static function checkTangents(wire:Shape):Void {
    var previous:Null<Vector> = null;
    for (i in 0...wire.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = wire.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      if (previous != null && previous.dot(Vector.fromNative(edge.tangentAt(0)).normalized()) < 1 - 1e-8)
        throw new ParametricError("Sweep path has a sharp corner. Join the segments with a tangent arc");
      previous = Vector.fromNative(edge.tangentAt(1)).normalized();
    }
  }

  function pathWire(shape:Shape):Shape {
    if (pathEdge == null) return WireFeature.singleWire(shape);
    final edges = pathEdge.resolve(shape);
    defer {
      for (edge in edges) edge.close();
    }
    return Shape.fromOwnedHandle(CadKit.wireChecked(Model.refs(edges)));
  }
}
