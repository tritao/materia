package materia.extensions.runtime;

import haxeon.plugins.PluginHostRouter;
import haxeon.plugins.PluginSdkGenerator;
import materia.component.commands.ExtensionCatalog.ExtensionSessionAccess;
import std.Exception;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Typed host RPC contract exposed to runtime `.hx` Materia extensions via `ServiceDispatch` and `PluginHostRouter`. */
@:service
interface MateriaExtensionHostService {
  /** Appends a diagnostic message to this extension's log buffer. */
  function log(message:String):Result<Bool, String>;

  /** Returns the compact JSON arguments passed to the currently executing extension command. */
  @:readOnly
  function commandInputJson():Result<String, String>;

  /** Returns the active `.part.hxon` source text when bound to an MCP session, or `""` otherwise. */
  @:readOnly
  function currentPartSource():Result<String, String>;

  /** Returns this extension's identifier. */
  @:readOnly
  function extensionId():Result<String, String>;
}

/** Per-extension isolated host state routed strictly via the extension's unique `PluginHostRouter` token. */
class SourceExtensionInstanceHost implements MateriaExtensionHostService {
  /** Current command input JSON for the active call on this extension instance. */
  public var currentInputJson:String = "{}";

  /** Optional live MCP session access bound to this extension instance. */
  public var session:Null<ExtensionSessionAccess> = null;

  /** Optional built-in host `ServiceMethodInfo` table (e.g. `McpSession` domains) exposed via `callService`. */
  public var hostServices:ReadonlyArray<ServiceMethodInfo> = [];

  final coreMethods:ReadonlyArray<ServiceMethodInfo>;

  public function new(final extensionIdValue:String, final logsSink:Array<String>) {
    coreMethods = ServiceDispatch.of<MateriaExtensionHostService>(this);
  }

  public function log(message:String):Result<Bool, String> {
    logsSink.push(message);
    return Ok(true);
  }

  public function commandInputJson():Result<String, String> return Ok(currentInputJson);

  public function currentPartSource():Result<String, String> {
    final doc = session?.currentPartHxon();
    return Ok(doc != null ? doc.source : "");
  }

  public function extensionId():Result<String, String> return Ok(extensionIdValue);

  /** Dispatches `method` against `MateriaExtensionHostService` first, then any attached `hostServices` (`McpSession`). */
  public function dispatch(method:String, payload:String):String {
    for (candidate in coreMethods) {
      if (candidate.name == method) return PluginHostRouter.dispatchService(coreMethods, method, payload);
    }
    if (hostServices.length > 0) {
      for (candidate in hostServices) {
        if (candidate.name == method) return PluginHostRouter.dispatchService(hostServices, method, payload);
      }
    }
    throw Exception('unknown Materia host method "$method"');
  }
}

/**
 * Shared `PluginHostRouter` + `PluginSdkGenerator` factory for runtime `.hx` Materia extensions.
 * Generates the virtual `materia.ExtensionHost` SDK directly from `@:service interface MateriaExtensionHostService`.
 */
class SourceExtensionHost {
  /** Supported Materia runtime extension API version. */
  public static inline final API_VERSION = 1;

  /** Virtual module path injected into every runtime `.hx` Materia extension. */
  public static final SDK_PATH = "materia/ExtensionHost.hx";

  /** Generates the typed `materia.ExtensionHost` virtual SDK source from `MateriaExtensionHostService`. */
  public static function generateSdkSource():String {
    final template = SourceExtensionInstanceHost("", []);
    final methods = ServiceDispatch.of<MateriaExtensionHostService>(template);
    return PluginSdkGenerator.generate({
      packageName: "materia",
      className: "ExtensionHost",
      apiVersion: API_VERSION,
      includeGenericCall: true
    }, methods);
  }

  /** Acquires one owner on the shared `PluginHostRouter`. */
  public static function acquire():Void PluginHostRouter.acquire();

  /** Releases one owner on the shared `PluginHostRouter`. */
  public static function release():Void PluginHostRouter.release();

  /** Registers an isolated per-extension host under a unique `PluginHostRouter` token. */
  public static function register(instance:SourceExtensionInstanceHost):String {
    return PluginHostRouter.registerToken((method, payload) -> instance.dispatch(method, payload));
  }

  /** Unregisters a previously assigned per-extension host token. */
  public static function unregister(token:String):Void PluginHostRouter.unregisterToken(token);
}
