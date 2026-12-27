package app.simulation;

import app.ui.EditorScene;
import machinekit.process.foam.WireCuttingStock.WireStock;
import machinekit.process.foam.WireCuttingStock.WireStockPose;
import nativekit.scene.Geometry;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import nativekit.scene.Transform;
import processkit.session.AssemblyRobot;
import projectkit.scene.ProjectSceneId;
import std.Int64;

private class WirePieceView {
  public final piece:WireStock;
  public final nodes:Map<Int, NodeId> = new Map();
  public final geometry:Map<Int, Geometry> = new Map();
  public var count:Int = 0;
  public var pose:Array<Float> = [];
  public var shown:Bool = false;

  public function new(piece:WireStock) {
    this.piece = piece;
  }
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
  final editor:EditorScene;
  final scene:Scene;
  final material:Material;
  var pieces:Array<WirePieceView> = [];
  var display:WireStockDisplay = {sources: [], nodes: []};
  final installed = new Map<String, Bool>();
  final installedNodes = new Map<String, NodeId>();
  var disposed = false;

  public function new(editor:EditorScene) {
    this.editor = editor;
    scene = editor.runtimeContentScene();
    material = scene.createMaterial();
    scene.setMaterialData(material, MaterialData.opaque(1, 1, 1).setRoughness(0.9));
  }

  public function nodeIds():Array<NodeId> {
    var nodes:Array<NodeId> = [];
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
    var retained:Array<WirePieceView> = [];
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
      var piece = current[i];
      var view:Null<WirePieceView> = null;
      for (entry in pieces) {
        if (entry.piece == piece) {
          view = entry;
          break;
        }
      }
      if (view == null) {
        view = new WirePieceView(piece);
        pieces.push(view);
        // A newly released component needs its first mesh immediately, rather
        // than waiting for the next periodic refresh of existing pieces.
        piece.requestPreview();
      }
      update(view, poses == null ? piece.bodyPose() : poses[i]);
    }
    // Publish only a fresh array: UI code cannot race a mutation of this list.
    var ready:Array<String> = [];
    for (piece in current) {
      var source = ProjectSceneId.of(piece.occurrence);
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
    var retiring = [
      for (view in pieces)
        if (!current.contains(view.piece) && ready.contains(ProjectSceneId.of(view.piece.occurrence))) view
    ];
    var showing = [
      for (view in pieces)
        if (!view.shown && current.contains(view.piece)
        && ready.contains(ProjectSceneId.of(view.piece.occurrence)))
        view
    ];
    if (retiring.length > 0 || showing.length > 0) {
      var transaction = scene.beginTransaction(), nodes:Array<NodeId> = [];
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
        var changes = transaction.commitWithChanges();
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
    var bindings:Array<{source:String, node:NodeId}> = [];
    for (view in pieces) {
      if (view.shown) {
        var source = ProjectSceneId.of(view.piece.occurrence);
        if (!ready.contains(source)) ready.push(source);
        for (node in view.nodes) bindings.push({source: source, node: node});
      }
    }
    display = {sources: ready, nodes: bindings};
  }

  function update(view:WirePieceView, body:WireStockPose):Void {
    var delivery = view.piece.takePreview();
    var pose = body.position.concat(body.rotation), moved = view.pose.length != pose.length;
    if (!moved) {
      for (i in 0...pose.length) {
        if (view.pose[i] != pose[i]) moved = true;
      }
    }
    if (delivery == null && !moved) return;
    if (delivery != null && view.count != 0 && view.count != delivery.count)
      throw "Wire material preview changed its lattice chunk layout";
    var transform = Transform.identity();
    for (column in 0...3) {
      var axis = [0.0, 0.0, 0.0];
      axis[column] = 1;
      var rotated = AssemblyRobot.rotate(body.rotation, axis);
      for (row in 0...3) transform.set(column * 4 + row, rotated[row]);
    }
    transform.translated(body.position[0], body.position[1], body.position[2]);
    var transaction = scene.beginTransaction(), updated:Array<NodeId> = [];
    var created:Array<{index:Int, node:NodeId, geometry:Geometry}> = [];
    try {
      if (delivery != null) {
        for (index => value in delivery.updates) {
          if (index < 0 || index >= delivery.count) throw "Wire material preview has an invalid chunk index";
          var geometryData = value;
          if (geometryData == null) continue;
          var geometry = view.geometry.get(index), node = view.nodes.get(index);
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
      var changes = transaction.commitWithChanges();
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
    var captured = display, ready = captured.sources;
    var current = new Map<String, Bool>();
    for (binding in captured.nodes) {
      var key = Int64.toStr(binding.node.stableValue());
      current.set(key, true);
      if (!installedNodes.exists(key)) {
        editor.setRuntimeNodeSource(binding.node, binding.source);
        installedNodes.set(key, binding.node);
      }
    }
    var retiredNodes = [for (key in installedNodes.keys()) if (!current.exists(key)) key];
    for (key in retiredNodes) {
      var retiredNode = installedNodes.get(key);
      if (retiredNode != null) editor.setRuntimeNodeSource(retiredNode, null);
      installedNodes.remove(key);
    }
    var retired = [for (source in installed.keys()) if (!ready.contains(source)) source];
    for (source in retired) {
      editor.clearRuntimeGeometry(source);
      installed.remove(source);
    }
    for (source in ready) {
      if (!installed.exists(source)) {
        editor.setRuntimeGeometryParts(source, 0, new Map());
        installed.set(source, true);
      }
    }
  }

  function release(view:WirePieceView):Void {
    if (!scene.isDisposed()) {
      var transaction = scene.beginTransaction();
      defer transaction.dispose();
      for (node in view.nodes) transaction.destroyNode(node);
      var changes = transaction.commitWithChanges();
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
