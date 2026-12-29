package materia.machine.process.foam;

import materia.machine.process.foam.WireCuttingStock.WireStock;
import materia.machine.process.foam.WireCuttingStock.WireStockPose;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionRuntimeGeometry;
import materia.project.scene.ProjectSceneId;
import nativekit.scene.Geometry;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import nativekit.scene.Transform;
import std.Int64;

private class WirePieceView {
  public final nodes:Map<Int, NodeId> = Map();
  public final geometry:Map<Int, Geometry> = Map();
  public var count:Int = 0;
  public var pose:Array<Float> = [];
  public var shown:Bool = false;

  public function new(public final piece:WireStock) {}
}

private typedef WireStockDisplay = {
  final sources:Array<String>;
  final nodes:Array<{source:String, node:NodeId}>;
}

/**
 * Native chunk nodes in each piece's centred material frame. Only the cutting
 * owner touches pieces or preview workers. The UI consumes a replaced array of
 * ready source IDs and owns only its authored-geometry overrides.
 */
class WireStockVisuals implements std.Disposable {
  final scene:Scene;
  final material:Material;
  var pieces:Array<WirePieceView> = [];
  var display:WireStockDisplay = {sources: [], nodes: []};
  final installed = Map<String, Bool>();
  final installedNodes = Map<String, NodeId>();
  var disposed = false;

  public function new(final editor:SessionRuntimeGeometry) {
    scene = editor.runtimeContentScene();
    material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(1, 1, 1).setRoughness(0.9));
  }

  public function nodeIds():Array<NodeId> {
    final nodes:Array<NodeId> = [];
    for (view in pieces) {
      if (view.shown) {
        for (node in view.nodes) nodes.push(node);
      }
    }
    return nodes;
  }

  /** Owner only; no stock or worker is retained by the UI. */
  public function prepare(current:Array<WireStock>, ?poses:Array<WireStockPose>):Void {
    if (disposed) throw "Wire material display has been disposed";
    if (poses != null && poses.length != current.length)
      throw "Wire material display lost a captured body pose";
    final retained:Array<WirePieceView> = [];
    for (view in pieces) {
      var hasSource = false;
      for (piece in current) {
        if (piece.occurrence == view.piece.occurrence) hasSource = true;
      }
      if (!hasSource) release(view);
      else retained.push(view);
    }
    pieces = retained;
    for (i in 0...current.length) {
      final piece = current[i];
      var view:Null<WirePieceView> = null;
      for (entry in pieces) {
        if (entry.piece == piece) {
          view = entry;
          break;
        }
      }
      if (view == null) {
        view = WirePieceView(piece);
        pieces.push(view);
        // A newly released component needs its first mesh immediately, rather
        // than waiting for the next periodic refresh of existing pieces.
        piece.requestPreview();
      }
      update(view, poses == null ? piece.bodyPose() : poses[i]);
    }
    // Publish only a fresh array: UI code cannot race a mutation of this list.
    final ready:Array<String> = [];
    for (piece in current) {
      final source = ProjectSceneId.of(piece.occurrence);
      if (ready.contains(source)) continue;
      var complete = true;
      for (view in pieces) {
        if (view.piece.occurrence == piece.occurrence && current.contains(view.piece)) {
          var count = 0;
          for (_ in view.nodes) count++;
          if (view.count == 0 || count != view.count) complete = false;
        }
      }
      if (complete) ready.push(source);
    }
    // Keep the last complete visual until all replacement chunks arrive. New
    // chunks start hidden; reveal them and retire the aggregate atomically.
    // This avoids flashing the uncut CAD solid while a split is meshing.
    final retiring = [
      for (view in pieces)
        if (!current.contains(view.piece) && ready.contains(ProjectSceneId.of(view.piece.occurrence))) view
    ];
    final showing = [
      for (view in pieces)
        if (!view.shown && current.contains(view.piece)
        && ready.contains(ProjectSceneId.of(view.piece.occurrence)))
        view
    ];
    if (retiring.length > 0 || showing.length > 0) {
      final transaction = scene.beginTransaction();
      final nodes:Array<NodeId> = [];
      try {
        for (view in retiring) {
          for (node in view.nodes) transaction.destroyNode(node);
        }
        for (view in showing) {
          for (node in view.nodes) {
            transaction.setVisibility(node, true);
            nodes.push(node);
          }
        }
        final changes = transaction.commitWithChanges();
        for (view in showing) view.shown = true;
        for (view in retiring) {
          pieces.remove(view);
          for (geometry in view.geometry) geometry.dispose();
        }
        editor.publishRuntimeNodes(nodes, changes);
      } catch (error:Exception) {
        transaction.dispose();
        throw error;
      }
    }
    final bindings:Array<{source:String, node:NodeId}> = [];
    for (view in pieces) {
      if (view.shown) {
        final source = ProjectSceneId.of(view.piece.occurrence);
        if (!ready.contains(source)) ready.push(source);
        for (node in view.nodes) bindings.push({source: source, node: node});
      }
    }
    display = {sources: ready, nodes: bindings};
  }

  function update(view:WirePieceView, body:WireStockPose):Void {
    final delivery = view.piece.takePreview();
    final pose = body.position.concat(body.rotation);
    var moved = view.pose.length != pose.length;
    if (!moved) {
      for (i in 0...pose.length) {
        if (view.pose[i] != pose[i]) moved = true;
      }
    }
    if (delivery == null && !moved) return;
    if (delivery != null && view.count != 0 && view.count != delivery.count)
      throw "Wire material preview changed its lattice chunk layout";
    final transform = Transform.identity();
    for (column in 0...3) {
      final axis = [0.0, 0.0, 0.0];
      axis[column] = 1;
      final rotated = AssemblyRobot.rotate(body.rotation, axis);
      for (row in 0...3) transform.set(column * 4 + row, rotated[row]);
    }
    transform.translated(body.position[0], body.position[1], body.position[2]);
    final transaction = scene.beginTransaction();
    final updated:Array<NodeId> = [];
    final created:Array<{index:Int, node:NodeId, geometry:Geometry}> = [];
    try {
      if (delivery != null) {
        for (index => value in delivery.updates) {
          if (index < 0 || index >= delivery.count) throw "Wire material preview has an invalid chunk index";
          final geometryData = value;
          if (geometryData == null) continue;
          var geometry = view.geometry.get(index);
          var node = view.nodes.get(index);
          if (geometry == null || node == null) {
            geometry = scene.createGeometry();
            node = transaction.createNode();
            created.push({index: index, node: node, geometry: geometry});
            transaction.setGeometry(node, geometry);
            transaction.setMaterial(node, material);
            transaction.setName(node, view.piece.occurrence + " material " + index);
            transaction.setVisibility(node, view.shown);
            transaction.setTransform(node, transform);
          }
          scene.setGeometryData(geometry, geometryData);
          updated.push(node);
        }
      }
      if (moved) {
        for (node in view.nodes) {
          transaction.setTransform(node, transform);
          updated.push(node);
        }
      }
      final changes = transaction.commitWithChanges();
      for (entry in created) {
        view.nodes.set(entry.index, entry.node);
        view.geometry.set(entry.index, entry.geometry);
      }
      if (delivery != null) view.count = delivery.count;
      view.pose = pose;
      editor.publishRuntimeNodes(updated, changes);
    } catch (error:Exception) {
      transaction.dispose();
      for (entry in created) entry.geometry.dispose();
      throw error;
    }
  }

  /** UI only. A candidate that never presented owns no source overrides. */
  public function present():Void {
    final captured = display;
    final ready = captured.sources;
    final current = Map<String, Bool>();
    for (binding in captured.nodes) {
      final key = Int64.toStr(binding.node.stableValue());
      current.set(key, true);
      if (!installedNodes.exists(key)) {
        editor.setRuntimeNodeSource(binding.node, binding.source);
        installedNodes.set(key, binding.node);
      }
    }
    final retiredNodes = [for (key in installedNodes.keys()) if (!current.exists(key)) key];
    for (key in retiredNodes) {
      final retiredNode = installedNodes.get(key);
      if (retiredNode != null) editor.setRuntimeNodeSource(retiredNode, null);
      installedNodes.remove(key);
    }
    final retired = [for (source in installed.keys()) if (!ready.contains(source)) source];
    for (source in retired) {
      editor.clearRuntimeGeometry(source);
      installed.remove(source);
    }
    for (source in ready) {
      if (!installed.exists(source)) {
        editor.setRuntimeGeometryParts(source, 0, Map());
        installed.set(source, true);
      }
    }
  }

  function release(view:WirePieceView):Void {
    if (!scene.isDisposed()) {
      final transaction = scene.beginTransaction();
      defer transaction.dispose();
      for (node in view.nodes) transaction.destroyNode(node);
      final changes = transaction.commitWithChanges();
      editor.publishRuntimeNodes([], changes);
    }
    for (geometry in view.geometry) geometry.dispose();
  }

  /** Owner only. The next UI presentation restores original source geometry. */
  public function reset():Void {
    for (view in pieces) release(view);
    pieces = [];
    display = {sources: [], nodes: []};
  }

  /** Called after the owner stops, on the UI, before the editor is destroyed. */
  public function dispose():Void {
    if (disposed) return;
    reset();
    present();
    material.dispose();
    disposed = true;
  }
}
