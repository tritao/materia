package materia.cad.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.properties.PropertyDescriptor;
import materia.cad.parametric.InstanceElement;

/** Editable inputs of a recipe's definition instances, offered to kits that show instances outside their workbench. */
interface RecipeInstanceInputs {
  /** The inputs of `instance`; an edit hands its change to `apply`, which records it. */
  public function instanceInputs(instance:InstanceElement,
      apply:(label:String, change:() -> Void) -> Void):Array<PropertyDescriptor>;
}

/** Extension slot of a document session for `RecipeInstanceInputs`. */
class RecipeInstanceInputSlots {
  public static final KEY = ExtensionKey<RecipeInstanceInputs>("cad.recipe-instance-inputs",
    raw -> raw as? RecipeInstanceInputs);
}
