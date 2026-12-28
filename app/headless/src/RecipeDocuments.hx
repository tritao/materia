package app.headless;

import cadkit.parametric.Document;
import machinekit.document.MachineKitRecipes;
import machinekit.extrusion.ExtrusionComponents;

/** Encodes, decodes and reconciles the MachineKit recipe a project document carries. */
class RecipeDocuments {
  public static function encode(recipe:Null<Document>):Null<String>
    return recipe == null ? null : MachineKitRecipes.encode(recipe);

  public static function decode(text:Null<String>):Null<Document> {
    if (text == null) return null;
    ExtrusionComponents.registerDefault();
    return MachineKitRecipes.decode(text);
  }

  /** Carries the edits of a saved recipe over to a freshly generated one. */
  public static function reconcile(freshText:String, savedText:String, diagnostics:Array<String>):{
    text:String,
    changed:Bool
  } {
    ExtrusionComponents.registerDefault();
    return MachineKitRecipes.reconcile(freshText, savedText, diagnostics);
  }
}
