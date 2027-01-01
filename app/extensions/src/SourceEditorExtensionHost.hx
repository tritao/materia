package app.extensions;

import app.core.editor.viewport.ModalPointPickInput.ModalPointPickTool;
import app.core.ui.SceneSurface;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.plugins.PluginHostRouter;
import haxeon.plugins.PluginHostRouter.PluginCapabilityPolicy;
import haxeon.plugins.PluginSdkGenerator;
import haxeon.plugins.SourcePlugin.VirtualSource;
import materia.extensions.contract.EditorExtensionContract;
import materia.extensions.contract.EditorExtensionContract.EditorExtensionHostService;
import materia.extensions.contract.EditorExtensionContract.EditorOverlayColor;
import materia.extensions.contract.EditorExtensionContract.EditorOverlayPrimitive;
import materia.extensions.contract.EditorExtensionContract.EditorOverlayVec3;
import materia.extensions.contract.EditorExtensionContract.EditorPickedPoint;
import materia.extensions.contract.EditorExtensionContract.EditorSceneObjectSummary;
import std.Disposable;
import std.Exception;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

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
  var nextPickSessionId:Int = 0;
  var activePickSessionId:Int = 0;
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
    if (!pickSessionActive) return false;
    final sessionId = activePickSessionId;
    final scene = ownedPickScene;
    final tool = scene == null ? null : ModalPointPickTool.existing(scene);
    final cancelled = tool != null && tool.isActive() && tool.cancel();
    if (activePickSessionId == sessionId) {
      activePickSessionId = 0;
      ownedPickScene = null;
      pickSessionActive = false;
    }
    return cancelled;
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
    if (pickSessionActive) _ = cancelOwnedPointPick();

    final resolvedPrompt = prompt.trim().isEmpty() ? "Click a point in the viewport" : prompt.trim();
    final stayActive = continuous == true;
    final tool = ModalPointPickTool.of(scene);
    final sessionId = ++nextPickSessionId;
    var completedNormally = false;
    activePickSessionId = sessionId;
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
        if (activePickSessionId == sessionId) {
          activePickSessionId = 0;
          pickSessionActive = false;
          ownedPickScene = null;
        }
      }
      final invoke = invokePickCallback;
      if (invoke != null) invoke(pickHandler, capturedHost);
      final chainedNewPick = activePickSessionId != 0 && activePickSessionId != sessionId;
      return shouldComplete && !chainedNewPick;
    }, () -> {
      if (!completedNormally && activePickSessionId == sessionId) {
        activePickSessionId = 0;
        pickSessionActive = false;
        ownedPickScene = null;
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
      activePickSessionId = 0;
      pickSessionActive = false;
      return Ok(false);
    }
    final active = ModalPointPickTool.existing(scene)?.isActive() == true;
    if (!active) {
      activePickSessionId = 0;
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
  public static inline final API_VERSION = EditorExtensionContract.API_VERSION;

  /** Virtual module path for the generated `materia.EditorHost` RPC SDK. */
  public static final SDK_PATH = EditorExtensionContract.EDITOR_SDK_PATH;

  /** Virtual module path for the shared dual-target `materia.Host` RPC SDK. */
  public static final COMMON_SDK_PATH = EditorExtensionContract.COMMON_SDK_PATH;

  /** Virtual package name for generated per-domain typed RPC SDK modules (e.g. `materia.domains.Cad`). */
  public static inline final DOMAIN_SDK_PACKAGE = EditorExtensionContract.DOMAIN_SDK_PACKAGE;

  /** Generates the typed `materia.EditorHost` virtual SDK source from `EditorExtensionHostService`. */
  public static function generateSdkSource():String return EditorExtensionContract.generateEditorSdkSource();

  /** Generates the shared dual-target `materia.Host` virtual SDK (`extensionId`, `log`, `callService`). */
  public static function generateCommonSdkSource():String return EditorExtensionContract.generateCommonSdkSource();

  /** Generates typed `materia.domains.*` virtual SDK files from registered host domain `ServiceMethodInfo`s. */
  public static function generateDomainSdkFiles(methods:ReadonlyArray<ServiceMethodInfo>):Array<VirtualSource> {
    if (methods.length == 0) return [];
    final modules = PluginSdkGenerator.generateDomainModules(DOMAIN_SDK_PACKAGE, methods, API_VERSION);
    return [for (module in modules) {path: module.virtualPath, content: module.source}];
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
