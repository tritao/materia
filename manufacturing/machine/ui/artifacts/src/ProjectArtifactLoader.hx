package app.headless;

import materia.cad.modeling.CompiledAssembly;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches.PreparedSceneCacheContext;
import std.bytes.Bytes;

class ProjectArtifactLoader extends app.headless.pipeline.ProjectArtifactLoader<CompiledAssembly> {
  public function new(validation:SceneArtifactValidation, ?cache:PreparedSceneCacheContext,
      ?programReader:(String) -> Bytes) {
    super(MachineArtifacts(), validation, cache, programReader);
  }
}
