package app.extensions;

import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.plugins.PluginHostRouter;
import haxeon.plugins.PluginSdkGenerator;
import std.Exception;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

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

  public function new(final extensionIdValue:String, final logsSink:Array<String>) {
    coreMethods = ServiceDispatch.of<EditorExtensionHostService>(this);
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
    return PluginHostRouter.dispatchService(coreMethods, method, payload);
  }
}

/**
 * Shared `PluginHostRouter` + `PluginSdkGenerator` factory for desktop `.hx` `EditorExtension` plugins.
 * Generates the virtual `materia.EditorHost` SDK directly from `@:service interface EditorExtensionHostService`.
 */
class SourceEditorExtensionHost {
  /** Supported Materia desktop editor extension API version. */
  public static inline final API_VERSION = 1;

  /** Virtual module path injected into every runtime `.hx` editor extension. */
  public static final SDK_PATH = "materia/EditorHost.hx";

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

  /** Acquires one owner on the shared `PluginHostRouter`. */
  public static function acquire():Void PluginHostRouter.acquire();

  /** Releases one owner on the shared `PluginHostRouter`. */
  public static function release():Void PluginHostRouter.release();

  /** Registers an isolated per-extension host under a unique `PluginHostRouter` token. */
  public static function register(instance:SourceEditorInstanceHost):String {
    return PluginHostRouter.registerToken((method, payload) -> instance.dispatch(method, payload));
  }

  /** Unregisters a previously assigned per-extension host token. */
  public static function unregister(token:String):Void PluginHostRouter.unregisterToken(token);
}
