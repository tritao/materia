package tests;

import app.scene.EditorScene;
import materia.cad.ui.SceneCadAdapter;

/** Failure-injection regressions for the editor's SceneKit publication boundary. */
class SceneAtomicityTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function rejects(action:() -> Void, message:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, message);
  }

  static function runtimeNodeCount(scene:EditorScene):Int {
    final snapshot = scene.bridge.scene.snapshot();
    defer snapshot.dispose();
    final result = snapshot.nodeCount();
    return result;
  }

  static function runtimeRevision(scene:EditorScene):Int64 {
    final snapshot = scene.bridge.scene.snapshot();
    defer snapshot.dispose();
    final result = snapshot.revision();
    return result;
  }

  static function creationFailure(point:String):Void {
    final scene = EditorScene();
    final oldObjects = scene.items().length;
    final oldNodes = runtimeNodeCount(scene);
    final oldUndo = scene.document.history.undoCount;
    scene.failureInjection = current -> {
      if (current == point) throw 'injected failure at $point';
    };
    final cachePublicationFailure = point.startsWith("publish.");
    if (cachePublicationFailure) {
      check(scene.createRectangle(), 'cache failure keeps the committed edit at ' + point);
    } else {
      rejects(() -> scene.createRectangle(), 'creation fails at ' + point);
    }
    scene.failureInjection = null;

    final present = scene.object("rectangle-1") != null;
    if (present) {
      check(scene.items().length == oldObjects + 1, point + ": committed object is listed");
      check(scene.document.history.undoCount == oldUndo + 1, point + ": committed object has its undo entry");
      check(runtimeNodeCount(scene) == oldNodes + 1, point + ": committed object has its SceneKit node");
      check(scene.renderSnapshot().nodeCount() == oldNodes + 1,
        point + ": stale render snapshot rebuilds from the committed edit");
      if (cachePublicationFailure) {
        // A new object is placed clear of the others, so pick it where it is.
        final created = scene.object("rectangle-1") ?? throw point + ": committed object is missing";
        check(scene.pick(created.x, created.y) == "rectangle-1",
          point + ": stale spatial index rebuilds before picking");
      }
      check(scene.document.undo(), point + ": committed object can be undone");
      check(scene.object("rectangle-1") == null && runtimeNodeCount(scene) == oldNodes,
        point + ": undo removes the object and SceneKit node together");
      check(scene.document.redo(), point + ": committed object can be redone");
      check(scene.object("rectangle-1") != null && runtimeNodeCount(scene) == oldNodes + 1,
        point + ": redo restores the object and SceneKit node together");
    } else {
      check(scene.items().length == oldObjects, point + ": rejected object is absent from the object list");
      check(scene.document.history.undoCount == oldUndo, point + ": rejected object has no undo entry");
      check(runtimeNodeCount(scene) == oldNodes, point + ": rejected object has no SceneKit node");
      check(scene.bridge.runtime("rectangle-1") == null, point + ": rejected object has no bridge mapping");
    }
    scene.dispose();
  }

  static function existingObjectFailure(point:String, edit:(EditorScene) -> Void):Void {
    final scene = EditorScene();
    final before = scene.object("box");
    if (before == null) throw "atomicity fixture is missing box";
    final oldWidth = before.width;
    final oldRed = before.red;
    final oldUndo = scene.document.history.undoCount;
    final oldNativeRevision = runtimeRevision(scene);
    scene.failureInjection = current -> {
      if (current == point) throw 'injected failure at $point';
    };
    rejects(() -> edit(scene), 'existing-object edit fails at ' + point);
    scene.failureInjection = null;

    final after = scene.object("box");
    if (after == null) throw point + ": edit removed the box";
    check(after.width == oldWidth && after.red == oldRed, point + ": rejected edit preserves candidate object fields");
    check(scene.document.history.undoCount == oldUndo, point + ": rejected edit does not create a history entry");
    check(runtimeNodeCount(scene) == scene.items().length,
      point + ": rejected edit preserves SceneKit/object correspondence");
    check(runtimeRevision(scene) == oldNativeRevision,
      point + ": rejected edit preserves the SceneKit resource revision");
    scene.dispose();
  }

  static function cadPreparationFailure():Void {
    final scene = EditorScene();
    final oldObjects = scene.items().length;
    final oldNodes = runtimeNodeCount(scene);
    final oldUndo = scene.document.history.undoCount;
    scene.failureInjection = point -> {
      if (point == "prepare.cad-session") throw "injected CAD session preparation failure";
    };
    rejects(() -> SceneCadAdapter.of(scene).createMountingPlate(), "CAD session preparation failure is injected");
    scene.failureInjection = null;
    check(scene.items().length == oldObjects && scene.object("plate-1") == null,
      "failed CAD preparation publishes no object");
    check(runtimeNodeCount(scene) == oldNodes && scene.bridge.runtime("plate-1") == null,
      "failed CAD preparation publishes no SceneKit node or bridge mapping");
    check(scene.document.history.undoCount == oldUndo, "failed CAD preparation creates no undo entry");
    scene.dispose();
  }

  public static function run():Void {
    for (point in [
      "prepare.new-geometry",
      "prepare.new-material",
      "prepare.bridge-attach",
      "prepare.new-object",
      "transaction.before-commit",
      "publish.snapshot",
      "publish.spatial-index"
    ]) {
      creationFailure(point);
    }
    cadPreparationFailure();

    existingObjectFailure("prepare.existing-geometry", scene -> scene.setDimensions("box", 2.0, 1.2));
    existingObjectFailure("prepare.existing-material", scene -> scene.setColour("box", 0.4, 0.5, 0.6));
    existingObjectFailure("prepare.existing-object", scene -> scene.setDimensions("box", 2.0, 1.2));
  }

  public static function main():Int {
    run();
    return 0;
  }
}
