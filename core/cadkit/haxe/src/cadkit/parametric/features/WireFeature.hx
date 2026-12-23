package cadkit.parametric.features;

import CadKit;
import cadkit.Shape;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Select the sole wire of a profile; holes/multiple regions are intentionally ambiguous. */
class WireFeature extends Feature {
  public final source:Feature;

  public function new(source:Feature) {
    super();
    this.source = source;
  }

  override public function serializationType():String {
    return "wire";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  /** Return an owned wire, rejecting ambiguous sections rather than discarding holes. */
  public static function singleWire(shape:Shape):Shape {
    if (shape.subshapeCount(CadKit.ShapeKind.Wire) != 1)
      throw new ParametricError("Choose a profile with one boundary and no holes");
    return shape.subshape(CadKit.ShapeKind.Wire, 0);
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult
    return EvaluationResult.fromShape(singleWire(context.shape(source)));
}
