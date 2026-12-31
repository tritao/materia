package materia.cad.scene;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.CompiledAssembly;

/** A freshly decoded artifact can transfer its definition. A saved edit can reuse an existing model. */
class CadArtifactAssembly {
  public static function evaluate(definition:AssemblyDefinition, state:Null<AssemblyStateRecord>,
      previous:Null<CompiledAssembly>, takeOwnership:Bool):AssemblyState {
    if (takeOwnership) {
      final initial = state == null
        ? null : AssemblyDefinitionFlattener.flattenState(definition, state);
      return AssemblyState.fromModel(CompiledAssembly.takeOwnership(definition), initial);
    }
    return previous != null && previous.definition == definition
      ? AssemblyState.fromModel(previous, state) : AssemblyState(definition, state);
  }
}
