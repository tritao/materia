package machinekit.ui;

import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneGeometrySpec;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import machinekit.process.cnc.StockSimulationSession;
import machinekit.ui.StockSimulationKind.StockSimulationStore;
import nativekit.scene.GeometryData;

/**
 * Scene render contributor owning StockKit simulation geometry, scrubbing updates,
 * surface picking, and per-scene session cleanup.
 */
class StockSimulationRenderContributor implements SceneRenderContributor {
  public static inline final ID = "machinekit.stock-simulation";

  public function new() {}

  public function id():String return ID;

  @:borrowed static function sessionForDimensions(host:SceneRenderHost, id:String, width:Float, height:Float,
      depth:Float):StockSimulationSession {
    final store = host.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());
    return store.getOrCreate(id, width, height, depth);
  }

  @:borrowed public static function sessionFor(host:SceneRenderHost, id:String):StockSimulationSession {
    final item = host.sceneObject(id);
    if (item == null) throw Exception("Unknown scene object: " + id);
    if (item.kind != StockSimulationKind.KIND) throw Exception('Scene object "$id" is not a stock simulation');
    return sessionForDimensions(host, id, item.width, item.height, item.depth);
  }

  /** Shows `session`, which the scene takes over, as stock-simulation object `id`. It is not saved with the scene. */
  public static function attach(host:SceneRenderHost, id:String, session:StockSimulationSession):Void {
    host.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore()).attach(id, session);
    refresh(host, id, session);
  }

  public static function setPosition(host:SceneRenderHost, id:String, position:Int):Void {
    final session = sessionFor(host, id);
    if (position == session.position()) return;
    session.seek(position);
    refresh(host, id, session);
  }

  public static function setColouring(host:SceneRenderHost, id:String, mode:String):Void {
    final session = sessionFor(host, id);
    if (mode == session.colorBy) return;
    session.setColorBy(mode);
    refresh(host, id, session);
  }

  static function refresh(host:SceneRenderHost, id:String, session:StockSimulationSession):Void {
    host.setObjectGeometryData(id, session.geometry());
    final node = host.objectNode(id);
    host.publishRender(node == null ? null : [node], false);
  }

  public function prepareGeometry(host:SceneRenderHost, spec:SceneGeometrySpec):Null<GeometryData> {
    if (spec.kind != StockSimulationKind.KIND) return null;
    return sessionForDimensions(host, spec.id, spec.width, spec.height, spec.depth).geometry();
  }

  public function syncRender(host:SceneRenderHost):Void {
    final store = host.extensions.get(StockSimulationStore.SCENE_KEY);
    if (store == null) return;
    store.prune(id -> {
      final item = host.sceneObject(id);
      return item != null && item.kind == StockSimulationKind.KIND;
    });
  }

  public function onObjectPicked(host:SceneRenderHost, id:String, subelement:Int):Void {
    final item = host.sceneObject(id);
    if (item == null || item.kind != StockSimulationKind.KIND) return;
    // Stock meshes have no subelement ranges: the hit reports its triangle plus one.
    if (subelement > 0 && (subelement & 0x40000000) == 0) sessionFor(host, id).pick(subelement - 1);
  }

  public function suppressesPickedFace(host:SceneRenderHost, id:String):Bool {
    final item = host.sceneObject(id);
    return item != null && item.kind == StockSimulationKind.KIND;
  }

  public function onObjectRemoved(host:SceneRenderHost, id:String):Void {
    final store = host.extensions.get(StockSimulationStore.SCENE_KEY);
    if (store == null) return;
    final session = store.sessions.get(id);
    if (session != null) {
      session.dispose();
      store.sessions.remove(id);
    }
  }

  public function onSceneCleared(host:SceneRenderHost):Void {
    final store = host.extensions.get(StockSimulationStore.SCENE_KEY);
    store?.dispose();
  }
}
