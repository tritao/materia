package tests;

import app.persistence.SceneCodec;
import app.scene.EditorScene;
import materia.cad.parametric.DocumentCodec;
import materia.cad.ui.SceneCadAdapter;

/** A recorded pendant plate opens as an editable CAD part whose history rows can be rolled back and forward. */
class CadTimelineEditorTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function depth(scene:EditorScene):Float {
    final item = scene.object("plate");
    if (item == null) throw "The plate object is missing";
    return item.depth;
  }
  public static function main():Int {
    run();
    return 0;
  }
  public static function run():Void {
    final recorded =
      materia.machine.hmi.pendant.PendantCaseDocument.plate(materia.machine.hmi.pendant.ReferencePendant.pendantCase());
    final graph = DocumentCodec.encode(recorded.document);
    recorded.document.close();
    final scene = EditorScene([materia.project.scene.SceneObjectData {
      id = "plate",
      label = "Face plate",
      type = "cad-part",
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = 0.114,
      height = 0.21,
      depth = 0.003,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.8,
      green = 0.8,
      blue = 0.8,
      visible = true,
      cadGraph = graph
    }]);
    {
      defer scene.dispose();
      final session = SceneCadAdapter.of(scene).cadSession("plate");
      final document = session.document;
      final count = document.featureCount();
      check(SceneCadAdapter.of(scene).cadFeatureCount("plate") == count && count > 100,
        "The plate's recorded history is its feature rows");
      var base = -1;
      var bosses = -1;
      for (index in 0...count) {
        final feature = document.featureAt(index);
        if (base < 0 && feature.label == "Face plate") base = index;
        if (bosses < 0 && feature.group == "Bosses") bosses = index;
      }
      check(base >= 0 && bosses > base, "The plate has a base step and later grouped steps");
      check(SceneCadAdapter.of(scene).cadFeatureNameAt("plate", base) == "Plate · Face plate",
        "A row shows its group and label");
      check(SceneCadAdapter.of(scene).cadFeatureNameAt("plate", bosses).startsWith("Bosses · "),
        "Grouped rows lead with their group");

      final undoCount = scene.document.history.undoCount;
      check(!SceneCadAdapter.of(scene).canRollForward() && !SceneCadAdapter.of(scene).canRollBackToSelectedFeature(),
        "Nothing to roll without a selected row");
      check(scene.selectTreeKey("plate:feature:" + base), "A history row can be selected");
      check(SceneCadAdapter.of(scene).canRollBackToSelectedFeature(), "A row before the end can be rolled back to");
      check(SceneCadAdapter.of(scene).rollBackToSelectedFeature(), "Rolling back succeeds");
      check(document.rollbackIndex == base && SceneCadAdapter.of(scene).canRollForward(),
        "The marker sits at the selected row");
      final rolledDepth = depth(scene);
      // Kernel bounds are slightly loose around the rounded corners, so compare with the 3 mm base by range.
      final shown = document.displayedFeature();
      check(shown != null && shown.label == "Face plate", "The marked feature is what is shown");
      check(rolledDepth < 0.0035, "The shown plate is the bare base, not the bosses and tongue: " + rolledDepth);
      check(SceneCadAdapter.of(scene).cadFeatureNameAt("plate", bosses).startsWith("Rolled back · "),
        "Later rows are marked rolled back");
      check(SceneCadAdapter.of(scene).cadFeatureNameAt("plate", base) == "Plate · Face plate",
        "The marked row is not rolled back");
      check(scene.document.history.undoCount == undoCount, "Rolling back adds no undo step");

      final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      {
        defer reopened.dispose();
        check(SceneCadAdapter.of(reopened).cadSession("plate").document.rollbackIndex == -1
          && SceneCadAdapter.of(reopened).cadFeatureCount("plate") == count,
          "The marker is view state: a saved scene keeps the whole history");
      }
      check(SceneCadAdapter.of(scene).rollForward(), "Rolling forward succeeds");
      check(document.rollbackIndex == -1 && !SceneCadAdapter.of(scene).canRollForward(), "The marker is cleared");
      check(depth(scene) > 0.005, "The full plate with bosses and tongue is shown again: " + depth(scene));
      check(!SceneCadAdapter.of(scene).cadFeatureNameAt("plate", bosses).contains("Rolled back"),
        "No row is marked rolled back");
    }
    println("CAD timeline editor: " + checks + " checks passed");
  }
}
