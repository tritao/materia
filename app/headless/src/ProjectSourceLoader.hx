package app.headless;

import app.headless.MateriaProjectRunner.ProjectExecutionRequirement;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.ScenePaths;
import materia.project.FileAccess;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.scene.PreparedSceneCaches;
import materia.project.scene.ProjectLoadControl;
import std.bytes.Bytes;

/** Selects the artifact producer. Shared materialization never interprets source paths. */
class ProjectSourceLoader {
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

  /** Paths have already been checked by SceneArtifactProgram; bound reads before allocating. */
  public static function programReader(artifactPath:String):(String) -> Bytes {
    final parent = std.fs.Path.of(FileAccess.canonical(artifactPath).toString()).parent();
    final root = parent?.toString() ?? "";
    return function(relative:String):Bytes {
      final path = root + "/" + relative;
      final metadata = switch std.fs.Files.metadata(path) {
        case Ok(m): m;
        case Err(_): null;
      };
      if (metadata == null || metadata.isDirectory() || metadata.size.toFloat() > materia.project.SceneArtifactProgram
        .MAX_BYTES) {
        throw "Machining program is missing or too large: " + relative;
      }
      return FileAccess.read(path);
    };
  }

  public static function load(path:String,
      ?recipeDocument:String, ?control:ProjectLoadControl, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot,
      ?validators:Array<SceneArtifactExtensionValidator>):GeneratedAssemblyScene {
    if (!isPrebuilt(path))
      return MateriaProjectRunner.loadProject(path, recipeDocument, control, variantId, snapshot, validators);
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
    final generated = ProjectArtifactLoader(PreparedSceneCaches.current(), programReader(path), validators).load(bytes,
      control);
    if (variantId != null && generated.projectVariant
      != variantId) {
      throw "A prebuilt artifact cannot select a different source project variant";
    }
    return generated;
  }
}
