package materia.human.ui;

import app.core.ui.ForwardingSceneSurface;
import app.core.ui.SceneEditSurface;
import materia.human.ui.HumanWorkerKind.WorkerSceneSurface;
import materia.project.scene.WorkerObjectData;
import std.Observable;

/** Authored workers of one editable scene. */
class EditorWorkerScene extends ForwardingSceneSurface implements WorkerSceneSurface implements Observable {
  public function new(final scene:SceneEditSurface) {
    super(scene);
  }

  public function canCreate():Bool return scene.canCreate();
  public function createWorker():Bool return scene.createDefault(HumanWorkerKind.KIND, "worker", "Create worker");
  public function workerData(id:String):Null<WorkerObjectData> {
    final item = scene.sceneObject(id);
    return item != null && item.kind == HumanWorkerKind.KIND ? scene.objectRecord(id)?.worker : null;
  }
  public function workerRotation(id:String):Null<Array<Float>> return scene.sceneObject(id)?.rotation;
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>
    return scene.partCollisionBounds(id);
  public function hasWorkerVisual(id:String):Bool return HumanWorkerRenderContributor.hasVisual(scene, id);

  /** Replaces the authored worker payload in one undoable scene edit. */
  public function setWorkerData(id:String, worker:WorkerObjectData):Bool {
    final item = requiredWorker(id);
    final after = scene.records();
    final cost = HumanWorkerKind.applyWorkerData(after, id, worker, item.worker?.asset);
    return scene.replaceRecordsWithUndo("Edit worker", after, id, cost);
  }

  /** Sets an authored worker's only editable rotation, about the floor normal. */
  public function setWorkerYaw(id:String, yaw:Float):Bool {
    requiredWorker(id);
    final after = scene.records();
    HumanWorkerKind.applyWorkerYaw(after, id, yaw);
    return scene.replaceRecordsWithUndo("Rotate worker", after, id, 256);
  }

  function requiredWorker(id:String) {
    final item = scene.objectRecord(id) ?? throw "Unknown scene object: " + id;
    if (item.type != HumanWorkerKind.KIND) throw 'Scene object "$id" is not a worker';
    return item;
  }
}
