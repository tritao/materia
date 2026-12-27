package cadkit.sheetmetal;

import cadkit.parametric.EvaluationContext;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import materialkit.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** A rip names a permanent bend identity and cuts its child-side seam without removing strip material. */
class SheetRipFeature extends SheetFeature implements SheetGraphEvaluator {
  public function new(public final source:SheetFeature, public final bend:Int) {
    super(source.identityLedger());
    if (bend <= 0) throw SheetDiagnosis("sheet.missing-bend", "A rip requires a positive bend identity");
    setEvaluator(this);
  }
  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }
  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }
  override public function serializationType():String {
    return "sheet-rip";
  }
  public function buildSheet(context:EvaluationContext):Sheet {
    final graph = source.sheetForEvaluation(context);
    graph.rip(bend);
    return graph;
  }
}
