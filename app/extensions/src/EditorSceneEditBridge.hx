package app.extensions;

import app.core.ui.SceneEditSurface;
import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.extensions.contract.EditorExtensionContract.EditorSceneObjectSummary;
import materia.project.scene.SceneObjectData;
import std.Exception;

private class PendingSceneEditBatch {
  public var selection:String;
  public var dirty:Bool = false;

  public function new(public final label:String, public final scene:SceneSurface,
      public final editScene:SceneEditSurface, public final records:Array<SceneObjectData>, initialSelection:String) {
    selection = initialSelection;
  }
}

/**
 * Isolated per-extension bridge implementing scene queries, undo-safe mutations, and atomic staged edit batches
 * against the currently bound desktop `WorkbenchHost` and `SceneEditSurface`.
 */
class EditorSceneEditBridge {
  static inline final DEFAULT_UNDO_COST = 1024;

  /** Active `WorkbenchHost` bound for the duration of a command, panel render, or lifecycle callback. */
  public var activeHost:Null<WorkbenchHost> = null;

  var pendingBatch:Null<PendingSceneEditBatch> = null;

  public function new() {}

  /** Discards any uncommitted scene edit batch when a plugin callback exits or throws. */
  public function cancelPendingSceneEditBatch():Void {
    pendingBatch = null;
  }

  /** Returns the currently attached `SceneSurface`, or `null` when no scene is bound. */
  public function activeScene():Null<SceneSurface> return resolveScene();

  /** Returns the currently selected scene-tree key, or `""` when nothing is selected. */
  public function selectedObjectId():Result<String, String> {
    final batch = pendingBatch;
    if (batch != null) return Ok(batch.selection);
    final host = activeHost;
    return Ok(host?.selectedTreeKey() ?? "");
  }

  /** Returns the number of objects in the active scene, or `0` when no scene is attached. */
  public function sceneObjectCount():Result<Int, String> {
    final batch = pendingBatch;
    if (batch != null) return Ok(batch.records.length);
    final scene = resolveScene();
    return Ok(scene == null ? 0 : scene.sceneItems().length);
  }

  /** Returns typed summaries of all objects in the active scene. */
  public function listSceneObjects():Result<Array<EditorSceneObjectSummary>, String> {
    final batch = pendingBatch;
    if (batch != null) return Ok([for (record in batch.records) summarizeRecord(record)]);
    final scene = resolveScene();
    if (scene == null) return Ok([]);
    return Ok([for (item in scene.sceneItems()) summarize(item)]);
  }

  /** Returns the typed summary for scene object `id`, or `null` if not found. */
  public function sceneObject(id:String):Result<Null<EditorSceneObjectSummary>, String> {
    final batch = pendingBatch;
    if (batch != null) {
      for (record in batch.records) {
        if (record.id == id) return Ok(summarizeRecord(record));
      }
      return Ok(null);
    }
    final scene = resolveScene();
    if (scene == null) return Ok(null);
    final found = scene.sceneObject(id);
    return Ok(found == null ? null : summarize(found));
  }

  /** Reads one namespaced custom metadata entry on scene object `id`, or `null` when absent. */
  public function objectMetadata(id:String, key:String):Result<Null<String>, String> {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty()) return Err("Metadata key cannot be empty");
    final batch = pendingBatch;
    if (batch != null) {
      for (record in batch.records) {
        if (record.id == id) return Ok(record.extension(trimmedKey));
      }
      return Ok(null);
    }
    final scene = resolveScene();
    if (scene == null) return Ok(null);
    final found = scene.sceneObject(id);
    if (found != null) return Ok(found.extensions?.get(trimmedKey));
    final editScene = scene as? SceneEditSurface;
    return Ok(editScene?.objectRecord(id)?.extension(trimmedKey));
  }

  /** Selects scene object `id` in the active scene and requests a redraw. */
  public function selectObject(id:String):Result<Bool, String> {
    final batch = pendingBatch;
    if (batch != null) {
      if (!batch.records.any(record -> record.id == id)) return Ok(false);
      batch.selection = id;
      return Ok(true);
    }
    final scene = resolveScene();
    if (scene == null) return Ok(false);
    final selected = scene.select(id);
    if (selected) activeHost?.invalidateView();
    return Ok(selected);
  }

  /** Highlights the specified scene object IDs in the 3D viewport and requests a redraw. */
  public function highlightObjects(ids:Array<String>):Result<Bool, String> {
    final scene = resolveScene();
    if (scene == null) return Ok(false);
    scene.highlightObjects(ids.length == 0 ? null : ids.copy());
    activeHost?.invalidateView();
    return Ok(true);
  }

  /** Clears active viewport object highlights and requests a redraw. */
  public function clearHighlights():Result<Bool, String> {
    final scene = resolveScene();
    if (scene == null) return Ok(false);
    scene.highlightObjects(null);
    activeHost?.invalidateView();
    return Ok(true);
  }

  /** Begins staging subsequent scene mutations in memory to commit as one undoable edit under `label`. */
  public function beginSceneEditBatch(label:String):Result<Bool, String> {
    if (pendingBatch != null) return Err("A scene edit batch is already active");
    final trimmed = label.trim();
    if (trimmed.isEmpty()) return Err("Scene edit batch label cannot be empty");
    final editable = try resolveEditableScene();
    final snapshot = [for (record in editable.scene.records()) record.clone()];
    pendingBatch = PendingSceneEditBatch(trimmed, editable.scene, editable.editScene, snapshot,
      editable.scene.selectedId);
    return Ok(true);
  }

  /** Commits the active scene edit batch as a single undoable scene edit; returns `false` if nothing changed. */
  public function commitSceneEditBatch():Result<Bool, String> {
    final batch = pendingBatch;
    if (batch == null) return Err("No scene edit batch is active");
    pendingBatch = null;
    if (!batch.dirty) return Ok(false);
    final host = activeHost;
    if (host == null) return Err("No active editor host is bound");
    if (host.isDocumentBlocked() || !host.canEditObjects()) return Err("Scene cannot be edited right now");
    final cost = Math.max(DEFAULT_UNDO_COST, batch.records.length * 512).toInt();
    return runUndoableEdit(host, batch.label,
      () -> batch.editScene.replaceRecordsWithUndo(batch.label, batch.records, batch.selection, cost));
  }

  /** Discards the active scene edit batch without modifying the scene or undo history. */
  public function cancelSceneEditBatch():Result<Bool, String> {
    final hadBatch = pendingBatch != null;
    pendingBatch = null;
    return Ok(hadBatch);
  }

  /** Creates a new object of registered `kind` at `(x, y, z)` inside an undoable scene edit and returns its ID. */
  public function createObject(kind:String, label:String, x:Float, y:Float, z:Float):Result<String, String> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) {
      return Err("Object coordinates must be finite numbers");
    }
    final editable = try resolveEditableScene();
    if (!editable.editScene.canCreate()) return Err("Scene cannot add new objects right now");
    final normalizedKind = kind.trim().isEmpty() ? "rectangle" : kind.trim();
    final provider = editable.scene.objectKinds.find(normalizedKind);
    if (provider == null) return Err('Unknown scene object kind "$normalizedKind"');
    final id = editable.editScene.allocateSceneId(normalizedKind);
    final record = provider.createDefaultRecord(id);
    final trimmedLabel = label.trim();
    if (!trimmedLabel.isEmpty()) record.label = trimmedLabel;
    record.x = x;
    record.y = y;
    record.z = z;
    final batch = pendingBatch;
    if (batch != null) {
      batch.records.push(record);
      batch.selection = id;
      batch.dirty = true;
      return Ok(id);
    }
    final editLabel = 'Create ${record.label}';
    _ = try runUndoableEdit(editable.host, editLabel, () -> editable.editScene.addSceneRecord(editLabel, record));
    return Ok(id);
  }

  /** Duplicates scene object `id` inside an undoable scene edit and returns the new object's ID. */
  public function duplicateObject(id:String):Result<String, String> {
    final editable = try resolveEditableScene();
    if (!editable.editScene.canCreate()) return Err("Scene cannot add new objects right now");
    final batch = pendingBatch;
    final source = batch != null ? findInList(batch.records, id) : findRecord(editable.scene, editable.editScene, id);
    if (source == null) return Err('Scene object "$id" not found');
    final prefix = source.type.trim().isEmpty() ? "object" : source.type.trim();
    final newId = editable.editScene.allocateSceneId(prefix);
    final copy = source.clone(newId);
    copy.label = source.label + " copy";
    copy.x = source.x + Math.max(0.25, Math.abs(source.width) + 0.05);
    if (batch != null) {
      batch.records.push(copy);
      batch.selection = newId;
      batch.dirty = true;
      return Ok(newId);
    }
    final editLabel = 'Duplicate ${source.label}';
    _ = try runUndoableEdit(editable.host, editLabel, () -> editable.editScene.addSceneRecord(editLabel, copy));
    return Ok(newId);
  }

  /** Renames scene object `id` to `label` inside an undoable scene edit. */
  public function renameObject(id:String, label:String):Result<Bool, String> {
    final trimmed = label.trim();
    if (trimmed.isEmpty()) return Err("Object label cannot be empty");
    return mutateRecord("Rename object", id, target -> {
      target.label = trimmed;
      return Ok();
    });
  }

  /** Moves scene object `id` to world position `(x, y, z)` inside an undoable scene edit. */
  public function setObjectTransform(id:String, x:Float, y:Float, z:Float):Result<Bool, String> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) {
      return Err("Object coordinates must be finite numbers");
    }
    return mutateRecord("Move object", id, target -> {
      target.x = x;
      target.y = y;
      target.z = z;
      return Ok();
    });
  }

  /** Sets scene object `id` dimensions `(width, height, depth)` inside an undoable scene edit. */
  public function setObjectDimensions(id:String, width:Float, height:Float, depth:Float):Result<Bool, String> {
    if (!Math.isFinite(width) || !Math.isFinite(height) || !Math.isFinite(depth)
      || width <= 0.0 || height <= 0.0 || depth <= 0.0) {
      return Err("Object dimensions must be positive finite numbers");
    }
    return mutateRecord("Resize object", id, target -> {
      target.width = width;
      target.height = height;
      target.depth = depth;
      return Ok();
    });
  }

  /** Sets scene object `id` visibility inside an undoable scene edit. */
  public function setObjectVisibility(id:String, visible:Bool):Result<Bool, String> {
    final editLabel = visible ? "Show object" : "Hide object";
    return mutateRecord(editLabel, id, target -> {
      target.visible = visible;
      return Ok();
    });
  }

  /** Sets scene object `id` RGB color (`0.0` to `1.0`) inside an undoable scene edit. */
  public function setObjectColor(id:String, red:Float, green:Float, blue:Float):Result<Bool, String> {
    if (!Math.isFinite(red) || !Math.isFinite(green) || !Math.isFinite(blue)
      || red < 0.0 || red > 1.0 || green < 0.0 || green > 1.0 || blue < 0.0 || blue > 1.0) {
      return Err("Object color channels must be finite numbers between 0.0 and 1.0");
    }
    return mutateRecord("Recolor object", id, target -> {
      target.red = red;
      target.green = green;
      target.blue = blue;
      return Ok();
    });
  }

  /** Sets (or removes when `value` is `null`) one namespaced metadata entry on `id` inside an undoable scene edit. */
  public function setObjectMetadata(id:String, key:String, value:Null<String>):Result<Bool, String> {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty()) return Err("Metadata key cannot be empty");
    return mutateRecord("Update object metadata", id, target -> {
      target.setExtension(trimmedKey, value);
      return Ok();
    });
  }

  /** Deletes scene object `id` inside an undoable scene edit. */
  public function deleteObject(id:String):Result<Bool, String> {
    final batch = pendingBatch;
    if (batch != null) {
      var index = -1;
      for (i in 0...batch.records.length) {
        if (batch.records[i].id == id) {
          index = i;
          break;
        }
      }
      if (index < 0) return Err('Scene object "$id" not found');
      batch.records.splice(index, 1);
      if (batch.selection == id) batch.selection = "";
      batch.dirty = true;
      return Ok(true);
    }
    final editable = try resolveEditableScene();
    final records = editable.scene.records();
    final remaining:Array<SceneObjectData> = [];
    var removed = false;
    for (record in records) {
      if (record.id == id) {
        removed = true;
      } else {
        remaining.push(record);
      }
    }
    if (!removed) return Err('Scene object "$id" not found');
    final nextSelection = editable.scene.selectedId == id ? "" : editable.scene.selectedId;
    return runUndoableEdit(editable.host, "Delete object",
      () -> editable.editScene.replaceRecordsWithUndo("Delete object", remaining, nextSelection, DEFAULT_UNDO_COST));
  }

  function resolveScene():Null<SceneSurface> {
    final host = activeHost;
    if (host == null) return null;
    try {
      return host.sceneSurface;
    } catch (_:Exception) {
      return null;
    }
  }

  function resolveEditableScene():Result<{host:WorkbenchHost, scene:SceneSurface, editScene:SceneEditSurface}, String> {
    final host = activeHost;
    if (host == null) return Err("No active editor host is bound");
    if (host.isDocumentBlocked() || !host.canEditObjects()) return Err("Scene cannot be edited right now");
    final scene = resolveScene();
    if (scene == null) return Err("No active scene is attached");
    final editScene = scene as? SceneEditSurface;
    if (editScene == null) return Err("Active scene does not support undoable edits");
    return Ok({host: host, scene: scene, editScene: editScene});
  }

  function mutateRecord(editLabel:String, id:String,
      mutate:(SceneObjectData) -> Result<Void, String>):Result<Bool, String> {
    final batch = pendingBatch;
    if (batch != null) {
      final target = findInList(batch.records, id);
      if (target == null) return Err('Scene object "$id" not found');
      _ = try mutate(target);
      batch.dirty = true;
      return Ok(true);
    }
    final editable = try resolveEditableScene();
    final records = editable.scene.records();
    final target = findInList(records, id);
    if (target == null) return Err('Scene object "$id" not found');
    _ = try mutate(target);
    return runUndoableEdit(editable.host, editLabel,
      () -> editable.editScene.replaceRecordsWithUndo(editLabel, records, editable.scene.selectedId,
      DEFAULT_UNDO_COST));
  }

  static function runUndoableEdit(host:WorkbenchHost, label:String, action:() -> Bool):Result<Bool, String> {
    var applied = false;
    var editError:Null<String> = null;
    host.runSceneEdit(label, () -> {
      try {
        applied = action();
        return applied;
      } catch (error:Exception) {
        editError = error.message;
        throw error;
      }
    });
    if (editError != null) return Err(editError);
    if (!applied) return Err('$label was rejected by the active scene');
    host.invalidateView();
    return Ok(true);
  }

  static function findInList(records:Array<SceneObjectData>, id:String):Null<SceneObjectData> {
    for (record in records) {
      if (record.id == id) return record;
    }
    return null;
  }

  static function findRecord(scene:SceneSurface, editScene:SceneEditSurface, id:String):Null<SceneObjectData> {
    final direct = editScene.objectRecord(id);
    if (direct != null) return direct;
    return findInList(scene.records(), id);
  }

  static function summarize(item:SceneItemView):EditorSceneObjectSummary {
    return EditorSceneObjectSummary(item.id, item.label, item.kind, item.x, item.y, item.z, item.width, item.height,
      item.depth, item.visible);
  }

  static function summarizeRecord(record:SceneObjectData):EditorSceneObjectSummary {
    return EditorSceneObjectSummary(record.id, record.label, record.type, record.x, record.y, record.z, record.width,
      record.height, record.depth, record.visible);
  }
}
