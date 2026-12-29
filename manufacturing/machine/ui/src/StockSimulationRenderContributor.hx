package materia.machine.ui;

import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneGeometrySpec;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import haxeon.ui.properties.PropertyDescriptor;
import materia.machine.process.cnc.StockSimulationSession;
import materia.machine.ui.StockSimulationKind.StockSimulationOverlay;
import materia.machine.ui.StockSimulationKind.StockSimulationSceneSurface;
import materia.machine.ui.StockSimulationKind.StockSimulationStore;
import materia.project.FileAccess;
import materia.scene.ChangeSet;
import materia.scene.GeometryData;
import materia.scene.MaterialData;
import materia.scene.NodeId;
import std.fs.Path;

/**
 * Scene render contributor owning StockKit simulation geometry, scrubbing updates,
 * surface picking, and per-scene session cleanup.
 */
class StockSimulationRenderContributor implements SceneRenderContributor {
  public static inline final ID = "materia.machine.stock-simulation";
  static inline final OVERLAY_SUBELEMENT = 0x40000000;

  public function new() {}

  public function id():String return ID;

  @:borrowed static function sessionForDimensions(host:SceneRenderHost, id:String, width:Float, height:Float,
      depth:Float, source:Null<String>):StockSimulationSession {
    return storeOf(host).getOrCreate(id, width, height, depth, source, loadJob);
  }

  @:borrowed public static function sessionFor(host:SceneRenderHost, id:String):StockSimulationSession {
    final item = host.sceneObject(id);
    if (item == null) throw Exception("Unknown scene object: " + id);
    if (item.kind != StockSimulationKind.KIND) throw Exception('Scene object "$id" is not a stock simulation');
    return sessionForDimensions(host, id, item.width, item.height, item.depth,
      StockSimulationKind.sourceOf(item.extensions));
  }

  @:borrowed public static function sourceProperties(scene:StockSimulationSceneSurface, id:String, source:String,
      prefix:String):Array<PropertyDescriptor> {
    final store = scene.extensions.get(StockSimulationStore.SCENE_KEY);
    return store == null ? [] : store.sourceProperties(scene, id, source, prefix);
  }

  @:borrowed static function storeOf(host:SceneRenderHost):StockSimulationStore
    return host.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());

  /** The simulation of the job file at `path`; null, with a warning, when it is missing or does not compile. */
  static function loadJob(path:String):Null<StockSimulationSession> {
    if (path.contains("://")) {
      println('Warning: stock simulation shows the demo instead of $path: no source resolver registered');
      return null;
    }
    var reason:String;
    try {
      // Throws, naming the file, when it is missing.
      switch StockSimulationSession.fromMachiningJob(FileAccess.readText(path),
        {baseDir: Path.of(path).parent()?.toString() ?? "."}) {
        case Ok(session):
          return session;
        case Err(failure):
          reason = failure;
      }
    } catch (error:Exception) reason = error.message;
    println('Warning: stock simulation shows the demo instead of $path: $reason');
    return null;
  }

  /** Shows `session`, which the scene takes over, as stock-simulation object `id`. */
  public static function attach(host:SceneRenderHost, id:String, session:StockSimulationSession):Void {
    storeOf(host).attach(id, session, StockSimulationKind.sourceOf(host.sceneObject(id)?.extensions));
    refresh(host, id, session);
    showOverlay(host, id, session);
  }

  /**
    Puts the session's toolpath and clamps under the object's node, in place of
    any shown for another session.
   **/
  static function showOverlay(host:SceneRenderHost, id:String, session:StockSimulationSession):Void {
    final store = storeOf(host);
    final parent = host.objectNode(id);
    if (parent == null) return;
    final previous = store.overlays.get(id);
    if (previous != null && previous.session == session && previous.parent == parent) return;
    final data:Array<GeometryData> = [];
    for (item in [session.toolpathOverlayGeometry(), session.fixtureOverlayGeometry()]) {
      if (item != null) data.push(item);
    }
    if (previous == null && data.length == 0) return;
    final scene = host.nativeScene();
    var overlay:Null<StockSimulationOverlay> = null;
    var changes:Null<ChangeSet> = null;
    final transaction = scene.beginTransaction();
    try {
      if (previous != null) {
        for (node in previous.nodes) transaction.destroyNode(node);
      }
      if (data.length > 0) {
        final material = scene.createMaterial();
        final created = StockSimulationOverlay(session, parent, material);
        overlay = created;
        // White, so the per-vertex colours show unchanged.
        scene.setMaterialData(material, MaterialData.opaque(1, 1, 1).setRoughness(0.65));
        for (item in data) {
          // Marked like an edge, so clicking the overlay is not taken for a triangle of the stock.
          item.addSubelement(0, item.triangleCount(), OVERLAY_SUBELEMENT);
          final geometry = scene.createGeometry();
          created.geometries.push(geometry);
          scene.setGeometryData(geometry, item);
          final node = transaction.createNode();
          created.nodes.push(node);
          transaction.setName(node, '$id overlay ${created.nodes.length}');
          transaction.setParent(node, parent);
          transaction.setGeometry(node, geometry);
          transaction.setMaterial(node, material);
        }
      }
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      overlay?.dispose();
      throw error;
    }
    final updated:Array<NodeId> = [];
    if (previous != null) {
      for (node in previous.nodes) host.unmapRuntimeNode(node);
      previous.dispose();
      store.overlays.remove(id);
    }
    if (overlay != null) {
      for (node in overlay.nodes) {
        host.mapRuntimeNode(node, id);
        updated.push(node);
      }
      store.overlays.set(id, overlay);
    }
    host.publishRuntimeNodes(updated, changes);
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
    return sessionForDimensions(host, spec.id, spec.width, spec.height, spec.depth,
      StockSimulationKind.sourceOf(spec.extensions)).geometry();
  }

  public function syncRender(host:SceneRenderHost):Void {
    final store = host.extensions.get(StockSimulationStore.SCENE_KEY);
    if (store == null) return;
    store.prune(id -> {
      final item = host.sceneObject(id);
      return item != null && item.kind == StockSimulationKind.KIND;
    });
    for (item in host.sceneItems()) {
      if (item.kind != StockSimulationKind.KIND) continue;
      final session = store.sessions.get(item.id);
      if (session != null) showOverlay(host, item.id, session);
    }
  }

  public function childNodesFor(host:SceneRenderHost, id:String):Array<NodeId>
    return host.extensions.get(StockSimulationStore.SCENE_KEY)?.overlays?.get(id)?.nodes ?? [];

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

  // The scene destroyed the overlay nodes with their object, through `childNodesFor`.
  public function onObjectRemoved(host:SceneRenderHost, id:String):Void {
    host.extensions.get(StockSimulationStore.SCENE_KEY)?.remove(id);
  }

  public function onSceneCleared(host:SceneRenderHost):Void {
    host.extensions.get(StockSimulationStore.SCENE_KEY)?.clearSessions();
  }

  public function dispose(host:SceneRenderHost):Void {
    host.extensions.get(StockSimulationStore.SCENE_KEY)?.dispose();
  }
}
