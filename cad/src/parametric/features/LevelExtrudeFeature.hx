package materia.cad.parametric.features;
import materia.cad.Geometry;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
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
    Parameter(this,
      "level-extrude.baseOffset",
      baseOffset,
      Math.NEGATIVE_INFINITY,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this,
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
    final low = context.owner().levelElevation(base) + baseOffset.value;
    final high = context.owner().levelElevation(top) + topOffset.value;
    if (high <= low) throw ParametricError("top level must be above base level");
    final moved = context.shape(source).translate(Geometry.vec3(0, 0, low));
    defer moved.close();
    final result = EvaluationResult.fromOperation(moved.extrudeOperation(Geometry.vec3(0, 0, high - low)));
    return result;
  }
}
