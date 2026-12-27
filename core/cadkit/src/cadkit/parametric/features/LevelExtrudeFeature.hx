package cadkit.parametric.features;
import cadkit.Geometry;
import cadkit.parametric.ElementReference;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;
import std.collections.ReadonlyArray;

class LevelExtrudeFeature extends Feature {
  public final source:Feature;
  public final base:ElementReference;
  public final top:ElementReference;
  public var baseOffset:Parameter {
    get return parameter("level-extrude.baseOffset");
  }
  public var topOffset:Parameter {
    get return parameter("level-extrude.topOffset");
  }
  public function new(source, base, top, baseOffset = 0.0, topOffset = 0.0) {
    super();
    this.source = source;
    this.base = base;
    this.top = top;
    new Parameter(this,
      "level-extrude.baseOffset",
      baseOffset,
      Math.NEGATIVE_INFINITY,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    new Parameter(this,
      "level-extrude.topOffset",
      topOffset,
      Math.NEGATIVE_INFINITY,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
  }
  override public function serializationType():String return "level-extrude";
  override public function dependencies():Array<FeatureId> return [source.id];
  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];
  override public function datumDependencies():Array<String> return [base.elementId.value, top.elementId.value];
  override public function elementReferences():Array<ElementReference> return [base, top];
  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var low = context.owner().levelElevation(base) + baseOffset.value;
    var high = context.owner().levelElevation(top) + topOffset.value;
    if (high <= low) throw new ParametricError("top level must be above base level");
    var moved = context.shape(source).translate(Geometry.vec3(0, 0, low));
    defer moved.close();
    var result = EvaluationResult.fromOperation(moved.extrudeOperation(Geometry.vec3(0, 0, high - low)));
    return result;
  }
}
