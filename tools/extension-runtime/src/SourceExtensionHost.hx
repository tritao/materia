package materia.extensions.runtime;

import haxeon.plugins.PluginHostRouter;
import haxeon.plugins.PluginHostRouter.PluginCapabilityPolicy;
import haxeon.plugins.PluginSdkGenerator;
import materia.component.commands.ExtensionCatalog.ExtensionSessionAccess;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Typed host RPC contract exposed to runtime `.hx` Materia extensions via `ServiceDispatch` and `PluginHostRouter`. */
@:service
interface MateriaExtensionHostService {
  /** Appends a diagnostic message to this extension's log buffer without modifying the session. */
  @:readOnly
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

  final capabilityPolicy:Null<PluginCapabilityPolicy>;

  public function new(final extensionIdValue:String, final logsSink:Array<String>,
      ?capabilities:ReadonlyArray<String>) {
    capabilityPolicy = capabilities != null && capabilities.length > 0
      ? SourceExtensionHost.buildCapabilityPolicy(capabilities) : null;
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
    final methods = coreMethods.any(candidate -> candidate.name == method) ? coreMethods : hostServices;
    final policy = capabilityPolicy;
    return policy == null ? PluginHostRouter.dispatchService(methods, method, payload)
      : PluginHostRouter.dispatchServiceChecked(methods, method, payload, policy);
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

  /** Restricts session access when the extension declares capabilities. */
  public static function buildCapabilityPolicy(granted:ReadonlyArray<String>):PluginCapabilityPolicy {
    final methods = Map<String, String>();
    methods.set("currentPartSource", "part.read");
    final prefixes = Map<String, String>();
    for (domain in ["cad", "aec", "project", "document", "part", "scene", "robotics"]) {
      prefixes.set('$domain.', '$domain.service');
    }
    return PluginCapabilityPolicy(granted, methods, true, prefixes);
  }
}
