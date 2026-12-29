package materia.cad.parametric.features;

import CadKit;
import materia.cad.Operation;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import std.collections.ReadonlyArray;

/** Signed planar-wire offset. Zero is rejected during staged evaluation. */
class OffsetFeature extends Feature {
  public final distance:Parameter;

  public function new(public final source:Feature, distance:Float) {
    super();
    this.distance = Parameter(this, "offset.distance", distance, Math.NEGATIVE_INFINITY, false,
      Math.POSITIVE_INFINITY, ParameterKind.Length);
  }

  override public function serializationType():String {
    return "offset";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    return EvaluationResult.fromOperation(Operation(CadKit.wireOffsetOperationChecked(context.shape(source)
      .borrowHandle(), distance.value),
      [context.shape(source)]));
  }
}
