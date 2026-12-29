package materia.cad.ui;

import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.Material;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;

/** Display-only overlay resource tracked for a single highlighted source face (or whole preview body when `face < 0`). */
typedef SourceFaceEntry = {
  id:String,
  snapshot:String,
  node:NodeId,
  face:Int,
  owned:Bool,
  geometry:Geometry
}

/** One source-feature highlight target: an object id, a display label, and its face indices (`-1` for the whole body). */
typedef SourceFaceTarget = {
  id:String,
  label:String,
  faces:Array<Int>
}

/** Minimal scene host contract required by `SourceFacePresentation`. */
interface SourceFaceHost {
  @:borrowed public function scene():Scene;
  public function selectionMaterial():Material;
  public function targets():Array<SourceFaceTarget>;
  public function meshSnapshot(id:String):Null<String>;
  public function previewMeshSnapshot(id:String):Null<String>;
  public function previewFaceGeometry(snapshot:String, face:Int):Null<GeometryData>;
  public function runtimeGeometry(id:String):Geometry;
  public function worldTransform(id:String):Transform;
  public function isVisible(id:String):Bool;
  public function cosmeticFaceNode(id:String, face:Int):Null<NodeId>;
  public function publish():Void;
}

/** Display-only face overlays. They add no occurrence, mass or independent pick target. */
class SourceFacePresentation {
  public final entries:Map<String, SourceFaceEntry> = [];
  public var active:Array<String> = [];

  public function new() {}

  function entry(key:String):SourceFaceEntry {
    final found = entries.get(key);
    if (found == null) throw "Missing source highlight resource";
    return found;
  }

  public function prepare(host:SourceFaceHost):Void {
    final targets = host.targets();
    active = [];
    final stale:Array<String> = [];
    for (key => current in entries) {
      if (host.meshSnapshot(current.id) != current.snapshot) stale.push(key);
    }
    final targetScene = host.scene();
    if (stale.length > 0) {
      final edit = targetScene.beginTransaction();
      defer edit.dispose();
      for (key in stale) edit.destroyNode(entry(key).node);
      edit.commit();
      for (key in stale) {
        if (entry(key).owned) entry(key).geometry.dispose();
        entries.remove(key);
      }
      host.publish();
    }
    var changed = false;
    for (target in targets) {
      final id = target.id;
      final meshSnapshot = host.previewMeshSnapshot(id);
      if (meshSnapshot == null) continue;
      for (face in target.faces) {
        final key = id + ":" + face;
        if (active.contains(key)) continue;
        active.push(key);
        if (entries.exists(key)) continue;
        final data = face < 0 ? null : host.previewFaceGeometry(meshSnapshot, face);
        if (face >= 0 && data == null) continue;
        final geometry = face < 0 ? host.runtimeGeometry(id) : targetScene.createGeometry();
        try {
          if (data != null) targetScene.setGeometryData(geometry, data);
          final edit = targetScene.beginTransaction();
          try {
            final node = edit.createNode();
            edit.setName(node, "Source surface " + target.label);
            edit.setVisibility(node, false);
            edit.setGeometry(node, geometry);
            edit.setMaterial(node, host.selectionMaterial());
            edit.setTransform(node, host.worldTransform(id));
            edit.commit();
            entries.set(key,
              {id: id, snapshot: meshSnapshot, node: node, face: face, owned: face >= 0, geometry: geometry});
          } catch (error:Exception) {
            edit.dispose();
            throw error;
          }
        } catch (error:Exception) {
          if (face >= 0) geometry.dispose();
          throw error;
        }
        changed = true;
      }
    }
    if (changed) host.publish();
  }

  public function owner(node:NodeId):Null<String> {
    for (current in entries) {
      if (current.node.equals(node)) return current.id;
    }
    return null;
  }

  public function face(node:NodeId):Int {
    for (current in entries) {
      if (current.node.equals(node)) return current.face;
    }
    return -1;
  }

  /**
   * The textured overlays of the selected source faces: a face drawn with a pattern (a knurl, a scale, a thread) is selected by
   * tinting that overlay, because a plain selection face drawn over it would hide the pattern.
   */
  public function texturedNodes(host:SourceFaceHost, cosmetic:Bool):Array<NodeId> {
    final result:Array<NodeId> = [];
    if (!cosmetic) return result;
    for (key in active) {
      final current = entries.get(key);
      if (current == null || current.face < 0 || !host.isVisible(current.id)) continue;
      final node = host.cosmeticFaceNode(current.id, current.face);
      if (node != null) result.push(node);
    }
    return result;
  }

  public function apply(host:SourceFaceHost, view:SceneView, cosmetic:Bool = false):Void {
    final material = host.selectionMaterial();
    for (key in active) {
      final current = entries.get(key);
      if (current == null) continue;
      if (cosmetic && current.face >= 0 && host.cosmeticFaceNode(current.id, current.face) != null) continue;
      // The overlay is forced visible in this view, so a hidden owner must keep it from showing: it would float where the part was.
      if (!host.isVisible(current.id)) continue;
      view.setPose(current.node, host.worldTransform(current.id));
      view.setVisibility(current.node, true);
      view.setDiagnosticTint(current.node, material);
    }
  }

  public function dispose(host:SourceFaceHost):Void {
    if (!entries.keys().hasNext()) return;
    final edit = host.scene().beginTransaction();
    defer edit.dispose();
    for (current in entries) edit.destroyNode(current.node);
    edit.commit();
    for (current in entries) {
      if (current.owned) current.geometry.dispose();
    }
    entries.clear();
    active = [];
  }
}
