import materia.assembly.AssemblyDefinition;
import materia.project.SceneArtifact.SceneArtifactData;

/** The assembly every reference-arm scene must carry; a plain mesh scene has none and is refused. */
class SceneDefinitions {
  public static function of(scene:SceneArtifactData):AssemblyDefinition {
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Reference-arm scene has no assembly definition";
    return definition;
  }
}
