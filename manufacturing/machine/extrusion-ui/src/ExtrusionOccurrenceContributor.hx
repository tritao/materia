package materia.machine.extrusion.ui;

import app.core.project.AssemblyOccurrenceContributor;
import app.core.project.DocumentSessionSurface;
import app.core.ui.SceneSurface;
import haxeon.ui.properties.PropertyDescriptor;
import materia.cad.parametric.InstanceElement;
import materia.cad.ui.RecipeInstanceInputs.RecipeInstanceInputSlots;
import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;

/** Extrusion frames as assembly occurrences: their placement targets, frame settings, and recipe inputs. */
class ExtrusionOccurrenceContributor implements AssemblyOccurrenceContributor {
  public function new(final session:DocumentSessionSurface) {}

  public function configureScene(scene:SceneSurface):Void {
    final frame = ExtrusionFrameEditing.of(session);
    final extrusion = extrusionScene(scene);
    if (frame != null && extrusion != null) extrusion.extrusionTargetProvider = id -> frame.extrusionTarget(id);
  }

  public function occurrenceProperties(occurrenceId:Null<String>):Array<PropertyDescriptor> {
    final frame = ExtrusionFrameEditing.of(session);
    if (frame == null) return [];
    if (frame.extrusionFrameSettings() != null) return ExtrusionFrameEditing.properties(frame);
    final recipe = frame.recipeDocument;
    final inputs = session.extensions.get(RecipeInstanceInputSlots.KEY);
    if (inputs != null && recipe != null && occurrenceId != null) {
      for (element in recipe.allElements()) {
        final identity = element.property("machinekit.occurrence");
        if (!(element is InstanceElement) || identity == null || identity.value != occurrenceId) continue;
        return inputs.instanceInputs(element, (label, change) -> _ = frame.applyRecipeEdit(label, change));
      }
    }
    return [];
  }

  public function assemblyInstalled(scene:SceneSurface):Void {
    extrusionScene(scene)?.refreshExtrusionMates();
  }

  static function extrusionScene(scene:SceneSurface):Null<EditorExtrusionScene>
    return scene.extensions.get(ExtrusionSceneSurfaces.KEY) as? EditorExtrusionScene;
}
