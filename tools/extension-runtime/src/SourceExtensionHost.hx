package materia.extensions.runtime;

import haxeon.plugins.PluginHostRouter;
import materia.component.commands.ExtensionCatalog.ExtensionSessionAccess;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Typed host RPC contract exposed to runtime `.hx` Materia extensions via `ServiceDispatch` and `PluginHostRouter`. */
@:service
interface MateriaExtensionHostService {
  /** Appends a diagnostic message to the active extension's log buffer. */
  function log(message:String):Result<Bool, String>;

  /** Returns the compact JSON arguments passed to the currently executing extension command. */
  @:readOnly
  function commandInputJson():Result<String, String>;

  /** Returns the active `.part.hxon` source text when invoked inside an MCP session, or `""` otherwise. */
  @:readOnly
  function currentPartSource():Result<String, String>;

  /** Returns the active extension's identifier. */
  @:readOnly
  function extensionId():Result<String, String>;
}

private class MateriaExtensionHostServiceImpl implements MateriaExtensionHostService {
  public function new(final extensionIdValue:String,
      final inputJsonValue:String,
      final logsSink:Array<String>,
      final session:Null<ExtensionSessionAccess>) {}

  public function log(message:String):Result<Bool, String> {
    logsSink.push(message);
    return Ok(true);
  }

  public function commandInputJson():Result<String, String> return Ok(inputJsonValue);

  public function currentPartSource():Result<String, String> {
    final doc = session?.currentPartHxon();
    return Ok(doc != null ? doc.source : "");
  }

  public function extensionId():Result<String, String> return Ok(extensionIdValue);
}

/**
 * Shared `PluginHostRouter` + `ServiceDispatch` adapter for runtime `.hx` Materia extensions.
 * Injects the virtual `materia.ExtensionHost` SDK on top of `haxeon.PluginRpc`.
 */
class SourceExtensionHost {
  /** Supported Materia runtime extension API version. */
  public static inline final API_VERSION = 1;

  /** Virtual module path injected into every runtime `.hx` Materia extension. */
  public static final SDK_PATH = "materia/ExtensionHost.hx";

  /** Haxeon source for the virtual `materia.ExtensionHost` facade available inside user `.hx` extensions. */
  public static final SDK_SOURCE = [
    "package materia;",
    "import haxeon.PluginRpc;",
    "import std.json.Json;",
    "import std.json.JsonField;",
    "import std.json.JsonObject;",
    "import std.json.JsonValue;",
    "class ExtensionHost {",
    "  public static inline final API_VERSION = 1;",
    "  static function decodeString(raw:String):String {",
    "    return switch Json.parse(raw) {",
    "      case Ok(Text(s)): s;",
    "      default: raw;",
    "    };",
    "  }",
    "  public static function log(message:String):Void {",
    "    final payload = Json.print(JsonValue.Object(JsonObject.of([JsonField(\"message\", JsonValue.Text(message))])));",
    "    _ = PluginRpc.call(\"\", \"log\", payload);",
    "  }",
    "  public static function commandInputJson():String return decodeString(PluginRpc.call(\"\", \"commandInputJson\", \"{}\"));",
    "  public static function currentPartSource():String return decodeString(PluginRpc.call(\"\", \"currentPartSource\", \"{}\"));",
    "  public static function extensionId():String return decodeString(PluginRpc.call(\"\", \"extensionId\", \"{}\"));",
    "}",
  ].join("\n") + "\n";

  /** Acquires one owner on the shared `PluginHostRouter`. */
  public static function acquire():Void PluginHostRouter.acquire();

  /** Releases one owner on the shared `PluginHostRouter`. */
  public static function release():Void PluginHostRouter.release();

  /** Runs `body` with a typed `MateriaExtensionHostService` bound on `PluginHostRouter` for the active invocation. */
  public static function withContext<T>(extensionId:String,
      inputJson:String,
      logs:Array<String>,
      session:Null<ExtensionSessionAccess>,
      body:() -> T):T {
    final methods:ReadonlyArray<ServiceMethodInfo> =
      ServiceDispatch.of<MateriaExtensionHostService>(MateriaExtensionHostServiceImpl(extensionId, inputJson, logs,
      session));
    return PluginHostRouter.withFallback((_, method, payload) -> PluginHostRouter.dispatchService(methods, method,
      payload), body);
  }
}
