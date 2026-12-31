package app.headless.pipeline;

import app.headless.pipeline.MateriaProjectRunner.ProjectExecutionRequirement;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.ScenePaths;
import materia.project.FileAccess;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import materia.project.scene.ProjectLoadControl;

/** Selects the artifact producer. Shared materialization never interprets source paths. */
class ProjectSourceLoader<Model> {
  public function new(private final contributors:ProjectContributors<Model>) {}
  public static function isPrebuilt(path:String):Bool return ScenePaths.isPrebuilt(path);

  public static function executionRequirement(path:String, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):ProjectExecutionRequirement {
    if (!isPrebuilt(path)) return MateriaProjectRunner.executionRequirement(path, variantId, snapshot);
    return {
      kind: "prebuilt-artifact",
      projectPath: FileAccess.canonical(path).toString(),
      entrypoint: "",
      module: "",
      reconcilesSavedRecipe: false
    };
  }

  public function load(path:String, validation:SceneArtifactValidation,
      ?recipeDocument:String, ?control:ProjectLoadControl, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):GeneratedAssemblyScene<Model> {
    if (!isPrebuilt(path)) {
      return MateriaProjectRunner(contributors).loadProject(path, validation, recipeDocument, control, variantId,
        snapshot);
    }
    if (recipeDocument
      != null) {
      throw "A prebuilt project cannot regenerate its geometry; open its source project to edit the recipe";
    }
    if (control != null) {
      control.throwIfCancelled();
      control.phase("Reading the artifact");
    }
    final metadata = switch std.fs.Files.metadata(path) {
      case Ok(m): m;
      case Err(_): null;
    };
    if (metadata == null
      || metadata.isDirectory()
      || metadata.size.toFloat() > 150000000) {
      throw "Project artifact is missing or too large";
    }
    final bytes = FileAccess.read(path);
    final generated = ProjectArtifactLoader(contributors, validation, PreparedSceneCaches.current(),
      contributors.programReader(path)).load(bytes,
      control);
    if (variantId != null && generated.projectVariant
      != variantId) {
      throw "A prebuilt artifact cannot select a different source project variant";
    }
    return generated;
  }
}
