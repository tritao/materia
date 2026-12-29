package materia.cad.parametric.features;

import CadKit;
import materia.cad.Shape;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Select the sole wire of a profile; holes/multiple regions are intentionally ambiguous. */
class WireFeature extends Feature {

  public function new(public final source:Feature) {
    super();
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
      throw ParametricError("Choose a profile with one boundary and no holes");
    return shape.subshape(CadKit.ShapeKind.Wire, 0);
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult
    return EvaluationResult.fromShape(singleWire(context.shape(source)));
}
