package materia.machine.ui;

import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import app.headless.ProjectMaterializer.SavedRecipeReconciler;
import app.headless.SceneArtifactValidators;
import materia.cad.parametric.Document;
import materia.machine.document.MachineKitRecipes;
import materia.machine.extrusion.ExtrusionComponents;
import materia.machine.extrusion.ExtrusionFrameSettings;
import materia.project.SceneArtifact;

/** Encodes, decodes and reconciles the MachineKit recipe a project document carries. */
class RecipeDocuments {
  public static function encode(recipe:Null<Document>):Null<String>
    return recipe == null ? null : MachineKitRecipes.encode(recipe);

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
    return {applyFrameOverride: (generated: GeneratedAssemblyScene, savedRecipe: String) -> {
      if (generated.assemblyDefinition == null
        || generated.assemblyDefinition.id != "rectangular-extrusion-frame") {
        return generated;
      }
      final frameRecipe = decode(savedRecipe);
      if (frameRecipe == null) return generated;
      try {
        final settings = ExtrusionFrameSettings.read(frameRecipe);
        final next = settings != null
          ? ProjectArtifactLoader(SceneArtifactValidators.validation())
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
