package materia.cad.parametric.features;

import materia.cad.modeling.StrokeText;
import materia.cad.modeling.StrokeText.StrokeTextPlacement;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;

/**
 * Lettering as a solid (`StrokeText`): `text` `height` high in strokes `stroke` wide, from z0 to z1, its baseline centre at
 * (x, y) and turned by `rotation` about Z; `mirror` reads it from below. A raised label or the tool of an engraved one.
 */
class StrokeTextFeature extends Feature {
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
  public var x:Parameter {
    get return parameter("text.x");
  }
  public var y:Parameter {
    get return parameter("text.y");
  }
  public var rotation:Parameter {
    get return parameter("text.rotation");
  }

  public final mirror:Bool;

  public function new(public final text:String, height:Float, stroke:Float, z0:Float, z1:Float,
      ?placement:StrokeTextPlacement) {
    super();
    if (text == "") throw ParametricError("stroke text needs characters");
    this.mirror = placement?.mirror ?? false;
    Parameter(this, "text.height", height, 0.0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "text.stroke", stroke, 0.0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "text.z0", z0, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "text.z1", z1, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "text.x", placement?.x ?? 0.0, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this, "text.y", placement?.y ?? 0.0, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this, "text.rotation", placement?.rotation ?? 0.0, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
  }

  override public function serializationType():String return "stroke-text";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final part = StrokeText.solid(text, height.value, stroke.value, z0.value, z1.value, {
      mirror: mirror,
      x: x.value,
      y: y.value,
      rotation: rotation.value
    });
    defer part.close();
    final shape = part.shape.cloneShape();
    return EvaluationResult.fromShape(shape);
  }
}
