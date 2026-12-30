package app.extensions;

import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.plugins.PluginHostRouter;
import haxeon.plugins.PluginHostRouter.PluginCapabilityPolicy;
import haxeon.plugins.PluginSdkGenerator;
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

/** Typed desktop editor host RPC contract exposed to runtime `.hx` `EditorExtension` plugins. */
@:service
interface EditorExtensionHostService {
  /** Writes a diagnostic message to the editor console (and this extension's log buffer). */
  function log(message:String):Result<Bool, String>;

  /** Logs a failure and displays it in the editor status bar. */
  function reportFailure(message:String):Result<Bool, String>;

  /** Clears the active failure banner in the editor status bar. */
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

  /** Selects scene object `id` in the active scene and requests a redraw. */
  function selectObject(id:String):Result<Bool, String>;

  /** Highlights the specified scene object IDs in the 3D viewport and requests a redraw. */
  function highlightObjects(ids:Array<String>):Result<Bool, String>;

  /** Clears active viewport object highlights and requests a redraw. */
  function clearHighlights():Result<Bool, String>;

  /** Returns the active document label, or `""` when no document is attached. */
  @:readOnly
  function documentLabel():Result<String, String>;

  /** Returns whether modal dialogs or I/O currently block document edits. */
  @:readOnly
  function isDocumentBlocked():Result<Bool, String>;

  /** Requests a UI redraw on the active `WorkbenchHost`. */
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
class SourceEditorInstanceHost implements EditorExtensionHostService {
  /** Active `WorkbenchHost` bound for the duration of a command, panel render, or lifecycle callback. */
  public var activeHost:Null<WorkbenchHost> = null;

  final coreMethods:ReadonlyArray<ServiceMethodInfo>;
  final capabilityPolicy:Null<PluginCapabilityPolicy>;

  public function new(final extensionIdValue:String, final logsSink:Array<String>,
      ?capabilities:ReadonlyArray<String>) {
    coreMethods = ServiceDispatch.of<EditorExtensionHostService>(this);
    capabilityPolicy = capabilities != null && capabilities.length > 0
      ? SourceEditorExtensionHost.buildCapabilityPolicy(capabilities) : null;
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
    final host = activeHost;
    return Ok(host?.selectedTreeKey() ?? "");
  }

  public function sceneObjectCount():Result<Int, String> {
    final scene = resolveScene();
    return Ok(scene == null ? 0 : scene.sceneItems().length);
  }

  public function listSceneObjects():Result<Array<EditorSceneObjectSummary>, String> {
    final scene = resolveScene();
    if (scene == null) return Ok([]);
    return Ok([for (item in scene.sceneItems()) summarize(item)]);
  }

  public function sceneObject(id:String):Result<Null<EditorSceneObjectSummary>, String> {
    final scene = resolveScene();
    if (scene == null) return Ok(null);
    final found = scene.sceneObject(id);
    return Ok(found == null ? null : summarize(found));
  }

  public function selectObject(id:String):Result<Bool, String> {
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

  /** Dispatches `method` against `EditorExtensionHostService` for this extension instance. */
  public function dispatch(method:String, payload:String):String {
    final policy = capabilityPolicy;
    return policy == null ? PluginHostRouter.dispatchService(coreMethods, method, payload)
      : PluginHostRouter.dispatchServiceChecked(coreMethods, method, payload, policy);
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

  static function summarize(item:SceneItemView):EditorSceneObjectSummary {
    return EditorSceneObjectSummary(item.id, item.label, item.kind, item.x, item.y, item.z, item.width, item.height,
      item.depth, item.visible);
  }
}

/**
 * Shared `PluginSdkGenerator` + typed UI DSL factory for desktop `.hx` `EditorExtension` plugins.
 * Injects:
 * - `materia.EditorHost`: generated directly from `@:service interface EditorExtensionHostService`.
 * - `materia.EditorUi`: typed builders for workbenches, commands, dock panels, and panel widgets.
 */
class SourceEditorExtensionHost {
  /** Supported Materia desktop editor extension API version. */
  public static inline final API_VERSION = 1;

  /** Virtual module path for the generated `materia.EditorHost` RPC SDK. */
  public static final SDK_PATH = "materia/EditorHost.hx";

  /** Virtual module path for the typed `materia.EditorUi` declaration and panel builder DSL. */
  public static final UI_DSL_PATH = SourceEditorUiSchema.UI_DSL_PATH;

  /** Typed virtual Haxeon module eliminating hand-escaped JSON strings in desktop editor plugins. */
  public static final UI_DSL_SOURCE = SourceEditorUiSchema.UI_DSL_SOURCE;

  /** Generates the typed `materia.EditorHost` virtual SDK source from `EditorExtensionHostService`. */
  public static function generateSdkSource():String {
    final template = SourceEditorInstanceHost("", []);
    final methods = ServiceDispatch.of<EditorExtensionHostService>(template);
    return PluginSdkGenerator.generate({
      packageName: "materia",
      className: "EditorHost",
      apiVersion: API_VERSION,
      includeGenericCall: false
    }, methods);
  }

  /** Builds the capability policy mapping desktop host RPC methods to declarative `manifest.capabilities`. */
  public static function buildCapabilityPolicy(granted:ReadonlyArray<String>):PluginCapabilityPolicy {
    final methodCaps = Map<String, String>();
    methodCaps.set("selectedObjectId", "scene.read");
    methodCaps.set("sceneObjectCount", "scene.read");
    methodCaps.set("listSceneObjects", "scene.read");
    methodCaps.set("sceneObject", "scene.read");
    methodCaps.set("selectObject", "scene.write");
    methodCaps.set("highlightObjects", "scene.write");
    methodCaps.set("clearHighlights", "scene.write");
    methodCaps.set("executeCommand", "commands.execute");
    methodCaps.set("copyToClipboard", "clipboard.write");
    return PluginCapabilityPolicy(granted, methodCaps, false);
  }
}
