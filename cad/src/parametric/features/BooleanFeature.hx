package materia.cad.parametric.features;

import materia.cad.Operation;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import std.collections.ReadonlyArray;

class BooleanFeature extends Feature {

  public function new(public final first:Feature, public final second:Feature,
      public final operation:BooleanOperation) {
    super();
  }

  override public function serializationType():String {
    return "boolean";
  }

  override public function dependencies():Array<FeatureId> {
    return [first.id, second.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [first, second];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final left = context.shape(first);
    final right = context.shape(second);
    final result:Operation = switch operation {
      case Fuse:
        left.fuseOperation(right);
      case Cut:
        left.cutOperation(right);
      case Common:
        left.commonOperation(right);
    };
    return EvaluationResult.fromOperation(result);
  }
}
