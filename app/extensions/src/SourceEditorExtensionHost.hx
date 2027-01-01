package app.extensions;

import app.core.editor.viewport.ModalPointPickInput.ModalPointPickTool;
import app.core.ui.SceneSurface;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import app.extensions.ExtensionViewportOverlayLayer.EditorOverlayColor;
import app.extensions.ExtensionViewportOverlayLayer.EditorOverlayPrimitive;
import app.extensions.ExtensionViewportOverlayLayer.EditorOverlayVec3;
import haxeon.plugins.PluginHostRouter;
import haxeon.plugins.PluginHostRouter.PluginCapabilityPolicy;
import haxeon.plugins.PluginSdkGenerator;
import haxeon.plugins.SourcePlugin.VirtualSource;
import std.Disposable;
import std.Exception;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Surface hit delivered to a runtime desktop `.hx` extension during a modal 3D viewport point pick. */
struct EditorPickedPoint {
  public final objectId:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
}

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

  /** Replaces this extension's declarative 3D viewport overlays (`Line`, `Box`, `Point`, `Label`). */
  function setViewportOverlays(primitives:Array<EditorOverlayPrimitive>):Result<Bool, String>;

  /** Clears this extension's declarative 3D viewport overlays and requests a redraw. */
  function clearViewportOverlays():Result<Bool, String>;

  /** Starts an interactive modal 3D viewport point pick, invoking `onPickHandler` on each surface hit. */
  function beginPointPick(prompt:String, onPickHandler:String, ?onCancelHandler:String,
      ?continuous:Bool):Result<Bool, String>;

  /** Cancels any active 3D viewport point pick started by this extension. */
  function cancelPointPick():Result<Bool, String>;

  /** Returns whether a 3D viewport point pick started by this extension is currently active. */
  @:readOnly
  function isPointPickActive():Result<Bool, String>;

  /** Returns the most recent surface hit delivered to this extension's point pick session, or `null`. */
  @:readOnly
  function lastPickedPoint():Result<Null<EditorPickedPoint>, String>;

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
  /** Active `WorkbenchHost` bound for the duration of a command, panel render, or lifecycle callback. */
  public var activeHost:Null<WorkbenchHost> {
    get return sceneBridge.activeHost;
    set {
      sceneBridge.activeHost = value;
    }
  }

  /** Declarative 3D viewport overlay layer owned by this extension instance. */
  public final overlayLayer:ExtensionViewportOverlayLayer;

  /** Internal callback checking whether the guest plugin exports a function named `handlerName`. */
  public var hasHandler:Null<(String) -> Bool> = null;

  /** Internal callback invoking a guest handler on the captured `WorkbenchHost`. */
  public var invokePickCallback:Null<(String, WorkbenchHost) -> Void> = null;

  final sceneBridge = EditorSceneEditBridge();
  final coreMethods:ReadonlyArray<ServiceMethodInfo>;
  final capabilityPolicy:PluginCapabilityPolicy;
  var ownedPickScene:Null<SceneSurface> = null;
  var pickSessionActive:Bool = false;
  var lastPick:Null<EditorPickedPoint> = null;

  public function new(final extensionIdValue:String, final logsSink:Array<String>,
      ?capabilities:ReadonlyArray<String>) {
    overlayLayer = ExtensionViewportOverlayLayer(extensionIdValue);
    capabilityPolicy = SourceEditorExtensionHost.buildCapabilityPolicy(capabilities ?? []);
    coreMethods = ServiceDispatch.of<EditorExtensionHostService>(this);
  }

  /** Discards any uncommitted scene edit batch when a plugin callback exits or throws. */
  public function cancelPendingSceneEditBatch():Void {
    sceneBridge.cancelPendingSceneEditBatch();
  }

  /** Cancels any active modal 3D point pick owned by this extension without disturbing other workbenches. */
  public function cancelOwnedPointPick():Bool {
    final scene = ownedPickScene;
    if (!pickSessionActive || scene == null) {
      ownedPickScene = null;
      pickSessionActive = false;
      return false;
    }
    final tool = ModalPointPickTool.existing(scene);
    if (tool != null && tool.isActive()) {
      _ = tool.cancel();
      return true;
    }
    ownedPickScene = null;
    pickSessionActive = false;
    return false;
  }

  /** Releases this host's viewport overlay layer resources and cancels any owned point pick. */
  public function dispose():Void {
    _ = cancelOwnedPointPick();
    sceneBridge.cancelPendingSceneEditBatch();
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

  public function selectedObjectId():Result<String, String> return sceneBridge.selectedObjectId();

  public function sceneObjectCount():Result<Int, String> return sceneBridge.sceneObjectCount();

  public function listSceneObjects():Result<Array<EditorSceneObjectSummary>, String>
    return sceneBridge.listSceneObjects();

  public function sceneObject(id:String):Result<Null<EditorSceneObjectSummary>, String>
    return sceneBridge.sceneObject(id);

  public function objectMetadata(id:String, key:String):Result<Null<String>, String>
    return sceneBridge.objectMetadata(id, key);

  public function selectObject(id:String):Result<Bool, String> return sceneBridge.selectObject(id);

  public function highlightObjects(ids:Array<String>):Result<Bool, String> return sceneBridge.highlightObjects(ids);

  public function clearHighlights():Result<Bool, String> return sceneBridge.clearHighlights();

  public function setViewportOverlays(primitives:Array<EditorOverlayPrimitive>):Result<Bool, String> {
    for (item in primitives) {
      final valid = switch item {
        case Line(start, end, _, color, thickness):
          isFiniteVec3(start) && isFiniteVec3(end) && isFiniteColor(color) && isFiniteOptional(thickness);
        case Box(center, size, _, color, thickness):
          isFiniteVec3(center) && isFiniteVec3(size) && isFiniteColor(color) && isFiniteOptional(thickness);
        case Point(position, radius, _, color):
          isFiniteVec3(position) && isFiniteOptional(radius) && isFiniteColor(color);
        case Label(position, _, color):
          isFiniteVec3(position) && isFiniteColor(color);
      };
      if (!valid) {
        return Err("Overlay primitive coordinates and numeric attributes must be finite numbers");
      }
    }
    overlayLayer.setPrimitives(primitives);
    activeHost?.invalidateView();
    return Ok(true);
  }

  static function isFiniteVec3(v:EditorOverlayVec3):Bool
    return Math.isFinite(v.x) && Math.isFinite(v.y) && Math.isFinite(v.z);

  static function isFiniteColor(c:Null<EditorOverlayColor>):Bool {
    if (c == null) return true;
    return Math.isFinite(c.red) && Math.isFinite(c.green) && Math.isFinite(c.blue) && Math.isFinite(c.alpha);
  }

  static function isFiniteOptional(v:Null<Float>):Bool return v == null || Math.isFinite(v);

  public function clearViewportOverlays():Result<Bool, String> {
    overlayLayer.clear();
    activeHost?.invalidateView();
    return Ok(true);
  }

  public function beginPointPick(prompt:String, onPickHandler:String, ?onCancelHandler:String,
      ?continuous:Bool):Result<Bool, String> {
    final pickHandler = onPickHandler.trim();
    if (pickHandler.isEmpty()) return Err("Point pick requires a non-empty onPickHandler");
    final checkHandler = hasHandler;
    if (checkHandler != null && !checkHandler(pickHandler)) {
      return Err('Extension "$extensionIdValue" does not export pick handler "$pickHandler"');
    }
    final cancelHandler = onCancelHandler?.trim() ?? "";
    if (!cancelHandler.isEmpty() && checkHandler != null && !checkHandler(cancelHandler)) {
      return Err('Extension "$extensionIdValue" does not export cancel handler "$cancelHandler"');
    }
    final capturedHost = activeHost;
    if (capturedHost == null) return Err("No active editor host is bound");
    final scene = sceneBridge.activeScene();
    if (scene == null) return Err("No active scene is attached");
    if (ownedPickScene != null && ownedPickScene != scene) _ = cancelOwnedPointPick();

    final resolvedPrompt = prompt.trim().isEmpty() ? "Click a point in the viewport" : prompt.trim();
    final stayActive = continuous == true;
    final tool = ModalPointPickTool.of(scene);
    var completedNormally = false;
    ownedPickScene = scene;
    pickSessionActive = true;
    tool.begin(resolvedPrompt, (objectId, point) -> {
      if (point.length >= 3) {
        lastPick = EditorPickedPoint(objectId, point[0], point[1], point[2]);
      } else {
        lastPick = EditorPickedPoint(objectId, 0.0, 0.0, 0.0);
      }
      final shouldComplete = !stayActive;
      if (shouldComplete) {
        completedNormally = true;
        if (ownedPickScene == scene) {
          pickSessionActive = false;
          ownedPickScene = null;
        }
      }
      final invoke = invokePickCallback;
      if (invoke != null) invoke(pickHandler, capturedHost);
      return shouldComplete;
    }, () -> {
      if (!completedNormally) {
        if (ownedPickScene == scene) {
          pickSessionActive = false;
          ownedPickScene = null;
        }
        if (!cancelHandler.isEmpty()) {
          final invoke = invokePickCallback;
          if (invoke != null) invoke(cancelHandler, capturedHost);
        }
      }
    });
    capturedHost.invalidateView();
    return Ok(true);
  }

  public function cancelPointPick():Result<Bool, String> {
    final cancelled = cancelOwnedPointPick();
    if (cancelled) activeHost?.invalidateView();
    return Ok(cancelled);
  }

  public function isPointPickActive():Result<Bool, String> {
    if (!pickSessionActive) return Ok(false);
    final scene = ownedPickScene;
    if (scene == null) {
      pickSessionActive = false;
      return Ok(false);
    }
    final active = ModalPointPickTool.existing(scene)?.isActive() == true;
    if (!active) {
      pickSessionActive = false;
      ownedPickScene = null;
    }
    return Ok(active);
  }

  public function lastPickedPoint():Result<Null<EditorPickedPoint>, String> return Ok(lastPick);

  public function beginSceneEditBatch(label:String):Result<Bool, String> return sceneBridge.beginSceneEditBatch(label);

  public function commitSceneEditBatch():Result<Bool, String> return sceneBridge.commitSceneEditBatch();

  public function cancelSceneEditBatch():Result<Bool, String> return sceneBridge.cancelSceneEditBatch();

  public function createObject(kind:String, label:String, x:Float, y:Float, z:Float):Result<String, String>
    return sceneBridge.createObject(kind, label, x, y, z);

  public function duplicateObject(id:String):Result<String, String> return sceneBridge.duplicateObject(id);

  public function renameObject(id:String, label:String):Result<Bool, String> return sceneBridge.renameObject(id, label);

  public function setObjectTransform(id:String, x:Float, y:Float, z:Float):Result<Bool, String>
    return sceneBridge.setObjectTransform(id, x, y, z);

  public function setObjectDimensions(id:String, width:Float, height:Float, depth:Float):Result<Bool, String>
    return sceneBridge.setObjectDimensions(id, width, height, depth);

  public function setObjectVisibility(id:String, visible:Bool):Result<Bool, String>
    return sceneBridge.setObjectVisibility(id, visible);

  public function setObjectColor(id:String, red:Float, green:Float, blue:Float):Result<Bool, String>
    return sceneBridge.setObjectColor(id, red, green, blue);

  public function setObjectMetadata(id:String, key:String, value:Null<String>):Result<Bool, String>
    return sceneBridge.setObjectMetadata(id, key, value);

  public function deleteObject(id:String):Result<Bool, String> return sceneBridge.deleteObject(id);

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
}

/**
 * Shared `PluginSdkGenerator` factory for desktop `.hx` `EditorExtension` plugins.
 * Injects `materia.EditorHost` generated directly from `@:service interface EditorExtensionHostService`
 * and `materia.Host` for dual-target extensions (plus `haxeon.ui` via `includePluginUi: true`), along with
 * `callService(method, argsJson)` for host-registered domain services (`cad.*`, `aec.*`, `project.*`, etc.).
 */
class SourceEditorExtensionHost {
  /** Supported Materia desktop editor extension API version. */
  public static inline final API_VERSION = 1;

  /** Virtual module path for the generated `materia.EditorHost` RPC SDK. */
  public static final SDK_PATH = "materia/EditorHost.hx";

  /** Virtual module path for the shared dual-target `materia.Host` RPC SDK. */
  public static final COMMON_SDK_PATH = "materia/Host.hx";

  /** Virtual package name for generated per-domain typed RPC SDK modules (e.g. `materia.domains.Cad`). */
  public static inline final DOMAIN_SDK_PACKAGE = "materia.domains";

  static final CACHED_SDK_SOURCE:String = buildSdkSource();

  static final CACHED_COMMON_SDK_SOURCE:String = buildCommonSdkSource();

  /** Generates the typed `materia.EditorHost` virtual SDK source from `EditorExtensionHostService`. */
  public static function generateSdkSource():String return CACHED_SDK_SOURCE;

  /** Generates the shared dual-target `materia.Host` virtual SDK (`extensionId`, `log`, `callService`). */
  public static function generateCommonSdkSource():String return CACHED_COMMON_SDK_SOURCE;

  /** Generates typed `materia.domains.*` virtual SDK files from registered host domain `ServiceMethodInfo`s. */
  public static function generateDomainSdkFiles(methods:ReadonlyArray<ServiceMethodInfo>):Array<VirtualSource> {
    if (methods.length == 0) return [];
    final modules = PluginSdkGenerator.generateDomainModules(DOMAIN_SDK_PACKAGE, methods, API_VERSION);
    return [for (module in modules) {path: module.virtualPath, content: module.source}];
  }

  static function buildSdkSource():String {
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

  static function buildCommonSdkSource():String {
    final template = SourceEditorInstanceHost("", []);
    defer template.dispose();
    final all = ServiceDispatch.of<EditorExtensionHostService>(template);
    final common = [for (m in all) if (m.name == "extensionId" || m.name == "log") m];
    return PluginSdkGenerator.generate({
      packageName: "materia",
      className: "Host",
      apiVersion: API_VERSION,
      includeGenericCall: true
    }, common);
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
    methodCaps.set("beginPointPick", "scene.pick");
    methodCaps.set("cancelPointPick", "scene.pick");
    methodCaps.set("isPointPickActive", "scene.pick");
    methodCaps.set("lastPickedPoint", "scene.pick");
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
