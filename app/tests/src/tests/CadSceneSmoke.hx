package tests;

import app.persistence.SceneCodec;
import materia.cad.ui.SceneCadAdapter;
import app.scene.EditorScene;
import app.scene.EditorScene.EditorSceneObject;
import app.scene.EditorSceneTree;
import materia.cad.Shape;
import materia.cad.scene.CadPlateModel;
import materia.cad.scene.CadSceneGeometry;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import materia.scene.Scene;

class CadSceneSmoke {
  public static function main():Int {
    final scene = Scene.create();
    try {
      final geometry = scene.createGeometry();
      scene.setGeometryData(geometry, CadSceneGeometry.mountingPlate(0.08, 0.05, 0.006, 0.012));
      final editor = EditorScene();
      if (!SceneCadAdapter.of(editor).createMountingPlate() || editor.pick(0.0,
        0.0) != "scene" || editor.pick(0.03, 0.0) == "scene" || editor.pickRay(0.0,
        0.0,
        1.0,
        0.0,
        0.0,
        -1.0) != "scene" || editor.pickRay(0.03,
        0.0,
        1.0,
        0.0,
        0.0,
        -1.0) != editor.selectedId) {
        throw "CAD mesh picking does not match the through-hole";
      }
      final plate = editor.object(editor.selectedId);
      var hole:Null<PropertyDescriptor> = null;
      if (plate == null || plate.cadGraph == null) throw "CAD plate did not retain its feature graph";
      for (property in editor.properties()) {
        if (property.label == "Hole diameter") hole = property;
      }
      if (hole == null) throw "CAD plate parameters are missing from the inspector";
      final binding = PropertyBinding(hole, CommandContext(editor.document, [editor.selectedId]));
      switch binding.apply(PropertyValue.Float(0.016)) {
        case Applied:
        default:
          throw "CAD parameter edit was not applied";
      }
      final changedPlate = editor.object(editor.selectedId);
      if (changedPlate == null || changedPlate.cadGraph == null) throw "CAD plate disappeared after recompute";
      final changedGraph = SceneCadAdapter.of(editor).currentCadGraph(editor.selectedId);
      final changed = CadPlateModel.decode(changedGraph);
      if (Math.abs(changed.parameters().holeDiameter - 0.016)
        > 0.000000001) {
        throw "CAD recompute lost the edited diameter";
      }
      changed.close();
      final guarded = CadPlateModel.decode(changedGraph);
      final beforeFailure = guarded.encode();
      var failed = false;
      try guarded.setMetres(CadPlateModel.HOLE_DIAMETER, 0.0) catch (_:Exception) failed = true;
      if (!failed
        || guarded.encode() != beforeFailure) {
        throw "Failed CAD recompute did not retain the last valid graph";
      }
      guarded.close();
      if (!editor.document.undo()) throw "CAD parameter edit was not undoable";
      final undonePlate = editor.object(editor.selectedId);
      if (undonePlate == null || undonePlate.cadGraph == null) throw "CAD plate disappeared after undo";
      final undone = CadPlateModel.decode(SceneCadAdapter.of(editor).currentCadGraph(editor.selectedId));
      if (Math.abs(undone.parameters().holeDiameter - 0.012) > 0.000000001) throw "CAD undo did not restore the graph";
      undone.close();
      if (!editor.document.redo()) throw "CAD parameter edit was not redoable";
      final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(editor, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      var restoredPlate:Null<EditorSceneObject> = null;
      for (item in reopened.items()) {
        if (item.kind == "cad-plate") restoredPlate = item;
      }
      if (restoredPlate == null || restoredPlate.cadGraph == null) throw "CAD plate disappeared after reopen";
      final restored = CadPlateModel.decode(SceneCadAdapter.of(reopened).currentCadGraph(restoredPlate.id));
      if (Math.abs(restored.parameters().holeDiameter - 0.016)
        > 0.000000001) {
        throw "CAD graph did not survive save/reopen";
      }
      restored.close();
      reopened.dispose();
      final plateId = editor.selectedId;
      final dirtyBeforeFacePick = editor.document.isDirty;
      if (editor.selectAtRay(0.025, 0.0, 1.0, 0.0,
        0.0, -1.0) != plateId || editor.selectedCadFaceIndex < 0) {
        throw "CAD top face was not selected by mesh picking";
      }
      if (editor.document.isDirty != dirtyBeforeFacePick) throw "Face selection changed document history";
      final featureCount = SceneCadAdapter.of(editor).cadFeatureNames(plateId).length;
      final hierarchy = EditorSceneTree(editor);
      if (hierarchy.childCount(plateId) != featureCount || !editor.selectTreeKey(hierarchy.childKeyAt(plateId,
        0)) || editor.selectedId != plateId) {
        throw "CAD hierarchy did not expose selectable feature nodes";
      }
      editor.selectAtRay(0.025, 0.0, 1.0, 0.0, 0.0, -1.0);
      if (!SceneCadAdapter.of(editor).addHoleOnSelectedFace(0.008)
        || SceneCadAdapter.of(editor).cadFeatureNames(plateId).length != featureCount + 2 || editor.pick(0.025,
        0.0) != "scene") {
        throw "Face operation did not cut the selected location";
      }
      if (editor.selectedCadFaceIndex < 0) throw "Selected face did not remap after recompute";
      if (!editor.document.undo() || editor.pick(0.025,
        0.0) != plateId) {
        throw "Undo did not restore the plate before the face operation";
      }
      if (!editor.document.redo() || editor.pick(0.025,
        0.0) != "scene") {
        throw "Redo did not restore the face operation";
      }
      final withHole = EditorScene(SceneCodec.decode(SceneCodec.encode(editor, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      if (withHole.pick(0.025, 0.0) != "scene") throw "Added face hole did not survive reopen";
      withHole.dispose();
      editor.setDimensions(plateId, 0.09, 0.05, 0.006);
      if (editor.pick(0.025, 0.0) != "scene") throw "Added hole was lost when plate dimensions changed";
      if (!editor.duplicateSelected()) throw "CAD plate duplication failed";
      final duplicate = editor.object(editor.selectedId);
      if (duplicate == null || duplicate.cadGraph == null
        || SceneCadAdapter.of(editor).cadFeatureNames(duplicate.id).length
        != featureCount + 2) {
        throw "CAD plate duplicate lost its feature sequence";
      }
      editor.select(plateId);
      final stepPath = std.fs.Files.workingDirectory().toString() + "/cad-plate-smoke.step";
      SceneCadAdapter.of(editor).exportSelectedCad(stepPath);
      final imported = Shape.importStep(stepPath);
      if (imported.volume() <= 0) throw "STEP export did not contain a solid";
      imported.close();
      if (std.fs.Files.delete(stepPath) is Err(error)) {
        throw 'Could not delete $stepPath: ${error.describe()}';
      }
      editor.dispose();
      println("CAD SceneKit mesh smoke passed");
      scene.dispose();
      return 0;
    } catch (error:Exception) {
      scene.dispose();
      println("CAD SceneKit mesh smoke failed: " + '$error');
      return 1;
    }
  }
}
