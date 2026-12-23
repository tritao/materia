package app;

import app.MateriaProjectRunner.ProjectExecutionRequirement;
import std.bytes.Bytes;

/** Selects the artifact producer. Shared materialization never interprets source paths. */
class ProjectSourceLoader {
  public static function isPrebuilt(path:String):Bool return path.toLowerCase().endsWith(".mtrg");

  public static function executionRequirement(path:String, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):ProjectExecutionRequirement {
    if (!isPrebuilt(path)) return MateriaProjectRunner.executionRequirement(path, variantId, snapshot);
    return {
      kind: "prebuilt-artifact",
      projectPath: std.fs.Files.canonical(path).unwrap().toString(),
      entrypoint: "",
      module: "",
      reconcilesSavedRecipe: false
    };
  }

  /** Paths have already been checked by SceneArtifactProgram; bound reads before allocating. */
  public static function programReader(artifactPath:String):String->Bytes {
    var parent = std.fs.Path.of(std.fs.Files.canonical(artifactPath).unwrap().toString()).parent();
    var root = parent == null ? "" : parent.toString();
    return function(relative:String):Bytes {
      var path = root + "/" + relative;
      var metadata = switch std.fs.Files.metadata(path) {
        case Ok(m): m;
        case Err(_): null;
      };
      if (metadata == null || metadata.isDirectory() || metadata.size.toFloat() > materia.project.SceneArtifactProgram
        .MAX_BYTES) throw "Machining program is missing or too large: " + relative;
      return std.fs.Files.read(path).unwrap();
    };
  }

  public static function load(path:String,
      ?recipeDocument:String, ?control:ProjectLoadControl, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):GeneratedAssemblyScene {
    if (!isPrebuilt(path)) return MateriaProjectRunner.loadProject(path, recipeDocument, control, variantId, snapshot);
    if (recipeDocument
      != null) throw "A prebuilt project cannot regenerate its geometry; open its source project to edit the recipe";
    if (control != null) {
      control.throwIfCancelled();
      control.phase("Reading the artifact");
    }
    var metadata = switch std.fs.Files.metadata(path) {
      case Ok(m): m;
      case Err(_): null;
    };
    if (metadata == null
      || metadata.isDirectory()
      || metadata.size.toFloat() > 150000000) throw "Project artifact is missing or too large";
    var bytes = std.fs.Files.read(path).unwrap();
    var generated = new ProjectArtifactLoader(PreparedSceneCaches.current(), programReader(path)).load(bytes, control);
    if (variantId != null && generated.projectVariant
      != variantId) throw "A prebuilt artifact cannot select a different source project variant";
    return generated;
  }
}
