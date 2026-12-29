package materia.machine.ui;

import app.core.workbench.DocumentLifecycleContributor;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;

/** Checks the manufacturing records of the scene artifacts a session loads. */
class MachiningDocumentLifecycle implements DocumentLifecycleContributor {
  public function new() {}

  public function artifactValidators():Array<SceneArtifactExtensionValidator> return SceneArtifactValidators.all();
}
