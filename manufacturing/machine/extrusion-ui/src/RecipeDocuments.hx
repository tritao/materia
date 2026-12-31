package materia.machine.extrusion.ui;

import app.core.project.DocumentRecipe.DocumentRecipeDecoder;
import app.core.project.DocumentRecipe;
import app.core.project.AssemblyDocumentSurface;
import materia.cad.parametric.Document;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.artifacts.MachineArtifacts.SavedRecipeReconciler;
import materia.machine.artifacts.SceneArtifactValidators;
import materia.machine.document.MachineKitRecipes;
import materia.machine.extrusion.ExtrusionComponents;
import materia.machine.extrusion.ExtrusionFrameSettings;
import materia.project.SceneArtifact;

/** Encodes, decodes and reconciles the MachineKit recipe a project document carries. */
class RecipeDocuments {
  public static function encode(recipe:Null<Document>):Null<String>
    return recipe == null ? null : MachineKitRecipes.encode(recipe);

  /** The machine recipe document that `session` carries, or null. */
  @:borrowed public static function of(session:AssemblyDocumentSurface):Null<Document>
    return (session.documentRecipe() as? MachineDocumentRecipe)?.document;

  public static function wrap(recipe:Null<Document>):Null<DocumentRecipe>
    return recipe == null ? null : MachineDocumentRecipe(recipe);

  public static function decode(text:Null<String>):Null<Document> {
    if (text == null) return null;
    ExtrusionComponents.registerDefault();
    return MachineKitRecipes.decode(text);
  }

  /** Forgets MachineKit recipe caches for `recipe` and closes it when non-null. */
  public static function forgetAndClose(recipe:Null<Document>):Void {
    if (recipe != null) {
      MachineKitRecipes.forget(recipe);
      recipe.close();
    }
  }

  /** Carries the edits of a saved recipe over to a freshly generated one. */
  public static function reconcile(freshText:String, savedText:String, diagnostics:Array<String>):{
    text:String,
    changed:Bool
  } {
    ExtrusionComponents.registerDefault();
    return MachineKitRecipes.reconcile(freshText, savedText, diagnostics);
  }

  /** Reconciler passed to `ProjectMaterializer.open` for MachineKit recipe and extrusion-frame projects. */
  public static function materializerReconciler():SavedRecipeReconciler {
    return {applyFrameOverride: (generated: MachineScene, savedRecipe: String) -> {
      if (generated.assemblyDefinition == null
        || generated.assemblyDefinition.id != "rectangular-extrusion-frame") {
        return generated;
      }
      final frameRecipe = decode(savedRecipe);
      if (frameRecipe == null) return generated;
      try {
        final settings = ExtrusionFrameSettings.read(frameRecipe);
        final next = settings != null
          ? MachineArtifacts.artifactLoader(SceneArtifactValidators.validation())
          .load(SceneArtifact.encode(settings.artifact())) : generated;
        MachineKitRecipes.forget(frameRecipe);
        frameRecipe.close();
        return next;
      } catch (failure:Exception) {
        MachineKitRecipes.forget(frameRecipe);
        frameRecipe.close();
        throw failure;
      }
    },
      reconcile: reconcile};
  }
}

/** A MachineKit recipe as the document session holds it. */
class MachineDocumentRecipe implements DocumentRecipe {
  public function new(public final document:Document) {}

  public function encode():String return MachineKitRecipes.encode(document);

  public function close():Void RecipeDocuments.forgetAndClose(document);
}

/** Decodes the MachineKit recipe of a project document. */
class MachineRecipeDecoder implements DocumentRecipeDecoder {
  public function new() {}

  public function decode(text:String):DocumentRecipe
    return MachineDocumentRecipe(RecipeDocuments.decode(text) ?? throw Exception("Missing machine recipe"));
}
