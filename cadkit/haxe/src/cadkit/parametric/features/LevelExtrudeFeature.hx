package cadkit.parametric.features;
import cadkit.Geometry;
import cadkit.parametric.*;

class LevelExtrudeFeature extends Feature {
  public final source:Feature;
  public final base:ElementReference;
  public final top:ElementReference;
  public var baseOffset(get, never):Parameter;
  public var topOffset(get, never):Parameter;
  public function new(source, base, top, baseOffset = 0.0, topOffset = 0.0) {
    super();
    this.source = source;
    this.base = base;
    this.top = top;
    new Parameter(this,
      "level-extrude.baseOffset",
      baseOffset,
      -1e300,
      false,
      1e300,
      ParameterKind.Length);
    new Parameter(this,
      "level-extrude.topOffset",
      topOffset,
      -1e300,
      false,
      1e300,
      ParameterKind.Length);
  }
  function get_baseOffset():Parameter return parameter("level-extrude.baseOffset");
  function get_topOffset():Parameter return parameter("level-extrude.topOffset");
  override public function serializationType():String return "level-extrude";
  override public function dependencies():Array<FeatureId> return [source.id];
  override public function dependencyFeatures():Array<Feature> return [source];
  override public function datumDependencies():Array<String> return [base.elementId.value, top.elementId.value];
  override public function elementReferences():Array<ElementReference> return [base, top];
  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var low = context.owner().levelElevation(base) + baseOffset.value;
    var high = context.owner().levelElevation(top) + topOffset.value;
    if (high <= low) throw new ParametricError("top level must be above base level");
    var moved = context.shape(source).translate(Geometry.vec3(0, 0, low));
    try {
      var result = EvaluationResult.fromOperation(moved.extrudeOperation(Geometry.vec3(0, 0, high - low)));
      moved.close();
      return result;
    } catch (e:Exception) {
      moved.close();
      throw e;
    }
  }
}
