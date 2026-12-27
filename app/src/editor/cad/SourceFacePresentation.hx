package app.editor.cad;

import app.ui.EditorScene;
import nativekit.scene.Geometry;
import nativekit.scene.NodeId;
import nativekit.scene.SceneView;

private typedef SourceFaceEntry = {id:String, snapshot:String, node:NodeId, face:Int, owned:Bool, geometry:Geometry};

/** Display-only face overlays. They add no occurrence, mass or independent pick target. */
class SourceFacePresentation {
  public final entries:Map<String, SourceFaceEntry> = [];
  function entry(key:String):SourceFaceEntry {
    final found = entries.get(key);
    if (found == null) throw "Missing source highlight resource";
    return found;
  }
  public var active:Array<String> = [];
  public function new() {}
  public function prepare(owner:EditorScene):Void {
    final selected = owner.sourceSelection;
    final project = owner.part;
    final targets:Array<{id:String, label:String, faces:Array<Int>}> = [];
    if (project != null) {
      final focus = project.focusedStep;
      if (focus != null) targets.push({id: project.objectId, label: focus.id, faces: project.highlightedFaces});
    } else if (selected != null) {
      for (feature in selected()) {
        targets.push({
          id: "project:" + feature.occurrence,
          label: feature.id,
          faces: feature.whole ? [-1] : feature.faces
        });
      }
    }
    active = [];
    final stale:Array<String> = [];
    for (key => entry in entries) {
      final item = owner.object(entry.id);
      if (item == null || item.meshSnapshot != entry.snapshot) stale.push(key);
    }
    if (stale.length > 0) {
      final edit = owner.scene.beginTransaction();
      defer edit.dispose();
      for (key in stale) edit.destroyNode(entry(key).node);
      edit.commit();
      for (key in stale) {
        if (entry(key).owned) entry(key).geometry.dispose();
        entries.remove(key);
      }
      owner.publish();
    }
    var changed = false;
    for (target in targets) {
      final id = target.id;
      final item = owner.object(id);
      if (item == null || item.kind != "cad-preview") continue;
      final meshSnapshot = item.meshSnapshot;
      if (meshSnapshot == null) continue;
      for (face in target.faces) {
        final key = id + ":" + face;
        if (active.contains(key)) continue;
        active.push(key);
        if (entries.exists(key)) continue;
        final data = face < 0 ? null : owner.previewGeometry(meshSnapshot).subelementGeometry(face);
        if (face >= 0 && data == null) continue;
        final geometry = face < 0 ? owner.runtimeFor(id).geometry : owner.scene.createGeometry();
        try {
          if (data != null) owner.scene.setGeometryData(geometry, data);
          final edit = owner.scene.beginTransaction();
          try {
            final node = edit.createNode();
            edit.setName(node, "Source surface " + target.label);
            edit.setVisibility(node, false);
            edit.setGeometry(node, geometry);
            edit.setMaterial(node, owner.selectionMaterial);
            edit.setTransform(node, owner.info(id).worldTransform());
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
    if (changed) owner.publish();
  }
  public function owner(node:NodeId):Null<String> {
    for (entry in entries) {
      if (entry.node.equals(node)) return entry.id;
    }
    return null;
  }
  public function face(node:NodeId):Int {
    for (entry in entries) {
      if (entry.node.equals(node)) return entry.face;
    }
    return -1;
  }
  /**
   * The textured overlays of the selected source faces: a face drawn with a pattern (a knurl, a scale, a thread) is selected by
   * tinting that overlay, because a plain selection face drawn over it would hide the pattern.
   */
  public function texturedNodes(owner:EditorScene, cosmetic:Bool):Array<NodeId> {
    final result:Array<NodeId> = [];
    if (!cosmetic) return result;
    for (key in active) {
      final entry = entries.get(key);
      if (entry == null || entry.face < 0 || !owner.isVisible(entry.id)) continue;
      final node = owner.presentation.threads.faceNode(entry.id, entry.face);
      if (node != null) result.push(node);
    }
    return result;
  }

  public function apply(owner:EditorScene, view:SceneView, cosmetic:Bool = false):Void {
    for (key in active) {
      final entry = entries.get(key);
      if (entry == null) continue;
      if (cosmetic && entry.face >= 0 && owner.presentation.threads.faceNode(entry.id, entry.face) != null) continue;
      // The overlay is forced visible in this view, so a hidden owner must keep it from showing: it would float where the part was.
      if (!owner.isVisible(entry.id)) continue;
      view.setPose(entry.node, owner.info(entry.id).worldTransform());
      view.setVisibility(entry.node, true);
      view.setDiagnosticTint(entry.node, owner.selectionMaterial);
    }
  }
  public function dispose(owner:EditorScene):Void {
    if (!entries.keys().hasNext()) return;
    final edit = owner.scene.beginTransaction();
    defer edit.dispose();
    for (entry in entries) edit.destroyNode(entry.node);
    edit.commit();
    for (entry in entries) {
      if (entry.owned) entry.geometry.dispose();
    }
    entries.clear();
    active = [];
  }
}
