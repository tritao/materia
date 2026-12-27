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
  public var height:Parameter {
    get return parameter("text.height");
  }
  public var stroke:Parameter {
    get return parameter("text.stroke");
  }
  public var z0:Parameter {
    get return parameter("text.z0");
  }
  public var z1:Parameter {
    get return parameter("text.z1");
  }
  public final mirror:Bool;
  public var x:Parameter {
    get return parameter("text.x");
  }
  public var y:Parameter {
    get return parameter("text.y");
  }
  public var rotation:Parameter {
    get return parameter("text.rotation");
  }

  public function new(text:String, height:Float, stroke:Float, z0:Float, z1:Float, mirror:Bool = false, x:Float = 0,
      y:Float = 0, rotation:Float = 0) {
    super();
    if (text == "") throw new ParametricError("stroke text needs characters");
    this.text = text;
    this.mirror = mirror;
    new Parameter(this, "text.height", height, 0.0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "text.stroke", stroke, 0.0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "text.z0", z0, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "text.z1", z1, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "text.x", x, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "text.y", y, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "text.rotation", rotation, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
  }

  override public function serializationType():String return "stroke-text";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var part = StrokeText.solid(text, height.value, stroke.value, z0.value, z1.value, mirror, x.value, y.value,
      rotation.value);
    defer part.close();
    var shape = part.shape.cloneShape();
    return EvaluationResult.fromShape(shape);
  }
}
