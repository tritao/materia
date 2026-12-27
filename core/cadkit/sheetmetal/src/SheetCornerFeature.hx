package cadkit.sheetmetal;

import cadkit.parametric.EvaluationContext;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import std.collections.ReadonlyArray;

/** Authored corner selections and dimensions rebuild one closed, relieved material graph. */
class SheetCornerFeature extends SheetFeature implements SheetGraphEvaluator {
  public var gap:Parameter {
    get return requireParameter(_gap, "sheet.corner.gap");
  }
  public var overlap:Parameter {
    get return requireParameter(_overlap, "sheet.corner.overlap");
  }
  public var reliefSize:Parameter {
    get return requireParameter(_reliefSize, "sheet.corner.relief-size");
  }
  private var _gap:Null<Parameter> = null;
  private var _overlap:Null<Parameter> = null;
  private var _reliefSize:Null<Parameter> = null;
  public function new(public final source:SheetFeature,
      public final first:SheetEdgeReference,
      public final second:SheetEdgeReference,
      public final join:CornerJoin,
      gapValue:Float,
      overlapValue:Float,
      public final relief:CornerRelief,
      reliefSizeValue:Float) {
    super(source.identityLedger());
    _gap = Parameter(this, "sheet.corner.gap", gapValue, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _overlap = Parameter(this, "sheet.corner.overlap", overlapValue, Math.NEGATIVE_INFINITY, false,
      Math.POSITIVE_INFINITY, ParameterKind.Length);
    _reliefSize = Parameter(this,
      "sheet.corner.relief-size",
      reliefSizeValue,
      Math.NEGATIVE_INFINITY,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    setEvaluator(this);
  }
  static function requireParameter(value:Null<Parameter>, name:String):Parameter {
    if (value == null) throw "uninitialized parameter: " + name;
    return value;
  }
  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }
  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }
  override public function serializationType():String {
    return "sheet-corner";
  }
  public function buildSheet(context:EvaluationContext):Sheet {
    return SheetCorner.apply(source.sheetForEvaluation(context),
      first,
      second,
      join,
      gap.value,
      overlap.value,
      relief,
      reliefSize.value,
      "feature:" + id.toInt() + ":corner");
  }
}
