package machinekit.recipe.ui;

import app.core.project.DocumentSessionSurface;
import app.core.project.HxonDocumentOpener;
import app.core.project.HxonDocumentOpener.HxonOpenContext;
import app.core.project.HxonDocumentOpener.HxonProjectOwner;
import machinekit.recipe.ui.RecipeHostSurface.RecipeDesignSurface;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;

/**
 * Narrow session hook allowing `RecipeDocumentOpeners` to adapt an opaque `HxonProjectOwner`
 * without coupling `machinekit.recipe.ui` to `app.persistence.DesignProject`.
 */
interface RecipeOpenHost extends DocumentSessionSurface {
  public function recipeDesignFor(owner:Null<HxonProjectOwner>):Null<RecipeDesignSurface>;
}

/** HXON document opener for mechanical recipe assemblies owned by `machinekit.recipe.ui`. */
class RecipeDocumentOpeners {
  public static function mechanicalOpener():HxonDocumentOpener return MechanicalRecipeDocumentOpener();
}

private class MechanicalRecipeDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "mechanical-recipe";
  public function matches(context:HxonOpenContext):Bool
    return context.rootKind == "assembly" || context.rootKind == "components";
  public function open(context:HxonOpenContext):Void {
    if (!(context.session is RecipeSessionSurface) || !(context.session is RecipeOpenHost)) {
      throw Exception("Session does not support mechanical recipe documents");
    }
    ProjectRecipeController.openMechanical(context.session, context.absolute, context.document, context.parts,
      owner: context.session.recipeDesignFor(context.owner));
  }
}
