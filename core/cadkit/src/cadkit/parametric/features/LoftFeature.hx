package cadkit.parametric.features;

import CadKit;
import cadkit.Operation;
import cadkit.Shape;
import cadkit.modeling.Model;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.ParametricError;
import std.collections.ReadonlyArray;

class LoftFeature extends Feature {
  private final sections:Array<Feature>;

  public function new(sections:Array<Feature>, public final ruled:Bool = false) {
    super();
    if (sections.length < 2) throw ParametricError("loft requires two or more sections");
    this.sections = sections.copy();
  }

  override public function serializationType():String {
    return "loft";
  }

  override public function dependencies():Array<FeatureId> {
    final ids:Array<FeatureId> = [];
    for (section in sections) ids.push(section.id);
    return ids;
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return sections;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final shapes:Array<Shape> = [];
    defer {
      for (shape in shapes) shape.close();
    }
    for (section in sections) shapes.push(WireFeature.singleWire(context.shape(section)));
    return EvaluationResult.fromOperation(Operation(CadKit.loftOperationChecked(Model.refs(shapes), 1,
      ruled ? 1 : 0),
      shapes));
  }
}
