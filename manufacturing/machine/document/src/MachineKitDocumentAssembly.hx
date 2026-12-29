package materia.machine.document;

import materia.cad.modeling.AssemblyModel;
import materia.cad.parametric.DefinitionEvaluatorRegistry;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.PlacementFrames;

/** Adds a document instance and its named connector outputs to a kinematics assembly. */
class MachineKitDocumentAssembly {
  public static function add(model:AssemblyModel, id:String, instance:InstanceElement):Void {
    final definition = instance.document.definition(instance.definitionId);
    model.add(id, PlacementFrames.toAssemblyFrame(instance.document.worldPlacement(instance)));
    for (name in instance.connectorNames()) {
      model.connector(id,
        name,
        PlacementFrames.toAssemblyFrame(DefinitionEvaluatorRegistry.connector(definition, instance, name)));
    }
  }
}
