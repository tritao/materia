package cadkit.parametric.features;

import cadkit.modeling.StrokeText;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;

/**
 * Lettering as a solid (`StrokeText`): `text` `height` high in strokes `stroke` wide, from z0 to z1, its baseline centre at
 * (x, y) and turned by `rotation` about Z; `mirror` reads it from below. A raised label or the tool of an engraved one.
 */
class StrokeTextFeature extends Feature {
  public final text:String;
  public var height(get, never):Parameter;
  public var stroke(get, never):Parameter;
  public var z0(get, never):Parameter;
  public var z1(get, never):Parameter;
  public final mirror:Bool;
  public var x(get, never):Parameter;
  public var y(get, never):Parameter;
  public var rotation(get, never):Parameter;

  public function new(text:String, height:Float, stroke:Float, z0:Float, z1:Float, mirror:Bool = false, x:Float = 0,
      y:Float = 0, rotation:Float = 0) {
    super();
    if (text.length == 0) throw new ParametricError("stroke text needs characters");
    this.text = text;
    this.mirror = mirror;
    new Parameter(this, "text.height", height, 0.0, false, 1e300, ParameterKind.Length);
    new Parameter(this, "text.stroke", stroke, 0.0, false, 1e300, ParameterKind.Length);
    new Parameter(this, "text.z0", z0, -1e300, false, 1e300, ParameterKind.Length);
    new Parameter(this, "text.z1", z1, -1e300, false, 1e300, ParameterKind.Length);
    new Parameter(this, "text.x", x, -1e300, false, 1e300, ParameterKind.Length);
    new Parameter(this, "text.y", y, -1e300, false, 1e300, ParameterKind.Length);
    new Parameter(this, "text.rotation", rotation, -1e300, false, 1e300, ParameterKind.Angle);
  }

  function get_height():Parameter return parameter("text.height");
  function get_stroke():Parameter return parameter("text.stroke");
  function get_z0():Parameter return parameter("text.z0");
  function get_z1():Parameter return parameter("text.z1");
  function get_x():Parameter return parameter("text.x");
  function get_y():Parameter return parameter("text.y");
  function get_rotation():Parameter return parameter("text.rotation");

  override public function serializationType():String return "stroke-text";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var part = StrokeText.solid(text, height.value, stroke.value, z0.value, z1.value, mirror, x.value, y.value,
      rotation.value);
    try {
      var shape = part.shape.cloneShape();
      part.close();
      return EvaluationResult.fromShape(shape);
    } catch (error:Exception) {
      part.close();
      throw error;
    }
  }
}
