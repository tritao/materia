package materia.human.ui;

import materia.human.ui.HumanWorkerKind.WorkerSceneSurfaces;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import app.core.ui.SceneSurface;
import materia.human.sim.WorkerVisual;
import materia.human.ui.HumanWorkerKind.WorkerVisualStore;
import nativekit.scene.NodeId;

/**
 * Scene render contributor managing idle skinned `WorkerVisual` meshes attached beneath
 * authored `human-worker` scene nodes.
 */
class HumanWorkerRenderContributor implements SceneRenderContributor {
  public static inline final ID = "materia.human.worker-visuals";

  public function new() {}

  public function id():String return ID;

  public static function visualOf(scene:SceneSurface, id:String):Null<WorkerVisual>
    return scene.extensions.get(WorkerVisualStore.SCENE_KEY)?.visuals?.get(id);

  public static function hasVisual(scene:SceneSurface, id:String):Bool
    return scene.extensions.get(WorkerVisualStore.SCENE_KEY)?.visuals?.exists(id) == true;

  public function syncRender(host:SceneRenderHost):Void {
    final workerScene = WorkerSceneSurfaces.of(host);
    if (workerScene == null) return;
    final entries:Array<{id:String, asset:String}> = [];
    for (item in host.sceneItems()) {
      if (item.kind != HumanWorkerKind.KIND) continue;
      final worker = workerScene.workerData(item.id);
      if (worker != null) entries.push({id: item.id, asset: worker.asset});
    }
    final existingStore = host.extensions.get(WorkerVisualStore.SCENE_KEY);
    if (entries.length == 0 && existingStore == null) return;
    final store = existingStore ?? host.extensions.getOrCreate(WorkerVisualStore.SCENE_KEY,
      () -> WorkerVisualStore(visual -> visual.dispose(host.nativeScene(), false)));
    store.sync(entries, (id, visual) -> {
      for (node in visual.nodes()) host.mapRuntimeNode(node, id);
    }, (visual, keepProxy) -> {
      for (node in visual.nodes()) host.unmapRuntimeNode(node);
      visual.dispose(host.nativeScene(), keepProxy);
    }, (id, asset) -> {
      final parent = host.objectNode(id) ?? throw Exception("Missing runtime scene node: " + id);
      return WorkerVisual(host.nativeScene(), parent, asset);
    });
  }

  public function childNodesFor(host:SceneRenderHost, id:String):Array<NodeId>
    return visualOf(host, id)?.nodes() ?? [];

  public function highlightNodesFor(host:SceneRenderHost, id:String):Null<Array<NodeId>>
    return visualOf(host, id)?.character?.model?.primitiveNodes;

  public function setRuntimeVisualsVisible(host:SceneRenderHost, visible:Bool):Void {
    final store = host.extensions.get(WorkerVisualStore.SCENE_KEY);
    if (store == null || !store.visuals.iterator().hasNext()) return;
    final transaction = host.nativeScene().beginTransaction();
    defer transaction.dispose();
    for (visual in store.visuals) transaction.setVisibility(visual.character.root, visible);
    transaction.commit();
    host.publishRuntimeNodes([]);
  }

  public function onObjectRemoved(host:SceneRenderHost, id:String):Void {
    final store = host.extensions.get(WorkerVisualStore.SCENE_KEY);
    if (store == null) return;
    final visual = store.visuals.get(id);
    if (visual != null) {
      for (node in visual.nodes()) host.unmapRuntimeNode(node);
      visual.dispose(host.nativeScene(), false);
      store.visuals.remove(id);
    }
    store.failedAssets.remove(id);
  }

  public function onSceneCleared(host:SceneRenderHost):Void {
    final store = host.extensions.get(WorkerVisualStore.SCENE_KEY);
    if (store == null) return;
    for (visual in store.visuals) {
      for (node in visual.nodes()) host.unmapRuntimeNode(node);
      visual.dispose(host.nativeScene(), false);
    }
    store.visuals.clear();
    store.failedAssets.clear();
  }
}
