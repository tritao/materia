package materia.extensions.runtime;

import haxeon.plugins.PluginHostRouter;
import haxeon.plugins.PluginHostRouter.PluginCapabilityPolicy;
import haxeon.plugins.PluginSdkGenerator;
import haxeon.plugins.SourcePlugin.VirtualSource;
import materia.cad.blueprint.commands.ExtensionCatalog.ExtensionSessionAccess;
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

  final capabilityPolicy:PluginCapabilityPolicy;

  public function new(final extensionIdValue:String, final logsSink:Array<String>,
      ?capabilities:ReadonlyArray<String>) {
    capabilityPolicy = SourceExtensionHost.buildCapabilityPolicy(capabilities ?? []);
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
    return PluginHostRouter.dispatchServiceChecked(methods, method, payload, capabilityPolicy);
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

  /** Virtual module path for the shared dual-target `materia.Host` RPC SDK. */
  public static final COMMON_SDK_PATH = "materia/Host.hx";

  /** Virtual package name for generated per-domain typed RPC SDK modules (e.g. `materia.domains.Cad`). */
  public static inline final DOMAIN_SDK_PACKAGE = "materia.domains";

  static final CACHED_SDK_SOURCE:String = buildSdkSource();

  static final CACHED_COMMON_SDK_SOURCE:String = buildCommonSdkSource();

  /** Generates the typed `materia.ExtensionHost` virtual SDK source from `MateriaExtensionHostService`. */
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
    final template = SourceExtensionInstanceHost("", []);
    final methods = ServiceDispatch.of<MateriaExtensionHostService>(template);
    return PluginSdkGenerator.generate({
      packageName: "materia",
      className: "ExtensionHost",
      apiVersion: API_VERSION,
      includeGenericCall: true
    }, methods);
  }

  static function buildCommonSdkSource():String {
    final template = SourceExtensionInstanceHost("", []);
    final all = ServiceDispatch.of<MateriaExtensionHostService>(template);
    final common = [for (m in all) if (m.name == "extensionId" || m.name == "log") m];
    return PluginSdkGenerator.generate({
      packageName: "materia",
      className: "Host",
      apiVersion: API_VERSION,
      includeGenericCall: true
    }, common);
  }

  /** Builds the capability policy enforced for every extension instance (fail-closed when `granted` is empty). */
  public static function buildCapabilityPolicy(granted:ReadonlyArray<String>):PluginCapabilityPolicy {
    final methods = Map<String, String>();
    methods.set("currentPartSource", "part.read");
    return PluginCapabilityPolicy(granted, methods, true, null, ".service");
  }
}
