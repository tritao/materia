package app.extensions;

import app.core.ui.SceneEditSurface;
import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import app.extensions.ExtensionViewportOverlayLayer.EditorOverlayPrimitive;
import haxeon.plugins.PluginHostRouter;
import haxeon.plugins.PluginHostRouter.PluginCapabilityPolicy;
import haxeon.plugins.PluginSdkGenerator;
import materia.project.scene.SceneObjectData;
import std.Disposable;
import std.Exception;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Typed summary of one scene item exposed to desktop `.hx` extensions via `materia.EditorHost`. */
struct EditorSceneObjectSummary {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final width:Float;
  public final height:Float;
  public final depth:Float;
  public final visible:Bool;
}

private class PendingSceneEditBatch {
  public var selection:String;
  public var dirty:Bool = false;

  public function new(public final label:String, public final scene:SceneSurface,
      public final editScene:SceneEditSurface, public final records:Array<SceneObjectData>, initialSelection:String) {
    selection = initialSelection;
  }
}

/** Typed desktop editor host RPC contract exposed to runtime `.hx` `EditorExtension` plugins. */
@:service
interface EditorExtensionHostService {
  /** Writes a diagnostic message to the editor console (and this extension's log buffer). */
  @:readOnly
  function log(message:String):Result<Bool, String>;

  /** Logs a failure and displays it in the editor status bar. */
  @:readOnly
  function reportFailure(message:String):Result<Bool, String>;

  /** Clears the active failure banner in the editor status bar. */
  @:readOnly
  function clearFailure():Result<Bool, String>;

  /** Executes a registered editor command by ID on the active `WorkbenchHost`. */
  function executeCommand(commandId:String):Result<Bool, String>;

  /** Returns the currently selected scene-tree key, or `""` when nothing is selected. */
  @:readOnly
  function selectedObjectId():Result<String, String>;

  /** Returns the number of objects in the active scene, or `0` when no scene is attached. */
  @:readOnly
  function sceneObjectCount():Result<Int, String>;

  /** Returns typed summaries of all objects in the active scene. */
  @:readOnly
  function listSceneObjects():Result<Array<EditorSceneObjectSummary>, String>;

  /** Returns the typed summary for scene object `id`, or `null` if not found. */
  @:readOnly
  function sceneObject(id:String):Result<Null<EditorSceneObjectSummary>, String>;

  /** Reads one namespaced custom metadata entry on scene object `id`, or `null` when absent. */
  @:readOnly
  function objectMetadata(id:String, key:String):Result<Null<String>, String>;

  /** Selects scene object `id` in the active scene and requests a redraw. */
  function selectObject(id:String):Result<Bool, String>;

  /** Highlights the specified scene object IDs in the 3D viewport and requests a redraw. */
  function highlightObjects(ids:Array<String>):Result<Bool, String>;

  /** Clears active viewport object highlights and requests a redraw. */
  function clearHighlights():Result<Bool, String>;

  /** Replaces this extension's declarative 3D viewport overlays (`"line"`, `"box"`, `"point"`, `"label"`). */
  function setViewportOverlays(primitives:Array<EditorOverlayPrimitive>):Result<Bool, String>;

  /** Clears this extension's declarative 3D viewport overlays and requests a redraw. */
  function clearViewportOverlays():Result<Bool, String>;

  /** Begins staging subsequent scene mutations in memory to commit as one undoable edit under `label`. */
  function beginSceneEditBatch(label:String):Result<Bool, String>;

  /** Commits the active scene edit batch as a single undoable scene edit; returns `false` if nothing changed. */
  function commitSceneEditBatch():Result<Bool, String>;

  /** Discards the active scene edit batch without modifying the scene or undo history. */
  function cancelSceneEditBatch():Result<Bool, String>;

  /** Creates a new object of registered `kind` at `(x, y, z)` inside an undoable scene edit and returns its ID. */
  function createObject(kind:String, label:String, x:Float, y:Float, z:Float):Result<String, String>;

  /** Duplicates scene object `id` inside an undoable scene edit and returns the new object's ID. */
  function duplicateObject(id:String):Result<String, String>;

  /** Renames scene object `id` to `label` inside an undoable scene edit. */
  function renameObject(id:String, label:String):Result<Bool, String>;

  /** Moves scene object `id` to world position `(x, y, z)` inside an undoable scene edit. */
  function setObjectTransform(id:String, x:Float, y:Float, z:Float):Result<Bool, String>;

  /** Sets scene object `id` dimensions `(width, height, depth)` inside an undoable scene edit. */
  function setObjectDimensions(id:String, width:Float, height:Float, depth:Float):Result<Bool, String>;

  /** Sets scene object `id` visibility inside an undoable scene edit. */
  function setObjectVisibility(id:String, visible:Bool):Result<Bool, String>;

  /** Sets scene object `id` RGB color (`0.0` to `1.0`) inside an undoable scene edit. */
  function setObjectColor(id:String, red:Float, green:Float, blue:Float):Result<Bool, String>;

  /** Sets (or removes when `value` is `null`) one namespaced metadata entry on `id` inside an undoable scene edit. */
  function setObjectMetadata(id:String, key:String, value:Null<String>):Result<Bool, String>;

  /** Deletes scene object `id` inside an undoable scene edit. */
  function deleteObject(id:String):Result<Bool, String>;

  /** Returns sorted names of typed domain RPC service methods registered on this host (e.g. `cad.*`, `aec.*`). */
  @:readOnly
  function availableDomainServices():Result<Array<String>, String>;

  /** Returns the active document label, or `""` when no document is attached. */
  @:readOnly
  function documentLabel():Result<String, String>;

  /** Returns whether modal dialogs or I/O currently block document edits. */
  @:readOnly
  function isDocumentBlocked():Result<Bool, String>;

  /** Requests a UI redraw on the active `WorkbenchHost`. */
  @:readOnly
  function invalidateView():Result<Bool, String>;

  /** Copies plain text to the host clipboard. */
  function copyToClipboard(text:String):Result<Bool, String>;

  /** Returns this extension's identifier. */
  @:readOnly
  function extensionId():Result<String, String>;
}

/**
 * Per-extension isolated editor host state routed strictly via its unique `PluginHostRouter` token.
 * No global ambient host is used, so concurrent editor extensions remain completely isolated.
 */
class SourceEditorInstanceHost implements EditorExtensionHostService implements Disposable {
  static inline final DEFAULT_UNDO_COST = 1024;

  /** Active `WorkbenchHost` bound for the duration of a command, panel render, or lifecycle callback. */
  public var activeHost:Null<WorkbenchHost> = null;

  /** Declarative 3D viewport overlay layer owned by this extension instance. */
  public final overlayLayer:ExtensionViewportOverlayLayer;

  final coreMethods:ReadonlyArray<ServiceMethodInfo>;
  final capabilityPolicy:PluginCapabilityPolicy;
  var pendingBatch:Null<PendingSceneEditBatch> = null;

  public function new(final extensionIdValue:String, final logsSink:Array<String>,
      ?capabilities:ReadonlyArray<String>) {
    overlayLayer = ExtensionViewportOverlayLayer(extensionIdValue);
    capabilityPolicy = SourceEditorExtensionHost.buildCapabilityPolicy(capabilities ?? []);
    coreMethods = ServiceDispatch.of<EditorExtensionHostService>(this);
  }

  /** Discards any uncommitted scene edit batch when a plugin callback exits or throws. */
  public function cancelPendingSceneEditBatch():Void {
    pendingBatch = null;
  }

  /** Releases this host's viewport overlay layer resources. */
  public function dispose():Void {
    pendingBatch = null;
    overlayLayer.dispose();
  }

  public function log(message:String):Result<Bool, String> {
    logsSink.push(message);
    activeHost?.log(message);
    return Ok(true);
  }

  public function reportFailure(message:String):Result<Bool, String> {
    logsSink.push('error: $message');
    activeHost?.reportFailure(message);
    return Ok(true);
  }

  public function clearFailure():Result<Bool, String> {
    activeHost?.clearFailure();
    return Ok(true);
  }

  public function executeCommand(commandId:String):Result<Bool, String> {
    final host = activeHost;
    if (host == null) return Err("No active editor host is bound");
    return Ok(host.commands.execute(commandId));
  }

  public function selectedObjectId():Result<String, String> {
    final batch = pendingBatch;
    if (batch != null) return Ok(batch.selection);
    final host = activeHost;
    return Ok(host?.selectedTreeKey() ?? "");
  }

  public function sceneObjectCount():Result<Int, String> {
    final batch = pendingBatch;
    if (batch != null) return Ok(batch.records.length);
    final scene = resolveScene();
    return Ok(scene == null ? 0 : scene.sceneItems().length);
  }

  public function listSceneObjects():Result<Array<EditorSceneObjectSummary>, String> {
    final batch = pendingBatch;
    if (batch != null) return Ok([for (record in batch.records) summarizeRecord(record)]);
    final scene = resolveScene();
    if (scene == null) return Ok([]);
    return Ok([for (item in scene.sceneItems()) summarize(item)]);
  }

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

  public function highlightObjects(ids:Array<String>):Result<Bool, String> {
    final scene = resolveScene();
    if (scene == null) return Ok(false);
    scene.highlightObjects(ids.length == 0 ? null : ids.copy());
    activeHost?.invalidateView();
    return Ok(true);
  }

  public function clearHighlights():Result<Bool, String> {
    final scene = resolveScene();
    if (scene == null) return Ok(false);
    scene.highlightObjects(null);
    activeHost?.invalidateView();
    return Ok(true);
  }

  public function setViewportOverlays(primitives:Array<EditorOverlayPrimitive>):Result<Bool, String> {
    for (item in primitives) {
      final kind = item.kind.trim().toLowerCase();
      if (kind != "line" && kind != "box" && kind != "point" && kind != "label") {
        return Err('Unsupported overlay primitive kind "${item.kind}" (expected "line", "box", "point", or "label")');
      }
      if (!Math.isFinite(item.x) || !Math.isFinite(item.y) || !Math.isFinite(item.z)
        || !Math.isFinite(item.x2) || !Math.isFinite(item.y2) || !Math.isFinite(item.z2)) {
        return Err("Overlay primitive coordinates must be finite numbers");
      }
    }
    overlayLayer.setPrimitives(primitives);
    activeHost?.invalidateView();
    return Ok(true);
  }

  public function clearViewportOverlays():Result<Bool, String> {
    overlayLayer.clear();
    activeHost?.invalidateView();
    return Ok(true);
  }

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

  public function cancelSceneEditBatch():Result<Bool, String> {
    final hadBatch = pendingBatch != null;
    pendingBatch = null;
    return Ok(hadBatch);
  }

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

  public function renameObject(id:String, label:String):Result<Bool, String> {
    final trimmed = label.trim();
    if (trimmed.isEmpty()) return Err("Object label cannot be empty");
    return mutateRecord("Rename object", id, target -> {
      target.label = trimmed;
      return Ok();
    });
  }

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

  public function setObjectVisibility(id:String, visible:Bool):Result<Bool, String> {
    final editLabel = visible ? "Show object" : "Hide object";
    return mutateRecord(editLabel, id, target -> {
      target.visible = visible;
      return Ok();
    });
  }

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

  public function setObjectMetadata(id:String, key:String, value:Null<String>):Result<Bool, String> {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty()) return Err("Metadata key cannot be empty");
    return mutateRecord("Update object metadata", id, target -> {
      target.setExtension(trimmedKey, value);
      return Ok();
    });
  }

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

  public function availableDomainServices():Result<Array<String>, String> {
    final registry = activeHost?.extensions?.get(HostServices.DOMAIN_SERVICES);
    if (registry == null) return Ok([]);
    final names:Array<String> = [];
    final seen = Map<String, Bool>();
    for (method in registry.methods()) {
      if (!seen.exists(method.name)) {
        seen.set(method.name, true);
        names.push(method.name);
      }
    }
    names.sort((a, b) -> {
      if (a < b) return -1;
      if (a > b) return 1;
      return 0;
    });
    return Ok(names);
  }

  public function documentLabel():Result<String, String> {
    final host = activeHost;
    if (host == null) return Ok("");
    try {
      return Ok(host.documentSession.label());
    } catch (_:Exception) {
      return Ok("");
    }
  }

  public function isDocumentBlocked():Result<Bool, String> {
    final host = activeHost;
    return Ok(host != null && host.isDocumentBlocked());
  }

  public function invalidateView():Result<Bool, String> {
    activeHost?.invalidateView();
    return Ok(true);
  }

  public function copyToClipboard(text:String):Result<Bool, String> {
    final host = activeHost;
    if (host == null) return Err("No active editor host is bound");
    host.copyToClipboard(text);
    return Ok(true);
  }

  public function extensionId():Result<String, String> return Ok(extensionIdValue);

  /** Dispatches `method` against `EditorExtensionHostService`, then any host-registered domain services. */
  public function dispatch(method:String, payload:String):String {
    final methods = coreMethods.any(candidate -> candidate.name == method)
      ? coreMethods : resolveDomainMethods();
    return PluginHostRouter.dispatchServiceChecked(methods, method, payload, capabilityPolicy);
  }

  function resolveDomainMethods():ReadonlyArray<ServiceMethodInfo> {
    final registry = activeHost?.extensions?.get(HostServices.DOMAIN_SERVICES);
    return registry == null ? [] : registry.methods();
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

/**
 * Shared `PluginSdkGenerator` factory for desktop `.hx` `EditorExtension` plugins.
 * Injects `materia.EditorHost` generated directly from `@:service interface EditorExtensionHostService`
 * (and `haxeon.ui` via `includePluginUi: true`), plus `callService(method, argsJson)` for host-registered
 * domain services (`cad.*`, `aec.*`, `project.*`, etc.).
 */
class SourceEditorExtensionHost {
  /** Supported Materia desktop editor extension API version. */
  public static inline final API_VERSION = 1;

  /** Virtual module path for the generated `materia.EditorHost` RPC SDK. */
  public static final SDK_PATH = "materia/EditorHost.hx";

  /** Generates the typed `materia.EditorHost` virtual SDK source from `EditorExtensionHostService`. */
  public static function generateSdkSource():String {
    final template = SourceEditorInstanceHost("", []);
    defer template.dispose();
    final methods = ServiceDispatch.of<EditorExtensionHostService>(template);
    return PluginSdkGenerator.generate({
      packageName: "materia",
      className: "EditorHost",
      apiVersion: API_VERSION,
      includeGenericCall: true
    }, methods);
  }

  /** Builds the capability policy mapping desktop host and domain RPC methods to declarative `manifest.capabilities`. */
  public static function buildCapabilityPolicy(granted:ReadonlyArray<String>):PluginCapabilityPolicy {
    final methodCaps = Map<String, String>();
    methodCaps.set("selectedObjectId", "scene.read");
    methodCaps.set("sceneObjectCount", "scene.read");
    methodCaps.set("listSceneObjects", "scene.read");
    methodCaps.set("sceneObject", "scene.read");
    methodCaps.set("objectMetadata", "scene.read");
    methodCaps.set("selectObject", "scene.write");
    methodCaps.set("highlightObjects", "scene.write");
    methodCaps.set("clearHighlights", "scene.write");
    methodCaps.set("setViewportOverlays", "scene.overlay");
    methodCaps.set("clearViewportOverlays", "scene.overlay");
    methodCaps.set("beginSceneEditBatch", "scene.write");
    methodCaps.set("commitSceneEditBatch", "scene.write");
    methodCaps.set("cancelSceneEditBatch", "scene.write");
    methodCaps.set("createObject", "scene.write");
    methodCaps.set("duplicateObject", "scene.write");
    methodCaps.set("renameObject", "scene.write");
    methodCaps.set("setObjectTransform", "scene.write");
    methodCaps.set("setObjectDimensions", "scene.write");
    methodCaps.set("setObjectVisibility", "scene.write");
    methodCaps.set("setObjectColor", "scene.write");
    methodCaps.set("setObjectMetadata", "scene.write");
    methodCaps.set("deleteObject", "scene.write");
    methodCaps.set("executeCommand", "commands.execute");
    methodCaps.set("copyToClipboard", "clipboard.write");
    return PluginCapabilityPolicy(granted, methodCaps, true, null, ".service");
  }
}
