package tests;

import app.EditorApp;
import app.persistence.SceneCodec;
import app.scene.EditorScene;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.human.sim.WorkerObjectData;
import materia.human.sim.WorkerObjectData.WorkerObjectDataCodec;
import materia.human.ui.HumanWorkerKind;
import materia.human.ui.HumanWorkerRenderContributor;

/** Document worker creation, inspection, persistence and undo. */
class WorkerObjectTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function property(scene:EditorScene, label:String):haxeon.ui.properties.PropertyDescriptor {
    for (descriptor in scene.properties()) {
      if (descriptor.label == label) return descriptor;
    }
    throw 'Missing worker property "$label"';
  }

  static function worker(scene:EditorScene, id:String):WorkerObjectData {
    final item = scene.object(id);
    final data = item == null ? null : WorkerObjectDataCodec.fromExtensions(item.extensions);
    if (data == null) throw 'Missing worker "$id"';
    return data;
  }

  public static function main():Int {
    try {
      final app = EditorApp();
      check(app.scene.createRectangle(), "create a target object");
      final targetId = app.scene.selectedId;
      check(app.commands.execute("scene.create-worker"), "create worker through command");
      final workerId = app.scene.selectedId;
      final created = app.scene.object(workerId);
      final createdWorker = created == null ? null : WorkerObjectDataCodec.fromExtensions(created.extensions);
      if (created == null || createdWorker == null) throw "worker scene object is missing authored data";
      check(created.kind == "human-worker", "worker has the new scene object kind");
      check(created.z == 0.0 && created.depth > 1.5, "worker stands at floor origin with measured height");
      check(HumanWorkerRenderContributor.hasVisual(app.scene, workerId), "worker has an idle character preview");
      check(app.scene.document.undo(), "adding a worker can be undone with its character shown");
      check(app.scene.object(workerId) == null && !HumanWorkerRenderContributor.hasVisual(app.scene, workerId),
        "undoing the add takes the worker and its character away");
      check(app.scene.document.redo() && app.scene.object(workerId) != null
        && HumanWorkerRenderContributor.hasVisual(app.scene, workerId),
        "redo brings the worker and its character back");
      for (field in app.scene.properties()) {
        if (field.label == "Collision" || field.label == "Mass"
          || field.label == "Colour") {
          throw 'Worker exposes a physics or box colour field: ${field.label}';
        }
      }
      final job = '{"version":1,"loop":false,"steps":[{"action":"wait","seconds":1.0},{"action":"pick","object":"'
        + targetId + '"}]}';
      HumanWorkerKind.setWorkerData(app.scene, workerId, {asset: createdWorker.asset, job: job, zones: [targetId]});
      final seconds = property(app.scene, "Seconds");
      switch PropertyBinding(seconds, app.scene.context()).apply(PropertyValue.Float(2.0)) {
        case Rejected(message):
          throw 'Step edit rejected: $message';
        case Pending(_):
          throw 'An editor property edit stayed pending; scene edits commit at once';
        case Applied, Unchanged:
      }
      check(worker(app.scene, workerId).job.contains('"seconds":2'), "step edit updates worker job");
      check(app.scene.document.undo() && worker(app.scene, workerId).job.contains('"seconds":1'),
        "undo restores the prior step");
      HumanWorkerKind.setWorkerData(app.scene, workerId,
        {
          asset: createdWorker.asset,
          job: '{"version":1,"loop":false,"steps":[{"action":"pick","object":"'
            + targetId + '","hand":"right"},{"action":"place","onto":"' + targetId + '","hand":"right"}]}',
          zones: [targetId]
        });
      final hand = property(app.scene, "Hand");
      switch PropertyBinding(hand, app.scene.context()).apply(PropertyValue.Enum("left")) {
        case Rejected(message):
          throw 'Paired hand edit rejected: $message';
        case Pending(_):
          throw 'An editor property edit stayed pending; scene edits commit at once';
        case Applied, Unchanged:
      }
      final paired = materia.human.job.HumanJobSpec.parse(worker(app.scene, workerId).job);
      check(paired.steps[0].hand == "left" && paired.steps[1].hand == "left",
        "hand edit updates pick and place together");
      check(app.scene.document.undo() && worker(app.scene, workerId).job.contains('"hand":"right"'),
        "undo restores both paired hands");
      HumanWorkerKind.setWorkerData(app.scene, workerId,
        {
          asset: createdWorker.asset,
          job: '{"version":1,"loop":false,"steps":[{"action":"pick","object":"'
            + targetId + '","hand":"left"},{"action":"wait","seconds":1}]}',
          zones: [targetId]
        });
      HumanWorkerKind.selectStep(workerId, 1);
      var action:Null<haxeon.ui.properties.PropertyDescriptor> = null;
      for (field in app.scene.properties()) {
        if (field.id.endsWith("worker-step-1-action")) action = field;
      }
      if (action == null) throw "Missing second worker step action";
      switch PropertyBinding(action, app.scene.context()).apply(PropertyValue.Enum("place")) {
        case Rejected(message):
          throw 'Changing wait to place rejected: $message';
        case Pending(_):
          throw 'An editor property edit stayed pending; scene edits commit at once';
        case Applied, Unchanged:
      }
      final defaulted = materia.human.job.HumanJobSpec.parse(worker(app.scene, workerId).job);
      check(defaulted.steps[1].hand == "left", "new place defaults to the preceding pick hand");
      final choice = property(app.scene, "Pick object");
      check(choice.type == PropertyType.Enum && choice.option(targetId) != null,
        "inspector lists scene object IDs in the pick dropdown");
      final yaw = property(app.scene, "Yaw");
      switch PropertyBinding(yaw, app.scene.context()).apply(PropertyValue.Float(90.0)) {
        case Rejected(message):
          throw 'Yaw edit rejected: $message';
        case Pending(_):
          throw 'An editor property edit stayed pending; scene edits commit at once';
        case Applied, Unchanged:
      }
      final turned = app.scene.object(workerId);
      if (turned == null) throw "Rotated worker disappeared";
      final rotation = turned.rotation;
      check(rotation != null && Math.abs(rotation[2] - Math.sin(Math.PI / 4)) < 0.001 && turned.z == 0.0,
        "yaw edit rotates around Z and keeps worker on the floor");
      check(app.scene.document.undo(), "yaw edit can be undone");
      final encoded = SceneCodec.encode(app.scene, null, null, BuiltinSceneValidators.all());
      final reopened = EditorScene(SceneCodec.decode(encoded, BuiltinSceneValidators.all()));
      final loaded = reopened.object(workerId);
      final loadedWorker = loaded == null ? null : WorkerObjectDataCodec.fromExtensions(loaded.extensions);
      if (loaded == null || loadedWorker == null) throw "reopened worker is missing";
      check(loadedWorker.zones[0] == targetId && loadedWorker.job.contains('"action":"pick"'),
        "worker survives document round trip");
      check(HumanWorkerRenderContributor.hasVisual(reopened, workerId),
        "reopened worker has an idle character preview");
      reopened.dispose();
      HumanWorkerKind.setWorkerData(app.scene, workerId, {asset: createdWorker.asset, job: "broken", zones: []});
      final malformed = EditorScene(SceneCodec.decode(SceneCodec.encode(app.scene, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      malformed.select(workerId);
      var foundError = false;
      for (descriptor in malformed.properties()) {
        if (descriptor.label == "Job error") foundError = true;
      }
      check(foundError, "malformed job loads with an inspector error");
      malformed.dispose();
      app.dispose();
      println("Worker object tests passed");
      return 0;
    } catch (error:Exception) {
      println('Worker object tests failed: $error');
      return 1;
    }
  }
}
