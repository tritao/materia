package cadkit.parametric.features;

import cadkit.Shape;
import cadkit.parametric.ElementReference;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;

/** Wall-local box whose height is the span between two levels and offsets. */
class LevelBoxFeature extends Feature {
  public var width(get, never):Parameter;
  public var depth(get, never):Parameter;
  public final base:ElementReference;
  public final top:ElementReference;
  public var baseOffset(get, never):Parameter;
  public var topOffset(get, never):Parameter;

  public function new(width:Float,
      depth:Float,
      base:ElementReference,
      top:ElementReference,
      baseOffset:Float = 0,
      topOffset:Float = 0) {
    super();
    this.base = base;
    this.top = top;
    new Parameter(this, "level-box.width", width, 0, false, 1e300, ParameterKind.Length);
    new Parameter(this, "level-box.depth", depth, 0, false, 1e300, ParameterKind.Length);
    new Parameter(this,
      "level-box.baseOffset",
      baseOffset,
      -1e300,
      false,
      1e300,
      ParameterKind.Length);
    new Parameter(this, "level-box.topOffset", topOffset, -1e300, false, 1e300, ParameterKind.Length);
  }

  function get_width():Parameter return parameter("level-box.width");
  function get_depth():Parameter return parameter("level-box.depth");
  function get_baseOffset():Parameter return parameter("level-box.baseOffset");
  function get_topOffset():Parameter return parameter("level-box.topOffset");

  override public function serializationType():String return "level-box";

  override public function datumDependencies():Array<String> return [base.elementId.value, top.elementId.value];

  override public function elementReferences():Array<ElementReference> return [base, top];

  public function baseElevation(document:cadkit.parametric.Document):Float return document.levelElevation(base)
    + baseOffset.value;

  public function height(document:cadkit.parametric.Document):Float {
    var value = document.levelElevation(top) + topOffset.value - baseElevation(document);
    if (value <= 0) throw new ParametricError("top level must be above base level");
    return value;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult return EvaluationResult.fromShape(Shape.box(width.value,
    depth.value,
    height(context.owner())));
}
