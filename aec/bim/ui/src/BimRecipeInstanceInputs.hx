package materia.bim.ui;

import haxeon.ui.properties.PropertyDescriptor;
import materia.cad.parametric.InstanceElement;
import materia.cad.ui.RecipeInstanceInputs;

/** Offers the BIM inspector's instance inputs to other kits. */
class BimRecipeInstanceInputs implements RecipeInstanceInputs {
  public function new() {}

  public function instanceInputs(instance:InstanceElement,
      apply:(label:String, change:() -> Void) -> Void):Array<PropertyDescriptor>
    return BimInspectorDescriptors.forInstanceInputs(instance, (label, change, _) -> apply(label, change));
}
