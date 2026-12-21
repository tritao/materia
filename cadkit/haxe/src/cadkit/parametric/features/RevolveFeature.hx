package cadkit.parametric.features;

import cadkit.Geometry;
import cadkit.Operation;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;

/** Revolves a face or wire feature around an arbitrary axis. */
class RevolveFeature extends Feature {
  public final source:Feature;
  public var originX(get, never):Parameter;
  public var originY(get, never):Parameter;
  public var originZ(get, never):Parameter;
  public var axisX(get, never):Parameter;
  public var axisY(get, never):Parameter;
  public var axisZ(get, never):Parameter;
  public var angle(get, never):Parameter;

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
    new Parameter(this, "revolve.originX", originXValue, -1.0e300, false, 1e300, ParameterKind.Length);
    new Parameter(this, "revolve.originY", originYValue, -1.0e300, false, 1e300, ParameterKind.Length);
    new Parameter(this, "revolve.originZ", originZValue, -1.0e300, false, 1e300, ParameterKind.Length);
    new Parameter(this, "revolve.axisX", axisXValue, -1.0e300);
    new Parameter(this, "revolve.axisY", axisYValue, -1.0e300);
    new Parameter(this, "revolve.axisZ", axisZValue, -1.0e300);
    new Parameter(this, "revolve.angle", angleValue, -1.0e300, false, 1e300, ParameterKind.Angle);
  }

  function get_originX():Parameter return parameter("revolve.originX");
  function get_originY():Parameter return parameter("revolve.originY");
  function get_originZ():Parameter return parameter("revolve.originZ");
  function get_axisX():Parameter return parameter("revolve.axisX");
  function get_axisY():Parameter return parameter("revolve.axisY");
  function get_axisZ():Parameter return parameter("revolve.axisZ");
  function get_angle():Parameter return parameter("revolve.angle");

  override public function serializationType():String {
    return "revolve";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():Array<Feature> {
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
