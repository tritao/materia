package tests;

import app.persistence.SceneCodec;
import app.project.ProjectDocumentSession;
import app.scene.EditorScene;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import materia.cad.scene.CadPlateModel;
import materia.cad.ui.SceneCadAdapter;
import materia.machine.sim.ui.SensorConfiguration;

class ProjectDocumentTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 0.000001,
    message);

  public static function run():Void {
    testCurrentSceneFixture();
    testProjectEditCoordinator();
    final session = ProjectDocumentSession();
    check(session.scene.document == session.document && SensorConfiguration.of(session).document == session.document,
      "scene and sensors share the project history instance");
    check(session.scene.nudgeSelected(0.1, 0.0), "project scene move applies");
    final sensor = SensorConfiguration.of(session).add("imu");
    check(sensor != null, "project sensor change applies");
    check(SceneCadAdapter.of(session.scene).createMountingPlate(), "project CAD feature object applies");
    final cadId = session.scene.selectedId;
    final before = SceneCadAdapter.of(session.scene).cadParameters(cadId).holeDiameter;
    SceneCadAdapter.of(session.scene).setCadParameter(cadId, CadPlateModel.HOLE_DIAMETER, before * 1.25);
    check(session.document.history.undoCount == 4,
      "scene, sensor, CAD creation and CAD parameter edits share one ordered history");
    near(SceneCadAdapter.of(session.scene).cadParameters(cadId).holeDiameter, before * 1.25,
      "CAD feature edit publishes before undo");

    check(session.document.undo(), "global project undo restores CAD parameter");
    near(SceneCadAdapter.of(session.scene).cadParameters(cadId).holeDiameter, before,
      "CAD parameter undo restores its prior value");
    check(session.document.undo(), "global project undo removes CAD object");
    check(session.scene.object(cadId) == null, "CAD creation undo removes its object");
    check(session.document.undo(), "global project undo removes sensor");
    check(SensorConfiguration.of(session).model.sensors.length == 1, "sensor undo restores the prior configuration");
    check(session.document.undo(), "global project undo restores scene move");
    near(session.scene.info("box").localTransform().element(12), -1.5, "scene undo restores its original position");
    check(!session.document.canUndo, "all four project edits were undone");

    check(session.scene.nudgeSelected(0.05, 0.0), "savepoint scene edit applies");
    SensorConfiguration.of(session).add("imu");
    check(SceneCadAdapter.of(session.scene).createMountingPlate(), "savepoint CAD edit applies");

    if (!std.fs.Files.metadata("build").isOk()) std.fs.Files.createDirectory("build").unwrap();
    final path = "build/project-document-" + std.random.Random.fromEntropy().int(100000000) + ".materia.json";
    session.save(path);
    check(!session.isDirty(), "one project save marks all owned state clean");
    check(session.document.undo(), "project history remains undoable after save");
    check(session.isDirty(), "undo away from the shared savepoint marks the project dirty");
    check(session.document.redo() && !session.isDirty(), "redo returns the entire project to the saved state");

    var previousDocument = session.document;
    session.open(path);
    check(session.document != previousDocument && session.scene.document == session.document
      && SensorConfiguration.of(session).document == session.document && !session.document.canUndo
      && !session.isDirty(),
      "Open replaces scene, sensors and project history together");
    previousDocument = session.document;
    session.newDocument();
    check(session.document != previousDocument && session.scene.document == session.document
      && SensorConfiguration.of(session).document == session.document && !session.document.canUndo,
      "New replaces every project-owned history together");
    session.dispose();
  }

  static function testCurrentSceneFixture():Void {
    final fixturePath = TestPaths.of("app/tests/fixtures/scene-current.json");
    final objects = SceneCodec.decode(std.fs.Files.readText(fixturePath).unwrap());
    check(objects.length == 1 && objects[0].appearance != null, "scene fixture has current appearance data");
    final scene = EditorScene(objects);
    defer scene.dispose();
    final encoded = SceneCodec.encode(scene);
    final root = std.json.Json.parse(encoded).unwrap().asObject();
    check(root != null && root.int("version") == SceneCodec.VERSION && SceneCodec.decode(encoded).length == 1,
      "scene fixture re-encodes in current format");
    check(encoded.contains('"materialId"') && encoded.contains('"visualOverrides"')
      && !encoded.contains('"red"') && !encoded.contains('"appearance"'),
      "saved scene uses material references and sparse visual values");
    final custom:materia.material.MaterialDef = {
      id: "user-copper",
      name: "Copper",
      visual: {baseColor: [0.7, 0.35, 0.2], metallic: 0.9, roughness: 0.3},
      physical: {density: 8960, spec: "C110", friction: 0.35}
    };
    final withCustom = SceneCodec.encode(scene, null, {customMaterials: [custom]});
    check(SceneCodec.decodeCustomMaterialsRoot(SceneCodec.parse(withCustom)).length == 1,
      "project material library preserves custom materials");
  }

  static function testProjectEditCoordinator():Void {
    final document = EditorDocument("compound-test");
    final coordinator = app.core.editor.ProjectEditCoordinator(document);
    var value = 0;
    var failFirstUndo = false;
    final steps = [EditOperation("add one", () -> {
      value += 1;
    }, () -> {
      if (failFirstUndo) throw "injected undo failure";
      value -= 1;
    }), EditOperation("add ten", () -> {
      value += 10;
    }, () -> {
      value -= 10;
    })];
    coordinator.applyCompound("compound", steps);
    check(value == 11 && document.history.undoCount == 1, "compound project edit creates one history entry");
    failFirstUndo = true;
    var undoRejected = false;
    try document.undo() catch (_:Exception) undoRejected = true;
    check(undoRejected && value == 11 && document.canUndo,
      "failed compound undo compensates already undone components");
    failFirstUndo = false;
    check(document.undo() && value == 0 && document.redo() && value == 11,
      "compound project undo and redo preserve operation order");

    var applyFailed = false;
    try coordinator.applyCompound("failing compound", [EditOperation("temporary", () -> {
      value += 3;
    }, () -> {
      value -= 3;
    }), EditOperation("fail", failProjectApply, () -> {})]) catch (_:Exception) applyFailed = true;
    check(applyFailed && value == 11 && document.history.undoCount == 1,
      "failed compound apply compensates completed components and records no entry");
  }

  static function failProjectApply():Void throw "injected apply failure";

  public static function main():Int {
    run();
    return 0;
  }
}
