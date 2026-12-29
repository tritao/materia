package materia.cad.parametric.features;

import materia.cad.Geometry;
import materia.cad.Operation;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import std.collections.ReadonlyArray;

/** Revolves a face or wire feature around an arbitrary axis. */
class RevolveFeature extends Feature {
  public var originX:Parameter {
    get return parameter("revolve.originX");
  }
  public var originY:Parameter {
    get return parameter("revolve.originY");
  }
  public var originZ:Parameter {
    get return parameter("revolve.originZ");
  }
  public var axisX:Parameter {
    get return parameter("revolve.axisX");
  }
  public var axisY:Parameter {
    get return parameter("revolve.axisY");
  }
  public var axisZ:Parameter {
    get return parameter("revolve.axisZ");
  }
  public var angle:Parameter {
    get return parameter("revolve.angle");
  }

  public function new(public final source:Feature,
      origin:Vector,
      axis:Vector,
      angleValue:Float) {
    super();
    // Axis components may be zero; OCCT validates that the complete axis is non-zero.
    Parameter(this, "revolve.originX", origin.x, -1.0e300, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "revolve.originY", origin.y, -1.0e300, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "revolve.originZ", origin.z, -1.0e300, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "revolve.axisX", axis.x, -1.0e300);
    Parameter(this, "revolve.axisY", axis.y, -1.0e300);
    Parameter(this, "revolve.axisZ", axis.z, -1.0e300);
    Parameter(this, "revolve.angle", angleValue, -1.0e300, false, Math.POSITIVE_INFINITY, ParameterKind.Angle);
  }

  override public function serializationType():String {
    return "revolve";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final operation:Operation = context.shape(source).revolveOperation(Geometry.vec3(originX.value, originY.value,
      originZ.value),
      Geometry.vec3(axisX.value, axisY.value, axisZ.value),
      angle.value);
    return EvaluationResult.fromOperation(operation);
  }
}
