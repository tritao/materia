package app.model;

import app.ui.EditorScene;
import app.ui.EditorSceneRenderBridge;
import app.ui.EditorSceneRenderBridge.RuntimeGeometryParts;
import machinekit.process.cnc.StockSimulationSession;
import machinekit.ui.StockSimulationKind.StockSimulationStore;
import nativekit.scene.ChangeSet;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.NodeId;
import nativekit.scene.Transaction;
import nativekit.scene.Transform;
import nativekit.scene.TransformUpdate;

/** Shows derived geometry in place of authored objects: simulated stock and the runtime meshes of machines and previews. */
class SceneRuntimeGeometry {
  public static function plainGeometry(owner:EditorScene, id:String, kind:String, width:Float,
      height:Float, depth:Float):GeometryData return kind == StockSimulationSession.KIND ? stockSimulationFor(owner, id,
    width,
    height,
    depth).geometry() : EditorSceneRenderBridge.boxGeometry(width,
    height,
    depth);

  static function stockSimulationFor(owner:EditorScene, id:String, width:Float, height:Float,
      depth:Float):StockSimulationSession {
    final sessions = owner.extensions.getOrCreate(StockSimulationStore.SCENE_KEY,
      () -> StockSimulationStore()).sessions;
    final existing = sessions.get(id);
    if (existing != null
      && existing.width == width && existing.height == height && existing.depth == depth) {
      return existing;
    }
    final created = StockSimulationSession(width, height, depth);
    existing?.dispose();
    sessions.set(id, created);
    return created;
  }

  @:borrowed public static function stockSimulation(owner:EditorScene, id:String):StockSimulationSession {
    final item = owner.requiredObject(id);
    if (item.kind != StockSimulationSession.KIND) throw 'Scene object "$id" is not a stock simulation';
    return stockSimulationFor(owner, id, item.width, item.height, item.depth);
  }

  public static function setStockSimulationPosition(owner:EditorScene, id:String, position:Int):Void {
    final session = stockSimulation(owner, id);
    if (position == session.position()) return;
    session.seek(position);
    refreshStockSimulation(owner, id, session);
  }

  public static function setStockSimulationColouring(owner:EditorScene, id:String, mode:String):Void {
    final session = stockSimulation(owner, id);
    if (mode == session.colorBy) return;
    session.setColorBy(mode);
    refreshStockSimulation(owner, id, session);
  }

  static function refreshStockSimulation(owner:EditorScene, id:String, session:StockSimulationSession):Void {
    final runtime = owner.runtimeFor(id);
    owner.setGeometryData(runtime.geometry, session.geometry());
    owner.publish([runtime.node], false);
  }

  public static function setRuntimeGeometry(owner:EditorScene, id:String, data:GeometryData):Void {
    updateRuntimeGeometry(owner, id, data);
  }

  public static function setRuntimeGeometries(owner:EditorScene, changed:Map<String, GeometryData>):Void {
    final updated:Array<NodeId> = [];
    try {
      for (id => data in changed) updateRuntimeGeometry(owner, id, data, updated);
    } catch (error:Exception) {
      // Keep derived caches consistent with any geometry already accepted by SceneKit.
      if (updated.length > 0) owner.publishRuntimeNodes(updated);
      throw error;
    }
    if (updated.length > 0) owner.publishRuntimeNodes(updated);
  }

  static function updateRuntimeGeometry(owner:EditorScene, id:String, data:GeometryData, ?updated:Array<NodeId>):Void {
    final runtime = owner.runtimeFor(id);
    final owned = owner.ownedRuntimeGeometry.get(id);
    if (owned != null && owned == runtime.geometry) {
      owner.setGeometryData(owned, data);
      if (updated == null) owner.publishRuntimeNodes([runtime.node]);
      else updated.push(runtime.node);
      return;
    }
    var geometry:Null<Geometry> = null;
    final transaction = owner.scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      geometry = owner.scene.createGeometry();
      owner.setGeometryData(geometry, data);
      transaction.setGeometry(runtime.node, geometry);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      geometry?.dispose();
      throw error;
    }
    if (!owner.runtimeOriginalGeometry.exists(id)) owner.runtimeOriginalGeometry.set(id, runtime.geometry);
    owner.bridge.attach(id, runtime.node, geometry, runtime.material);
    owner.ownedRuntimeGeometry.set(id, geometry);
    if (updated == null) {
      owner.publishRuntimeNodes([runtime.node], changes);
    }
    else {
      changes?.dispose();
      updated.push(runtime.node);
    }
  }

  public static function clearRuntimeGeometry(owner:EditorScene, id:String):Void {
    final owned = owner.ownedRuntimeGeometry.get(id);
    final original = owner.runtimeOriginalGeometry.get(id);
    final parts = owner.runtimeParts.get(id);
    if (owned == null && parts == null) return;
    final runtime = owner.runtimeFor(id);
    final transaction = owner.scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      if (parts != null) {
        for (node in parts.nodes) transaction.destroyNode(node);
      }
      if (original != null) transaction.setGeometry(runtime.node, original);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    parts?.release(owner.bridge);
    if (original != null) owner.bridge.attach(id, runtime.node, original, runtime.material);
    owned?.dispose();
    owner.ownedRuntimeGeometry.remove(id);
    owner.runtimeOriginalGeometry.remove(id);
    owner.runtimeParts.remove(id);
    owner.publishRuntimeNodes([runtime.node], changes);
  }

  public static function runtimePartNodes(owner:EditorScene, id:String):Array<NodeId> {
    final parts = owner.runtimeParts.get(id);
    return parts == null ? [] : [for (index in 0...parts.count) if (parts.nodes.exists(index)) parts.nodes.get(index)];
  }

  public static function pruneRuntimeGeometry(owner:EditorScene):Void {
    final ids:Map<String, Bool> = Map();
    for (id in owner.ownedRuntimeGeometry.keys()) ids.set(id, true);
    for (id in owner.runtimeParts.keys()) ids.set(id, true);
    for (id in ids.keys()) {
      final runtime = owner.bridge.runtime(id);
      final owned = owner.ownedRuntimeGeometry.get(id);
      var gone = true;
      if (runtime != null && owner.object(id) != null) {
        if (owned == null || runtime.geometry == owned) continue;
        gone = false;
      }
      final parts = owner.runtimeParts.get(id);
      if (parts != null) {
        // A removed object's parts went in the reconciler's transaction; a replaced one's go now.
        if (!gone) {
          final transaction = owner.scene.beginTransaction();
          try {
            for (node in parts.nodes) transaction.destroyNode(node);
            owner.presentation.queueRenderChanges(transaction.commitWithChanges());
          } catch (error:Exception) {
            transaction.dispose();
            throw error;
          }
        }
        parts.release(owner.bridge);
      }
      final original = owner.runtimeOriginalGeometry.get(id);
      owner.ownedRuntimeGeometry.remove(id);
      owner.runtimeOriginalGeometry.remove(id);
      owner.runtimeParts.remove(id);
      if (original != null) EditorSceneRenderBridge.releaseGeometry(owner, original);
    }
  }

  public static function setRuntimeGeometryParts(owner:EditorScene, id:String, count:Int,
      changed:Map<Int, GeometryData>):Void {
    final runtime = owner.runtimeFor(id);
    var existing = owner.runtimeParts.get(id);
    if (existing != null && existing.count != count) {
      releaseRuntimeParts(owner, id);
      existing = null;
    }
    final parts = existing ?? RuntimeGeometryParts(count);
    if (existing == null) {
      // The parts show the object, so its own geometry is hidden behind an empty one.
      setRuntimeGeometry(owner, id, GeometryData());
      owner.runtimeParts.set(id, parts);
    }
    final updated:Array<NodeId> = [];
    final created:Array<{index:Int, node:NodeId, geometry:Geometry}> = [];
    var transaction:Null<Transaction> = null;
    try {
      for (index => value in changed) {
        if (index < 0 || index >= count) throw 'Runtime geometry part $index of $count';
        final data = value;
        if (data == null) continue;
        final existingNode = parts.nodes.get(index);
        final existingGeometry = parts.geometries.get(index);
        if (existingNode != null && existingGeometry != null) {
          owner.setGeometryData(existingGeometry, data);
          updated.push(existingNode);
          continue;
        }
        final open = transaction ?? owner.scene.beginTransaction();
        transaction = open;
        final geometry = owner.scene.createGeometry();
        created.push({index: index, node: open.createNode(), geometry: geometry});
        owner.setGeometryData(geometry, data);
        final node = created[created.length - 1].node;
        open.setName(node, '$id part $index');
        open.setParent(node, runtime.node);
        open.setGeometry(node, geometry);
        open.setMaterial(node, runtime.material);
      }
    } catch (error:Exception) {
      transaction?.dispose();
      for (part in created) part.geometry.dispose();
      throw error;
    }
    final changes:Null<ChangeSet> = transaction?.commitWithChanges();
    for (part in created) {
      parts.nodes.set(part.index, part.node);
      parts.geometries.set(part.index, part.geometry);
      owner.bridge.mapNode(part.node, id);
      updated.push(part.node);
    }
    owner.publishRuntimeNodes(updated, changes);
  }

  public static function setRuntimeGeometryPartTransform(owner:EditorScene, id:String, index:Int,
      transform:Transform):Void
    setRuntimeGeometryPartTransforms(owner, [id => [index => transform]]);

  public static function setRuntimeGeometryPartTransforms(owner:EditorScene,
      changed:Map<String, Map<Int, Transform>>):Void {
    final updates:Array<TransformUpdate> = [];
    final moved:Array<NodeId> = [];
    final accepted:Array<{parts:RuntimeGeometryParts, index:Int, values:Array<Float>}> = [];
    for (id => transforms in changed) {
      final parts = owner.runtimeParts.get(id);
      for (index => transform in transforms) {
        final node = parts?.nodes?.get(index);
        if (parts == null || node == null) throw 'Runtime geometry part absent: $id/$index';
        final values = [for (i in 0...16) transform.element(i)];
        final previous = parts.transforms.get(index);
        var same = previous != null;
        if (previous != null) {
          for (i in 0...16) {
            if (values[i] != previous[i]) {
              same = false;
              break;
            }
          }
        }
        if (same) continue;
        updates.push(TransformUpdate(node, transform));
        moved.push(node);
        accepted.push({parts: parts, index: index, values: values});
      }
    }
    if (updates.length == 0) return;
    final transaction = owner.scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      transaction.setTransforms(updates);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    for (part in accepted) part.parts.transforms.set(part.index, part.values);
    owner.publishRuntimeNodes(moved, changes);
  }

  static function releaseRuntimeParts(owner:EditorScene, id:String):Void {
    final parts = owner.runtimeParts.get(id);
    if (parts == null) return;
    owner.runtimeParts.remove(id);
    final transaction = owner.scene.beginTransaction();
    defer transaction.dispose();
    for (node in parts.nodes) {
      owner.bridge.unmapNode(node);
      transaction.destroyNode(node);
    }
    transaction.commit();
    for (geometry in parts.geometries) geometry.dispose();
  }

  public static function pruneStockSimulations(owner:EditorScene):Void {
    final store = owner.extensions.get(StockSimulationStore.SCENE_KEY);
    if (store == null) return;
    final sessions = store.sessions;
    for (id in [for (key in sessions.keys()) key]) {
      final item = owner.object(id);
      if (item == null || item.kind != StockSimulationSession.KIND) {
        final session = sessions.get(id);
        session?.dispose();
        sessions.remove(id);
      }
    }
  }
}
