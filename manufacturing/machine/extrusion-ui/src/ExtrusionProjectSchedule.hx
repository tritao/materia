package materia.machine.extrusion.ui;

import materia.cad.parametric.Document;
import materia.machine.document.MachineKitRecipes;
import materia.machine.extrusion.ExtrusionSchedule;
import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurface;

/** Live authored extrusion parts plus present generated MachineKit occurrences.
 * Meshes and other objects without a component recipe are counted, never guessed.
 */
class ExtrusionProjectSchedule {
  public final schedule:ExtrusionSchedule = ExtrusionSchedule();
  public private(set) var unitemized:Int = 0;

  public function new(scene:ExtrusionSceneSurface, ?recipe:Document) {
    final included:Map<String, Bool> = [];
    final items = scene.sceneItems();
    final placement = scene.extrusionPlacementRef();
    for (item in items) {
      final model = placement.model(item.id);
      if (model == null) {
        if (item.kind == "cad-step") {
          final imported = scene.cadModelFor(item.id);
          if ((imported is materia.cad.ui.CadImportedModel)) {
            final product = CadExtrusionModel.readSupplierProduct(imported);
            if (product != null) {
              schedule.addSupplierProduct(product);
              included.set(item.id, true);
            }
          }
        }
        continue;
      }
      schedule.add(model.component(), model.supplierProduct());
      included.set(item.id, true);
    }
    if (recipe != null) {
      for (element in recipe.allElements()) {
        if (!(element is materia.cad.parametric.InstanceElement)) continue;
        final occurrence = element.property("machinekit.occurrence");
        if (occurrence == null) continue;
        final id = "project:" + '${occurrence.value}';
        if (scene.sceneObject(id) == null || included.exists(id)) continue;
        final component = MachineKitRecipes.component(element);
        var supplier:Null<materia.machine.catalog.MotedisCatalog.MotedisProduct> = null;
        final member = component as? materia.machine.extrusion.ExtrusionMember;
        if (member != null) {
          supplier =
            materia.machine.extrusion.SupplierExtrusions.productForPartId("profile:" + member.section.spec.designation);
        }
        schedule.add(component, supplier);
        included.set(id, true);
      }
    }
    for (item in items) {
      if (!included.exists(item.id)) unitemized++;
    }
  }
}
