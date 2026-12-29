package materia.cad.sheetmetal;

import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.sheetmetal.SheetCorner.SheetCornerSpec;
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
  public final join:CornerJoin;
  public final relief:CornerRelief;
  private var _gap:Null<Parameter> = null;
  private var _overlap:Null<Parameter> = null;
  private var _reliefSize:Null<Parameter> = null;

  public function new(public final source:SheetFeature,
      public final first:SheetEdgeReference,
      public final second:SheetEdgeReference,
      spec:SheetCornerSpec) {
    super(source.identityLedger());
    this.join = spec.join;
    this.relief = spec.relief;
    _gap = Parameter(this, "sheet.corner.gap", spec.gap, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _overlap = Parameter(this, "sheet.corner.overlap", spec.overlap, Math.NEGATIVE_INFINITY, false,
      Math.POSITIVE_INFINITY, ParameterKind.Length);
    _reliefSize = Parameter(this,
      "sheet.corner.relief-size",
      spec.reliefSize,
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
      {
        join: join,
        gap: gap.value,
        overlap: overlap.value,
        relief: relief,
        reliefSize: reliefSize.value
      },
      "feature:" + id.toInt() + ":corner");
  }
}
