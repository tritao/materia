package app.core.project;

import app.core.workbench.ExtensionSlots.ExtensionKey;

/** The editable recipe that a generated project document carries, owned by the kit that decodes it. */
interface DocumentRecipe {
  /** The saved form of the recipe. */
  public function encode():String;
  public function close():Void;
}

/** Decodes saved recipes. A kit registers one in `session.extensions`; without it a document keeps no recipe. */
interface DocumentRecipeDecoder {
  public function decode(text:String):DocumentRecipe;
}

/** Extension slot of a document's `DocumentRecipeDecoder`. */
class DocumentRecipeDecoders {
  public static final KEY = ExtensionKey<DocumentRecipeDecoder>("project.recipe-decoder",
    raw -> raw as? DocumentRecipeDecoder);
}
