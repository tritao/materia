package materia.cad.parametric.features;

import materia.cad.Shape;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;

/** Wall-local box whose height is the span between two levels and offsets. */
class LevelBoxFeature extends Feature {
  public var width:Parameter {
    get return parameter("level-box.width");
  }
  public var depth:Parameter {
    get return parameter("level-box.depth");
  }
  public var baseOffset:Parameter {
    get return parameter("level-box.baseOffset");
  }
  public var topOffset:Parameter {
    get return parameter("level-box.topOffset");
  }

  public function new(width:Float,
      depth:Float,
      public final base:ElementReference,
      public final top:ElementReference,
      baseOffset:Float = 0,
      topOffset:Float = 0) {
    super();
    Parameter(this, "level-box.width", width, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "level-box.depth", depth, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this,
      "level-box.baseOffset",
      baseOffset,
      Math.NEGATIVE_INFINITY,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this, "level-box.topOffset", topOffset, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
  }

  override public function serializationType():String return "level-box";

  override public function datumDependencies():Array<String> return [base.elementId.value, top.elementId.value];

  override public function elementReferences():Array<ElementReference> return [base, top];

  public function baseElevation(document:materia.cad.parametric.Document):Float return document.levelElevation(base)
    + baseOffset.value;

  public function height(document:materia.cad.parametric.Document):Float {
    final value = document.levelElevation(top) + topOffset.value - baseElevation(document);
    if (value <= 0) throw ParametricError("top level must be above base level");
    return value;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult return EvaluationResult.fromShape(Shape.box(width.value,
    depth.value,
    height(context.owner())));
}
