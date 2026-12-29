package materia.cad.parametric.features;

import materia.cad.Shape;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.ParametricError;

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
