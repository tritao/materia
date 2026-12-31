package tests;

import app.scene.EditorScene;
import materia.project.scene.SceneObjectData;
import materia.scene.SceneRenderer;
import materia.scene.SceneView;

/** Structural regression gate for large editor scenes; no timing threshold. */
@:access(app.scene.EditorScene) class EditorEditPerformanceTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  public static function main():Int {
    app.desktop.BuiltinWorkbenches.install();
    final records:Array<SceneObjectData> = [];
    for (index in 0...1000) {
      records.push(SceneObjectData {
        id = "object-" + index,
        label = "Object " + index,
        type = "rectangle",
        x = index * 2.0,
        y = 0.0,
        z = 0.0,
        width = 1.0,
        height = 1.0,
        depth = 1.0,
        collisionEnabled = true,
        dynamicBody = false,
        mass = 1.0,
        red = 0.2,
        green = 0.4,
        blue = 0.6,
        visible = true
      });
    }
    final scene = EditorScene(records);
    final renderer = SceneRenderer.createHeadless();
    defer {
      renderer.dispose();
      scene.dispose();
    }
    final view = SceneView();
    renderer.render(scene.renderSnapshot(), view);
    final reconciliations = scene.fullReconciliationCount;
    final spatialRebuilds = scene.spatialFullRebuildCount;
    final environment = scene.environmentRevision;
    scene.setColour("object-500", 0.8, 0.3, 0.1);
    check(scene.fullReconciliationCount == reconciliations, "colour edit does not reconcile all scene objects");
    check(scene.spatialFullRebuildCount == spatialRebuilds, "colour edit does not rebuild the spatial index");
    check(scene.environmentRevision == environment, "colour edit does not change the physics environment");
    final changes = scene.takeRenderChanges();
    check(changes != null, "colour edit emits a SceneKit change set");
    renderer.render(scene.renderSnapshot(), view, changes);
    final update = renderer.lastUpdate();
    check(update != null
      && update.get_plan_rebuilt() == 0 && std.Int64.toInt(update.get_updated_material_resources()) <= 1,
      "renderer applies one incremental material update");
    changes.dispose();
    final content = scene.revision;
    check(scene.select("object-500"), "selection changes");
    check(scene.revision == content && scene.fullReconciliationCount == reconciliations
      && scene.spatialFullRebuildCount == spatialRebuilds && scene.takeRenderChanges() == null,
      "selection does not rebuild scene content or renderer resources");
    println("Editor edit performance counters passed");
    return 0;
  }
}
