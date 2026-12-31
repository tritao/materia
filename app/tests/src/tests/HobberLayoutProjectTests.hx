package tests;

import app.Present;
import app.project.ProjectDocumentSession;
import app.scene.EditorScene.EditorSceneObject;
import materia.cad.parametric.InstanceElement;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.extrusion.ui.ExtrusionFrameEditing;
import materia.machine.extrusion.ui.RecipeDocuments;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;

/**
 * The hobber's layout inputs edited as an editor user would: on the X carriage's recipe, through the project session.
 * Editing the carriage thickness and the bed rail centre restages the whole machine; undo and redo move between the
 * layouts; a saved project reopens with its overrides; an input out of range is refused, named, and the scene keeps
 * its geometry.
 */
class HobberLayoutProjectTests {
  static inline final OCCURRENCE = "machine/Xbridge";
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function layout(session:ProjectDocumentSession):InstanceElement {
    final recipe = RecipeDocuments.of(session);
    if (recipe == null) throw "the hobber project has no recipe document";
    for (element in recipe.allElements()) {
      final identity = element.property("machinekit.occurrence");
      if (element.kind == "instance" && identity != null && identity.value == OCCURRENCE) {
        return cast(element,
          InstanceElement);
      }
    }
    throw 'no recipe instance on $OCCURRENCE';
  }

  static function snapshot(session:ProjectDocumentSession, id:String):String {
    final found = session.scene.object("project:" + id);
    if (found == null) throw 'the scene has no "$id"';
    final object:EditorSceneObject = found;
    return Present.of(object.meshSnapshot);
  }

  public static function main():Int {
    try {
      run();
      println('Hobber layout project: $checks checks passed');
      return 0;
    } catch (error:Exception) {
      println('Hobber layout project failed: $error');
      return 1;
    }
  }

  static function run():Void {
    if (!OptionalAssets.requireVallder("HobberLayoutProjectTests")) return;
    final manifest = TestPaths.of("machines/flexspline-hobber/materia.project.hxon");
    final generated = MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
    check(generated.recipeDocument != null, "the hobber scene carries its layout recipe");
    final session = ProjectDocumentSession();
    final destination = "/tmp/materia-hobber-layout-" + std.process.Environment.id() + ".materia.json";
    session.openGeneratedScene(generated.objects, {
      manifestPath: manifest,
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument
    });
    final carriage = layout(session);
    check(carriage.resolved("xCarriageThickness") == 20 && carriage.resolved("bedRailCentre") == 220,
      "the reference layout is the default");
    final plate = snapshot(session, OCCURRENCE);
    final rail = snapshot(session, "machine/railXLeft");

    ExtrusionFrameEditing.require(session).applyRecipeEdit("Carriage thickness",
      () -> carriage.setTypedOverride("xCarriageThickness", 25.0));
    check(layout(session).resolved("xCarriageThickness") == 25, "the carriage thickness is edited");
    final thicker = snapshot(session, OCCURRENCE);
    check(thicker != plate, "a thicker carriage is rebuilt");
    ExtrusionFrameEditing.require(session).applyRecipeEdit("Bed rail centre",
      () -> layout(session).setTypedOverride("bedRailCentre", 230.0));
    check(snapshot(session, "machine/railXLeft") != rail || snapshot(session, OCCURRENCE) != thicker,
      "moving the bed rails restages the machine");

    session.scene.document.undo();
    check(layout(session).resolved("bedRailCentre") == 220 && snapshot(session, OCCURRENCE) == thicker,
      "undo restores the rail centre");
    session.scene.document.redo();
    check(layout(session).resolved("bedRailCentre") == 230, "redo moves the rails again");

    final before = snapshot(session, OCCURRENCE);
    var refused:Null<String> = null;
    try {
      ExtrusionFrameEditing.require(session).applyRecipeEdit("Bed rail centre",
        () -> layout(session).setTypedOverride("bedRailCentre", 400.0));
    } catch (error:Exception) {
      refused = '$error';
    }
    check(refused != null && refused.contains("bedRailCentre"),
      "an input out of range is refused by name: " + refused);
    check(layout(session).resolved("bedRailCentre") == 230 && snapshot(session, OCCURRENCE) == before,
      "a refused edit keeps the layout and the geometry");

    session.save(destination);
    check(std.fs.Files.readText(destination).unwrap().contains("recipeDocument"),
      "the saved project keeps the layout recipe");
    session.open(destination);
    final reopened = layout(session);
    check(reopened.resolved("xCarriageThickness") == 25 && reopened.resolved("bedRailCentre") == 230,
      "the reopened project keeps its layout overrides");
    check(snapshot(session, OCCURRENCE) == before, "the reopened machine is the edited one");
    std.fs.Files.delete(destination).unwrap();
  }
}
