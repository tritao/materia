package materia.cad.parametric.features;

import materia.cad.parametric.ElementReference;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.ParametricError;

/** Materializes one named definition output at an instance's local placement. */
class DefinitionOutputFeature extends Feature {

  public function new(public final instance:ElementReference, public final outputName:String) {
    super();
    if (instance == null) throw ParametricError("definition output requires an instance");
    if (outputName == null
      || outputName.trim() == "") {
      throw ParametricError("definition output name must not be empty");
    }
  }

  override public function serializationType():String return "definition-output";

  override public function elementDependencies():Array<String> return [instance.elementId.value];

  override public function elementReferences():Array<ElementReference> return [instance];

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final typed = context.owner().resolveElement(instance) as? InstanceElement
      ?? throw ParametricError("definition output reference is not an instance: " + instance.elementId.value);
    final local = context.owner().definitionOutput(typed, outputName);
    return EvaluationResult.fromShape(typed.localPlacement.location.apply(local));
  }
}
