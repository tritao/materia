package cadkit.parametric.features;

import cadkit.Shape;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.ParametricError;

/** Self-contained imported STEP source retained as authored document data. */
class ImportedShapeFeature extends Feature {

  public function new(public final stepText:String) {
    super();
    if (stepText == null
      || stepText.trim() == "") {
      throw ParametricError("imported STEP text must not be empty");
    }
  }

  override public function serializationType():String return "imported-step";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    final imported = Shape.importStepText(stepText);
    try {
      context.checkCancelled();
      return EvaluationResult.fromShape(imported);
    } catch (error:Exception) {
      imported.close();
      throw error;
    }
  }
}
