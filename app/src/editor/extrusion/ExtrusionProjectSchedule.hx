package app.editor.extrusion;

import app.project.ProjectDocumentSession;
import machinekit.document.MachineKitRecipes;
import machinekit.extrusion.ExtrusionSchedule;

/** Live authored extrusion parts plus present generated MachineKit occurrences.
 * Meshes and other objects without a component recipe are counted, never guessed.
 */
class ExtrusionProjectSchedule {
  public final schedule:ExtrusionSchedule = ExtrusionSchedule();
  public private(set) var unitemized:Int = 0;

  public function new(session:ProjectDocumentSession) {
    final scene = session.scene;
    final included:Map<String, Bool> = [];
    for (item in scene.items()) {
      final model = scene.extrusionPlacement.model(item.id);
      if (model == null) {
        if (item.kind == "cad-step") {
          final imported = scene.cadSession(item.id).model;
          if ((imported is cadkit.ui.CadImportedModel)) {
            final product = machinekit.ui.CadExtrusionModel.readSupplierProduct(imported);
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
    final recipe = session.recipeDocument;
    if (recipe != null) {
      for (element in recipe.allElements()) {
        if (!(element is cadkit.parametric.InstanceElement)) continue;
        final occurrence = element.property("machinekit.occurrence");
        if (occurrence == null) continue;
        final id = "project:" + '${occurrence.value}';
        if (scene.object(id) == null || included.exists(id)) continue;
        final component = MachineKitRecipes.component(element);
        var supplier:Null<machinekit.catalog.MotedisCatalog.MotedisProduct> = null;
        final member = component as? machinekit.extrusion.ExtrusionMember;
        if (member != null) {
          supplier =
            machinekit.extrusion.SupplierExtrusions.productForPartId("profile:" + member.section.spec.designation);
        }
        schedule.add(component, supplier);
        included.set(id, true);
      }
    }
    for (item in scene.items()) {
      if (!included.exists(item.id)) unitemized++;
    }
  }
}
