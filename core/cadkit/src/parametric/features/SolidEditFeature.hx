package cadkit.parametric.features;

import cadkit.ir.SolidEdit;
import cadkit.ir.SolidEdit.SolidEdits;
import cadkit.parametric.Document;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureGraph;
import cadkit.parametric.FeatureId;
import cadkit.parametric.ParametricError;
import cadkit.parametric.SelectionRecipe;
import std.collections.ReadonlyArray;

/** Applies a `SolidEdit` to a source solid, with the FeatureGraph op that a lowered part uses for it. */
class SolidEditFeature extends Feature {
  /** The edges of a variable fillet; every edge when there is none. */
  public final selection:Null<SelectionRecipe>;

  public function new(public final source:Feature, public final edit:SolidEdit, ?selection:SelectionRecipe) {
    super();
    if (selection != null && (selection.kind != "edge" || !edit.match(VariableFillet(_))))
      throw ParametricError("only a variable fillet takes an edge selection");
    this.selection = selection;
  }

  override public function serializationType():String return "solidEdit";

  override public function dependencies():Array<FeatureId> return [source.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final solid = context.shape(source);
    final picks = selection?.indices(solid);
    return EvaluationResult.named(FeatureGraph.executeOn(solid,
      SolidEdits.blueprint(Document.tagOf(this), FeatureGraph.INPUT_ID, edit, picks)));
  }
}
