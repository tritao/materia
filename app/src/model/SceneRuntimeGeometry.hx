package app.model;

import app.EditorScene;
import app.EditorScene.RuntimeGeometryParts;
import app.StockSimulationSession;
import nativekit.scene.ChangeSet;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.NodeId;
import nativekit.scene.Transaction;
import nativekit.scene.Transform;
import nativekit.scene.TransformUpdate;

/** Shows derived geometry in place of authored objects: simulated stock and the runtime meshes of machines and previews. */
@:access(app.EditorScene) class SceneRuntimeGeometry {
  public static function plainGeometry(owner:EditorScene, id:String, kind:String, width:Float,
      height:Float, depth:Float):GeometryData return kind == StockSimulationSession.KIND ? stockSimulationFor(owner, id,
    width,
    height,
    depth).geometry() : EditorScene.boxGeometry(width,
    height,
    depth);

  static function stockSimulationFor(owner:EditorScene, id:String, width:Float, height:Float,
      depth:Float):StockSimulationSession {
    var existing = owner.stockSimulations.get(id);
    if (existing != null
      && existing.width == width && existing.height == height && existing.depth == depth) return existing;
    var created = new StockSimulationSession(width, height, depth);
    if (existing != null) existing.dispose();
    owner.stockSimulations.set(id, created);
    return created;
  }

  @:borrowed public static function stockSimulation(owner:EditorScene, id:String):StockSimulationSession {
    var item = owner.requiredObject(id);
    if (item.kind != StockSimulationSession.KIND) throw 'Scene object "$id" is not a stock simulation';
    return stockSimulationFor(owner, id, item.width, item.height, item.depth);
  }

  public static function setStockSimulationPosition(owner:EditorScene, id:String, position:Int):Void {
    var session = stockSimulation(owner, id);
    if (position == session.position()) return;
    session.seek(position);
    refreshStockSimulation(owner, id, session);
  }

  public static function setStockSimulationColouring(owner:EditorScene, id:String, mode:String):Void {
    var session = stockSimulation(owner, id);
    if (mode == session.colorBy) return;
    session.setColorBy(mode);
    refreshStockSimulation(owner, id, session);
  }

  static function refreshStockSimulation(owner:EditorScene, id:String, session:StockSimulationSession):Void {
    var runtime = owner.runtimeFor(id);
    owner.setGeometryData(runtime.geometry, session.geometry());
    owner.publish([runtime.node], false);
  }

  public static function setRuntimeGeometry(owner:EditorScene, id:String, data:GeometryData):Void {
    updateRuntimeGeometry(owner, id, data);
  }

  public static function setRuntimeGeometries(owner:EditorScene, changed:Map<String, GeometryData>):Void {
    var updated:Array<NodeId> = [];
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
    var runtime = owner.runtimeFor(id);
    var owned = owner.ownedRuntimeGeometry.get(id);
    if (owned != null && owned == runtime.geometry) {
      owner.setGeometryData(owned, data);
      if (updated == null) owner.publishRuntimeNodes([runtime.node]);
      else updated.push(runtime.node);
      return;
    }
    var geometry:Null<Geometry> = null;
    var transaction = owner.scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      geometry = owner.scene.createGeometry();
      owner.setGeometryData(geometry, data);
      transaction.setGeometry(runtime.node, geometry);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      if (geometry != null) geometry.dispose();
      throw error;
    }
    if (!owner.runtimeOriginalGeometry.exists(id)) owner.runtimeOriginalGeometry.set(id, runtime.geometry);
    owner.bridge.attach(id, runtime.node, geometry, runtime.material);
    owner.ownedRuntimeGeometry.set(id, geometry);
    if (updated == null) owner.publishRuntimeNodes([runtime.node], changes);
    else {
      if (changes != null) changes.dispose();
      updated.push(runtime.node);
    }
  }

  public static function clearRuntimeGeometry(owner:EditorScene, id:String):Void {
    var owned = owner.ownedRuntimeGeometry.get(id), original = owner.runtimeOriginalGeometry.get(id);
    var parts = owner.runtimeParts.get(id);
    if (owned == null && parts == null) return;
    var runtime = owner.runtimeFor(id);
    var transaction = owner.scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      if (parts != null) for (node in parts.nodes) transaction.destroyNode(node);
      if (original != null) transaction.setGeometry(runtime.node, original);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    if (parts != null) parts.release(owner.bridge);
    if (original != null) owner.bridge.attach(id, runtime.node, original, runtime.material);
    if (owned != null) owned.dispose();
    owner.ownedRuntimeGeometry.remove(id);
    owner.runtimeOriginalGeometry.remove(id);
    owner.runtimeParts.remove(id);
    owner.publishRuntimeNodes([runtime.node], changes);
  }

  public static function runtimePartNodes(owner:EditorScene, id:String):Array<NodeId> {
    var parts = owner.runtimeParts.get(id);
    return parts == null ? [] : [for (index in 0...parts.count) if (parts.nodes.exists(index)) parts.nodes.get(index)];
  }

  public static function pruneRuntimeGeometry(owner:EditorScene):Void {
    var ids:Map<String, Bool> = new Map();
    for (id in owner.ownedRuntimeGeometry.keys()) ids.set(id, true);
    for (id in owner.runtimeParts.keys()) ids.set(id, true);
    for (id in ids.keys()) {
      var runtime = owner.bridge.runtime(id);
      var owned = owner.ownedRuntimeGeometry.get(id);
      var gone = true;
      if (runtime != null && owner.object(id) != null) {
        if (owned == null || runtime.geometry == owned) continue;
        gone = false;
      }
      var parts = owner.runtimeParts.get(id);
      if (parts != null) {
        // A removed object's parts went in the reconciler's transaction; a replaced one's go now.
        if (!gone) {
          var transaction = owner.scene.beginTransaction();
          try {
            for (node in parts.nodes) transaction.destroyNode(node);
            owner.queueRenderChanges(transaction.commitWithChanges());
          } catch (error:Exception) {
            transaction.dispose();
            throw error;
          }
        }
        parts.release(owner.bridge);
      }
      var original = owner.runtimeOriginalGeometry.get(id);
      owner.ownedRuntimeGeometry.remove(id);
      owner.runtimeOriginalGeometry.remove(id);
      owner.runtimeParts.remove(id);
      if (original != null) owner.releaseGeometry(original);
    }
  }

  public static function setRuntimeGeometryParts(owner:EditorScene, id:String, count:Int,
      changed:Map<Int, GeometryData>):Void {
    var runtime = owner.runtimeFor(id);
    var existing = owner.runtimeParts.get(id);
    if (existing != null && existing.count != count) {
      releaseRuntimeParts(owner, id);
      existing = null;
    }
    var parts = existing == null ? new RuntimeGeometryParts(count) : existing;
    if (existing == null) {
      // The parts show the object, so its own geometry is hidden behind an empty one.
      setRuntimeGeometry(owner, id, new GeometryData());
      owner.runtimeParts.set(id, parts);
    }
    var updated:Array<NodeId> = [];
    var created:Array<{index:Int, node:NodeId, geometry:Geometry}> = [];
    var transaction:Null<Transaction> = null;
    try {
      for (index in changed.keys()) {
        if (index < 0 || index >= count) throw 'Runtime geometry part $index of $count';
        var data = changed.get(index);
        if (data == null) continue;
        var existingNode = parts.nodes.get(index);
        var existingGeometry = parts.geometries.get(index);
        if (existingNode != null && existingGeometry != null) {
          owner.setGeometryData(existingGeometry, data);
          updated.push(existingNode);
          continue;
        }
        var open = transaction == null ? owner.scene.beginTransaction() : transaction;
        transaction = open;
        var geometry = owner.scene.createGeometry();
        created.push({index: index, node: open.createNode(), geometry: geometry});
        owner.setGeometryData(geometry, data);
        var node = created[created.length - 1].node;
        open.setName(node, '$id part $index');
        open.setParent(node, runtime.node);
        open.setGeometry(node, geometry);
        open.setMaterial(node, runtime.material);
      }
    } catch (error:Exception) {
      if (transaction != null) transaction.dispose();
      for (part in created) part.geometry.dispose();
      throw error;
    }
    var changes:Null<ChangeSet> = transaction == null ? null : transaction.commitWithChanges();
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
    var updates:Array<TransformUpdate> = [], moved:Array<NodeId> = [];
    var accepted:Array<{parts:RuntimeGeometryParts, index:Int, values:Array<Float>}> = [];
    for (id => transforms in changed) {
      var parts = owner.runtimeParts.get(id);
      for (index => transform in transforms) {
        var node = parts == null ? null : parts.nodes.get(index);
        if (parts == null || node == null) throw 'Runtime geometry part absent: $id/$index';
        var values = [for (i in 0...16) transform.element(i)], previous = parts.transforms.get(index);
        var same = previous != null;
        if (previous != null) for (i in 0...16) if (values[i] != previous[i]) {
          same = false;
          break;
        }
        if (same) continue;
        updates.push(new TransformUpdate(node, transform));
        moved.push(node);
        accepted.push({parts: parts, index: index, values: values});
      }
    }
    if (updates.length == 0) return;
    var transaction = owner.scene.beginTransaction(), changes:Null<ChangeSet> = null;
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
    var parts = owner.runtimeParts.get(id);
    if (parts == null) return;
    owner.runtimeParts.remove(id);
    var transaction = owner.scene.beginTransaction();
    defer transaction.dispose();
    for (node in parts.nodes) {
      owner.bridge.unmapNode(node);
      transaction.destroyNode(node);
    }
    transaction.commit();
    for (geometry in parts.geometries) geometry.dispose();
  }

  public static function pruneStockSimulations(owner:EditorScene):Void {
    for (id in [for (key in owner.stockSimulations.keys()) key]) {
      var item = owner.object(id);
      if (item == null || item.kind != StockSimulationSession.KIND) {
        var session = owner.stockSimulations.get(id);
        if (session != null) session.dispose();
        owner.stockSimulations.remove(id);
      }
    }
  }
}
