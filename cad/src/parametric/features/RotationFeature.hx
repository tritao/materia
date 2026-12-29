package materia.cad.parametric.features;

import materia.cad.modeling.Axis;
import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import std.collections.ReadonlyArray;

/** Rigid rotation around an arbitrary axis and pivot. */
class RotationFeature extends Feature {
  public final axis:Vector;
  public final angle:Parameter;

  public function new(public final source:Feature, public final pivot:Vector, axis:Vector, angleValue:Float) {
    super();
    this.axis = axis.normalized();
    angle = Parameter(this, "rotation.angle", angleValue, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
  }

  override public function serializationType():String {
    return "rotation";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final placement = Location.rotation(Axis(pivot, axis), angle.value);
    return EvaluationResult.fromOperation(placement.applyOperation(context.shape(source)));
  }
}
