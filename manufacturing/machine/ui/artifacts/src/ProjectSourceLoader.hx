package app.headless;

import app.headless.MateriaProjectRunner.ProjectExecutionRequirement;
import app.headless.pipeline.ProjectSourceLoader as PipelineProjectSourceLoader;
import app.persistence.ProjectManifestSnapshot;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.ProjectLoadControl;
import std.bytes.Bytes;

class ProjectSourceLoader {
  public static function programReader(path:String):(String) -> Bytes return MachineArtifacts().programReader(path);
  public static function isPrebuilt(path:String):Bool return PipelineProjectSourceLoader.isPrebuilt(path);
  public static function executionRequirement(path:String, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):ProjectExecutionRequirement return PipelineProjectSourceLoader.executionRequirement(path,
    variantId, snapshot);
  public static function load(path:String, validation:SceneArtifactValidation,
      ?recipeDocument:String, ?control:ProjectLoadControl, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):GeneratedAssemblyScene return PipelineProjectSourceLoader(MachineArtifacts())
    .load(path, validation, recipeDocument, control, variantId,
    snapshot);
}
