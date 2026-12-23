package cadkit.parametric.features;

import CadKit;
import cadkit.Operation;
import cadkit.Shape;
import cadkit.modeling.Model;
import cadkit.parametric.ParametricError;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;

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

  override public function dependencyFeatures():Array<Feature> {
    return [profile, path];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final section = context.shape(profile);
    final spine = context.shape(path);
    final wire = pathWire(spine);
    defer wire.close();
    return EvaluationResult.fromOperation(new Operation(CadKit.sweepOperationChecked(section.borrowHandle(),
      wire.borrowHandle()), [section, spine]));
  }

  function pathWire(shape:Shape):Shape {
    if (pathEdge == null) return WireFeature.singleWire(shape);
    final edges = pathEdge.resolve(shape);
    defer { for (edge in edges) edge.close(); }
    return Shape.fromOwnedHandle(CadKit.wireChecked(Model.refs(edges)));
  }
}
