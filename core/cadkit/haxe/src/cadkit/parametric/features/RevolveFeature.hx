package cadkit.parametric.features;

import cadkit.Geometry;
import cadkit.Operation;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import std.collections.ReadonlyArray;

/** Revolves a face or wire feature around an arbitrary axis. */
class RevolveFeature extends Feature {
  public final source:Feature;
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

  public function new(source:Feature,
      originXValue:Float,
      originYValue:Float,
      originZValue:Float,
      axisXValue:Float,
      axisYValue:Float,
      axisZValue:Float,
      angleValue:Float) {
    super();
    this.source = source;
    // Axis components may be zero; OCCT validates that the complete axis is non-zero.
    new Parameter(this, "revolve.originX", originXValue, -1.0e300, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "revolve.originY", originYValue, -1.0e300, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "revolve.originZ", originZValue, -1.0e300, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "revolve.axisX", axisXValue, -1.0e300);
    new Parameter(this, "revolve.axisY", axisYValue, -1.0e300);
    new Parameter(this, "revolve.axisZ", axisZValue, -1.0e300);
    new Parameter(this, "revolve.angle", angleValue, -1.0e300, false, Math.POSITIVE_INFINITY, ParameterKind.Angle);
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
    var operation:Operation = context.shape(source).revolveOperation(Geometry.vec3(originX.value, originY.value,
      originZ.value),
      Geometry.vec3(axisX.value, axisY.value, axisZ.value),
      angle.value);
    return EvaluationResult.fromOperation(operation);
  }
}
