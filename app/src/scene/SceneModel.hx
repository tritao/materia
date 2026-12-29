package app.scene;

import app.persistence.SceneCodec;
import app.scene.EditorScene.EditorSceneObject;
import haxeon.ui.editing.EditHistory.EditOperation;
import materia.cad.ui.CadRenderContributor;
import materia.project.scene.SceneObjectData;

typedef SceneRecordChange = {
  final id:String;
  final before:Null<SceneObjectData>;
  final after:Null<SceneObjectData>;
  final beforeIndex:Int;
  final afterIndex:Int;
}

/** Authored scene records and structural undo deltas. */
class SceneModel {
  public var objects:Array<EditorSceneObject> = [];
  public var nextObjectId:Int = 1;
  /** Called with the ID of each object `createDefault` adds, so a host can bring it into view. */
  public var onCreated:Null<(String) -> Void> = null;

  /** The least space left between a new object and the ones already there, in metres. */
  static inline final PLACEMENT_GAP:Float = 0.05;

  public function new() {}

  public function validateLabel(label:String):Void {
    if (label.trim() == ""
      || SceneCodec.containsNul(label)) {
      throw "Name cannot be empty or contain NUL";
    }
  }

  public function rename(item:EditorSceneObject, label:String):Void item.label = label;

  public function replaceRecordsWithUndo(owner:EditorScene, label:String, after:Array<SceneObjectData>,
      selection:String, cost:Int):Bool {
    final before = records();
    return owner.document.apply(EditOperation(label, () -> owner.replaceObjects(after, selection),
      () -> owner.replaceObjects(before, selection), null, null, null, cost));
  }

  public function allocateId(owner:EditorScene, prefix:String = "rectangle"):String {
    var id = prefix + "-" + nextObjectId;
    nextObjectId++;
    while (owner.object(id) != null) {
      id = prefix + "-" + nextObjectId;
      nextObjectId++;
    }
    return id;
  }

  public function createDefault(owner:EditorScene, kind:String, prefix:String, label:String,
      ?configure:(SceneObjectData) -> Void):Bool {
    if (!owner.canCreate()) return false;
    final data = records();
    final id = allocateId(owner, prefix);
    final record = owner.objectKinds.require(kind).createDefaultRecord(id);
    if (configure != null) configure(record);
    record.x = clearX(data, record);
    data.push(record);
    if (!changeObjects(owner, label, data, id)) return false;
    final created = onCreated;
    if (created != null) created(id);
    return true;
  }

  /** The first X at or right of the record's own, in whole centimetres past what is in the way, where its box is clear. */
  static function clearX(existing:Array<SceneObjectData>, record:SceneObjectData):Float {
    final half = halfExtents(record);
    var x = record.x;
    var moved = true;
    final boxes = [for (item in existing) {item: item, half: halfExtents(item)}];
    // Each move only goes right, past one more box, so this ends.
    while (moved) {
      moved = false;
      for (box in boxes) {
        final item = box.item;
        if (Math.abs(item.x - x) >= half[0] + box.half[0] || Math.abs(item.y - record.y) >= half[1] + box.half[1]
          || Math.abs(item.z - record.z) >= half[2] + box.half[2]) {
          continue;
        }
        x = Math.fceil((item.x + box.half[0] + half[0] + PLACEMENT_GAP) * 100.0) / 100.0;
        moved = true;
      }
    }
    return x;
  }

  /** Half the size, along the world axes, of the box around a placed object. */
  static function halfExtents(record:SceneObjectData):Array<Float> {
    final hx = Math.abs(record.width) / 2;
    final hy = Math.abs(record.height) / 2;
    final hz = Math.abs(record.depth) / 2;
    final rotation = record.rotation;
    if (rotation == null) return [hx, hy, hz];
    final x = rotation[0];
    final y = rotation[1];
    final z = rotation[2];
    final w = rotation[3];
    return [
      Math.abs(1 - 2 * (y * y + z * z)) * hx + Math.abs(2 * (x * y - z * w)) * hy + Math.abs(2 * (x * z + y * w)) * hz,
      Math.abs(2 * (x * y + z * w)) * hx + Math.abs(1 - 2 * (x * x + z * z)) * hy + Math.abs(2 * (y * z - x * w)) * hz,
      Math.abs(2 * (x * z - y * w)) * hx + Math.abs(2 * (y * z + x * w)) * hy + Math.abs(1 - 2 * (x * x + y * y)) * hz
    ];
  }

  public function duplicateSelected(owner:EditorScene):Bool {
    if (!owner.canCreate() || owner.object(owner.selectedId) == null) return false;
    final data = records();
    var source:Null<SceneObjectData> = null;
    for (item in data) {
      if (item.id == owner.selectedId) source = item;
    }
    if (source == null) return false;
    final id = allocateId(owner);
    final cadGraph = owner.isCadKind(source.type) ? owner.cad.currentCadGraph(source.id) : source.cadGraph;
    data.push(SceneObjectData {
      id,
      label = source.label + " copy",
      type = source.type,
      x = Math.min(1000000, source.x + 0.25),
      y = Math.min(1000000, source.y + 0.25),
      z = source.z,
      width = source.width,
      height = source.height,
      red = source.red,
      green = source.green,
      blue = source.blue,
      appearance = source.appearance,
      visible = source.visible,
      depth = source.depth,
      collisionEnabled = source.collisionEnabled,
      dynamicBody = source.dynamicBody,
      mass = source.mass,
      cadGraph,
      meshSnapshot = source.meshSnapshot,
      rotation = source.rotation,
      worker = source.worker,
      extensions = SceneObjectData.copyExtensions(source.extensions)
    });
    return changeObjects(owner, "Duplicate object", data, id);
  }

  public function deleteSelected(owner:EditorScene):Bool {
    if (owner.object(owner.selectedId) == null) return false;
    final data = records();
    var index = 0;
    while (data[index].id != owner.selectedId) index++;
    data.splice(index, 1);
    final next = if (data.length == 0) "scene" else data[(if (index < data.length) index else data.length - 1)].id;
    return changeObjects(owner, "Delete object", data, next);
  }

  public function changeObjects(owner:EditorScene, label:String, after:Array<SceneObjectData>, selection:String):Bool {
    // This helper is used by structural add/remove/duplicate/import operations.
    // Keep only the membership delta; common records stay in the live scene.
    final afterIds:Map<String, Bool> = Map();
    final existingIds:Map<String, Bool> = Map();
    for (index in 0...after.length) {
      afterIds.set(after[index].id, true);
    }
    for (item in objects) existingIds.set(item.id, true);
    final changes:Array<SceneRecordChange> = [];
    for (index in 0...objects.length) {
      final item = objects[index];
      if (!afterIds.exists(item.id)) {
        final previous = SceneModel.recordForObject(item);
        if (owner.isCadKind(previous.type)) previous.cadGraph = owner.cad.currentCadGraph(previous.id);
        changes.push({id: previous.id, before: previous, after: null, beforeIndex: index, afterIndex: -1});
      }
    }
    for (index in 0...after.length) {
      final next = after[index];
      if (!existingIds.exists(next.id)) {
        changes.push({
          id: next.id,
          before: null,
          after: next,
          beforeIndex: -1,
          afterIndex: index
        });
      }
    }
    final previousSelection = owner.selectedId;
    var initialAfter:Null<Array<SceneObjectData>> = after;
    return owner.document.apply(EditOperation(label, () -> {
      final initial = initialAfter;
      initialAfter = null;
      if (initial != null) owner.replaceObjects(initial, selection);
      else applyObjectChanges(owner, changes, true, selection);
    }, () -> applyObjectChanges(owner,
      changes, false, previousSelection), null, null, null, SceneModel.estimateSceneChanges(changes)));
  }

  public function applyObjectChanges(owner:EditorScene,
      changes:Array<SceneRecordChange>,
      forward:Bool,
      selection:String):Void {
    owner.replaceObjects(SceneModel.applyChanges(records(), changes, forward), selection);
  }

  public function physicsRecordsChanged(data:Array<SceneObjectData>):Bool {
    final previous:Map<String, EditorSceneObject> = Map();
    final nextIds:Map<String, Bool> = Map();
    var hasWorker = false;
    for (item in objects) {
      previous.set(item.id, item);
      if (item.kind == "human-worker") hasWorker = true;
    }
    for (record in data) {
      if (record.type == "human-worker") hasWorker = true;
    }
    for (record in data) {
      nextIds.set(record.id, true);
      final old = previous.get(record.id);
      if (old == null) {
        if (record.collisionEnabled || hasWorker) return true;
        continue;
      }
      if (old.collisionEnabled != record.collisionEnabled) return true;
      if (old.kind == "human-worker" || record.type == "human-worker") {
        if (old.kind != record.type
          || old.x != record.x || old.y != record.y || old.z != record.z
          || !EditorSceneRenderBridge.sameRotation(old.rotation,
          record.rotation) || !sameWorkerData(old.worker,
          record.worker)) {
          return true;
        }
        continue;
      }
      if (!record.collisionEnabled) {
        if (hasWorker && (old.x != record.x || old.y != record.y || old.z != record.z || old.width != record.width
          || old.height != record.height || old.depth != record.depth
          || !EditorSceneRenderBridge.sameRotation(old.rotation,
          record.rotation))) {
          return true;
        }
        continue;
      }
      if (old.kind != record.type || old.x != record.x || old.y != record.y || old.z != record.z || old.width
        != record.width || old.height != record.height || old.depth != record.depth
        || !EditorSceneRenderBridge.sameRotation(old.rotation,
        record.rotation) || old.cadGraph != record.cadGraph || old.meshSnapshot != record.meshSnapshot
        || old.dynamicBody
        != record.dynamicBody || old.mass != record.mass || old.materialId != record.materialId) {
        return true;
      }
    }
    for (item in objects) {
      if ((item.collisionEnabled || hasWorker) && !nextIds.exists(item.id)) return true;
    }
    return false;
  }

  static function sameWorkerData(a:Null<materia.project.scene.WorkerObjectData>,
      b:Null<materia.project.scene.WorkerObjectData>):Bool {
    if (a == null || b == null) return a == null && b == null;
    if (a.asset != b.asset || a.job != b.job || a.zones.length != b.zones.length) return false;
    for (index in 0...a.zones.length) {
      if (a.zones[index] != b.zones[index]) return false;
    }
    return true;
  }

  public static function copyEditorSceneObject(item:EditorSceneObject):EditorSceneObject {
    return EditorSceneObject(SceneObjectData {
      id = item.id,
      label = item.label,
      type = item.kind,
      width = item.width,
      height = item.height,
      depth = item.depth,
      collisionEnabled = item.collisionEnabled,
      dynamicBody = item.dynamicBody,
      mass = item.mass,
      red = item.red,
      green = item.green,
      blue = item.blue,
      cadGraph = item.cadGraph,
      x = item.x,
      y = item.y,
      z = item.z,
      visible = item.visible,
      meshSnapshot = item.meshSnapshot,
      rotation = item.rotation,
      appearance = item.appearance,
      materialId = item.materialId,
      hiddenBy = item.hiddenBy,
      worker = item.worker,
      extensions = SceneObjectData.copyExtensions(item.extensions)
    });
  }

  public function records():Array<SceneObjectData> {
    final result:Array<SceneObjectData> = [];
    for (item in objects) {
      result.push(SceneObjectData {
        id = item.id,
        label = item.label,
        type = item.kind,
        x = item.x,
        y = item.y,
        z = item.z,
        width = item.width,
        height = item.height,
        depth = item.depth,
        collisionEnabled = item.collisionEnabled,
        dynamicBody = item.dynamicBody,
        mass = item.mass,
        red = item.red,
        green = item.green,
        blue = item.blue,
        appearance = item.appearance,
        materialId = item.materialId,
        visible = item.visible,
        hiddenBy = SceneVisibility.masks(item.hiddenBy),
        cadGraph = item.cadGraph,
        meshSnapshot = item.meshSnapshot,
        rotation = item.rotation,
        worker = item.worker,
        extensions = SceneObjectData.copyExtensions(item.extensions)
      });
    }
    return result;
  }

  public function recordsForSave(owner:EditorScene):Array<SceneObjectData> {
    final result = records();
    for (record in result) {
      if (owner.isCadKind(record.type)) record.cadGraph = owner.cad.currentCadGraph(record.id);
    }
    final draft = owner.cad.activeSketchEdit;
    if (draft != null) {
      final encoded = CadRenderContributor.encodeSketchDraft(owner.cad, draft);
      var foundOwner = false;
      for (record in result) {
        if (record.id == owner.cad.activeSketchObjectId) {
          record.sketchDraft = encoded;
          foundOwner = true;
        }
      }
      if (!foundOwner) throw "sketch draft owner is no longer in the scene";
    }
    return result;
  }

  public static function applyChanges(data:Array<SceneObjectData>,
      changes:Array<SceneRecordChange>, forward:Bool):Array<SceneObjectData> {
    final removals:Array<SceneRecordChange> = [];
    for (change in changes) {
      final target = forward ? change.after : change.before;
      if (target == null) removals.push(change);
    }
    removals.sort((lhs, rhs) -> {
      return findRecordIndex(data, rhs.id) - findRecordIndex(data, lhs.id);
    });
    for (change in removals) {
      final index = findRecordIndex(data, change.id);
      if (index >= 0) data.splice(index, 1);
    }

    final additions:Array<SceneRecordChange> = [];
    for (change in changes) {
      final target = forward ? change.after : change.before;
      final source = forward ? change.before : change.after;
      if (target == null) continue;
      final index = findRecordIndex(data, change.id);
      if (index >= 0) {
        data[index] = target;
      } else if (source == null) {
        additions.push(change);
      }
    }
    additions.sort((lhs, rhs) -> {
      final left = forward ? lhs.afterIndex : lhs.beforeIndex;
      final right = forward ? rhs.afterIndex : rhs.beforeIndex;
      return left - right;
    });
    for (change in additions) {
      final target = forward ? change.after : change.before;
      if (target == null) continue;
      var index = forward ? change.afterIndex : change.beforeIndex;
      if (index < 0) index = data.length;
      if (index > data.length) index = data.length;
      data.insert(index, target);
    }
    return data;
  }

  static function findRecordIndex(data:Array<SceneObjectData>, id:String):Int {
    for (index in 0...data.length) {
      if (data[index].id == id) return index;
    }
    return -1;
  }

  public static function recordForObject(item:EditorSceneObject):SceneObjectData {
    return SceneObjectData {
      id = item.id,
      label = item.label,
      type = item.kind,
      x = item.x,
      y = item.y,
      z = item.z,
      width = item.width,
      height = item.height,
      depth = item.depth,
      collisionEnabled = item.collisionEnabled,
      dynamicBody = item.dynamicBody,
      mass = item.mass,
      red = item.red,
      green = item.green,
      blue = item.blue,
      appearance = item.appearance,
      visible = item.visible,
      hiddenBy = SceneVisibility.masks(item.hiddenBy),
      cadGraph = item.cadGraph,
      meshSnapshot = item.meshSnapshot,
      rotation = item.rotation,
      worker = item.worker,
      extensions = SceneObjectData.copyExtensions(item.extensions)
    };
  }

  public static function estimateSceneChanges(changes:Array<SceneRecordChange>):Int {
    var bytes = 96 + changes.length * 48;
    for (change in changes) {
      bytes += estimateSceneRecord(change.before);
      bytes += estimateSceneRecord(change.after);
    }
    return bytes;
  }

  static function estimateSceneRecord(record:Null<SceneObjectData>):Int {
    if (record == null) return 0;
    final worker = record.worker;
    return 384 + estimatedStringBytes(record.id) + estimatedStringBytes(record.label)
      + estimatedStringBytes(record.type) + estimatedStringBytes(record.cadGraph)
      + estimatedStringBytes(record.sketchDraft) + estimatedExtensionBytes(record.extensions)
      + estimatedMaskBytes(record.hiddenBy) + (worker == null ? 0 : estimatedStringBytes(worker.asset)
      + estimatedStringBytes(worker.job) + worker.zones.length * 32);
  }

  static function estimatedExtensionBytes(extensions:Null<Map<String, String>>):Int {
    var bytes = 0;
    if (extensions != null) {
      for (key => value in extensions) bytes += 32 + estimatedStringBytes(key) + estimatedStringBytes(value);
    }
    return bytes;
  }

  static function estimatedMaskBytes(masks:Null<Array<String>>):Int {
    var bytes = 0;
    if (masks != null) {
      for (key in masks) bytes += 16 + estimatedStringBytes(key);
    }
    return bytes;
  }

  static function estimatedStringBytes(value:Null<String>):Int return value == null ? 0 : value.byteLength();

}
