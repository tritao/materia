package materia.extensions.runtime;

import haxeon.plugins.LivePluginReloader;
import haxeon.plugins.LivePluginReloader.LiveReloadOptions;
import haxeon.plugins.PluginHostRouter;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.SourcePlugin;
import haxeon.plugins.SourcePlugin.RefreshOutcome;
import materia.component.commands.ExtensionCatalog.ExtensionCommandDomain;
import materia.component.commands.ExtensionCatalog.ExtensionSessionAccess;
import materia.component.commands.ExtensionCatalog.MateriaExtension;
import materia.component.extensions.ExtensionManifest;
import materia.extensions.runtime.SourceExtensionHost.SourceExtensionInstanceHost;
import std.Disposable;
import std.Exception;
import std.collections.ReadonlyArray;
import std.fs.Path;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.rpc.ServiceDispatch.DispatchError;
import std.rpc.ServiceDispatch.ProgressEvent;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Metadata for one MCP/RPC command exported by a runtime `.hx` Materia extension. */
struct SourceExtensionCommandSpec {
  /** Public command name (for example `"custom.echo"`). */
  public final name:String;
  /** Human-readable command documentation. */
  public final doc:String;
  /** Whether the command is read-only. */
  public final readOnly:Bool;
  /** Name of the exported `() -> String` function in the `.hx` extension. */
  public final handler:String;
}

/**
 * A runtime-compiled, live-reloading `.hx` implementation of `MateriaExtension` backed by `haxeon-plugins`.
 *
 * Accepts a declarative `PluginManifest` (`plugin.toml`, `[plugin]` in `haxeon.toml`, or standalone `.hx` via `fromFile`).
 * Routes all host callbacks strictly through a per-instance `PluginHostRouter` token (no global ambient state) and
 * optionally exposes built-in `McpSession` commands via `setHostServices(...)`.
 */
class SourceMateriaExtension implements MateriaExtension implements Disposable {
  /** Declarative plugin manifest describing this extension's sources and metadata. */
  public final pluginManifest:PluginManifest;

  final plugin:SourcePlugin;
  final reloader:LivePluginReloader;
  final instanceHost:SourceExtensionInstanceHost;
  final hostToken:String;
  final extensionIdValue:String;
  final extensionManifest:ExtensionManifest;
  final domainName:String;
  final commandSpecs:Array<SourceExtensionCommandSpec>;
  final logEntries:Array<String> = [];
  var disposed:Bool = false;

  /** Compiles and loads the extension described by `manifest`. */
  public function new(manifest:PluginManifest,
      ?stdlibPath:String,
      livePatching:Bool = true,
      ?reloadOptions:LiveReloadOptions) {
    pluginManifest = manifest;
    SourceExtensionHost.acquire();
    final host = SourceExtensionInstanceHost(manifest.id, logEntries);
    final token = SourceExtensionHost.register(host);
    var loaded:Null<SourcePlugin> = null;
    try {
      loaded = SourcePlugin.fromManifest(manifest,
        [{path: SourceExtensionHost.SDK_PATH, content: SourceExtensionHost.generateSdkSource()}], null, stdlibPath,
        livePatching, true, token);
    } catch (error:Exception) {
      SourceExtensionHost.unregister(token);
      SourceExtensionHost.release();
      throw error;
    }
    plugin = loaded;
    reloader = LivePluginReloader(loaded, reloadOptions ?? {threadName: "materia.ext.build"});
    final resolvedId = callOptionalString(loaded, "extensionId") ?? manifest.id;
    extensionIdValue = resolvedId;
    if (resolvedId != manifest.id) {
      final rebound = SourceExtensionInstanceHost(resolvedId, logEntries);
      PluginHostRouter.updateToken(token, (m, p) -> rebound.dispatch(m, p));
      instanceHost = rebound;
    } else {
      instanceHost = host;
    }
    hostToken = token;
    final version = callOptionalString(loaded, "extensionVersion") ?? manifest.version;
    final displayName = callOptionalString(loaded, "extensionDisplayName") ?? manifest.displayName;
    final dependsOn = resolveDependencies(manifest.dependsOn, callOptionalString(loaded, "extensionDependsOn"));
    extensionManifest = ExtensionManifest(resolvedId, version, displayName, dependsOn);
    final rawDomain = callOptionalString(loaded, "commandDomain");
    domainName = rawDomain != null && !rawDomain.trim().isEmpty() ? rawDomain.trim() : resolvedId;
    commandSpecs = parseCommands(callOptionalString(loaded, "commands"));
  }

  /** Convenience factory for a single standalone `.hx` extension file without a `plugin.toml`. */
  public static function fromFile(sourcePath:Path,
      ?stdlibPath:String,
      livePatching:Bool = true):SourceMateriaExtension {
    return SourceMateriaExtension(PluginManifest.fromSourceFile(sourcePath.toString(), SourceExtensionHost.API_VERSION),
      stdlibPath, livePatching);
  }

  public function id():String return extensionIdValue;

  public function manifest():ExtensionManifest return extensionManifest;

  public function commandDomains():Array<ExtensionCommandDomain> {
    if (commandSpecs.length == 0) return [];
    return [
      {
        name: domainName,
        build: () -> buildMethods()
      }
    ];
  }

  public function sessionCommandDomains(access:ExtensionSessionAccess):Array<ExtensionCommandDomain> {
    instanceHost.session = access;
    return [];
  }

  /** Exposes built-in host `ServiceMethodInfo` entries (e.g. `McpSession` commands) to `ExtensionHost.callService(...)`. */
  public function setHostServices(methods:ReadonlyArray<ServiceMethodInfo>):Void {
    instanceHost.hostServices = methods;
  }

  /** Polls file timestamps and drives debounced background hot-reload at monotonic time `now` (in seconds). */
  public function update(now:Float):Bool {
    if (disposed) return false;
    return reloader.update(now);
  }

  /** Requests an asynchronous background recompile of this extension. */
  public function requestRefresh():Bool return reloader.requestRefresh();

  /** Whether a background compilation is currently in flight. */
  public function busy():Bool return reloader.busy();

  /** Synchronously re-reads source files and live-patches or reloads the extension in place. */
  public function refresh():Result<RefreshOutcome, String> {
    if (disposed) return Err("SourceMateriaExtension has been disposed");
    return plugin.refresh();
  }

  /** Invokes exported command `commandName` directly with JSON arguments `input`. */
  public function invokeCommand(commandName:String, input:JsonValue):Result<JsonValue, DispatchError> {
    for (spec in commandSpecs) {
      if (spec.name == commandName) return invokeSpec(spec, input);
    }
    return Err(InvalidArgs('Unknown extension command "$commandName"'));
  }

  /** Current compiled revision running inside this extension. */
  public function revision():Int return plugin.revision;

  /** Last compile or reload diagnostic, or `null` when healthy. */
  public function lastError():Null<String> return plugin.lastError;

  /** Messages logged by this extension via `materia.ExtensionHost.log(...)`. */
  public function logs():ReadonlyArray<String> return logEntries;

  /** Disposes the reloader and loaded plugin module, retiring its router token and releasing the bridge owner. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    instanceHost.session = null;
    instanceHost.hostServices = [];
    SourceExtensionHost.unregister(hostToken);
    reloader.dispose();
    plugin.dispose();
    SourceExtensionHost.release();
  }

  function buildMethods():Array<ServiceMethodInfo> {
    final anyObjectSchema = JsonValue.Object(JsonObject.of([JsonField("type", JsonValue.Text("object"))]));
    final out:Array<ServiceMethodInfo> = [];
    for (spec in commandSpecs) {
      final captured = spec;
      out.push({
        name: captured.name,
        doc: captured.doc,
        readOnly: captured.readOnly,
        inputSchema: anyObjectSchema,
        outputSchema: JsonValue.Object(JsonObject.of([])),
        errorSchema: null,
        invokeJson: input -> invokeSpec(captured, input),
        invokeWithProgress: (input: JsonValue, _listener: (ProgressEvent) -> Void) -> invokeSpec(captured, input)
      });
    }
    return out;
  }

  function invokeSpec(spec:SourceExtensionCommandSpec, input:JsonValue):Result<JsonValue, DispatchError> {
    if (disposed) return Err(HandlerError("Extension has been disposed"));
    final prevInput = instanceHost.currentInputJson;
    instanceHost.currentInputJson = Json.print(input);
    defer instanceHost.currentInputJson = prevInput;
    try {
      final raw = plugin.callString(spec.handler) ?? "";
      if (raw.startsWith("error:")) {
        return Err(HandlerError(raw.removePrefix("error:")));
      }
      return switch Json.parse(raw) {
        case Ok(parsed): Ok(parsed);
        case Err(_): Ok(JsonValue.Text(raw));
      };
    } catch (error:Exception) {
      return Err(HandlerError(error.message));
    }
  }

  static function callOptionalString(loaded:SourcePlugin, name:String):Null<String> {
    if (loaded.findFunctionId(name) == null) return null;
    return loaded.callString(name);
  }

  static function resolveDependencies(manifestDeps:ReadonlyArray<String>, exportedRaw:Null<String>):Array<String> {
    final out:Array<String> = manifestDeps.copy();
    if (exportedRaw != null && !exportedRaw.trim().isEmpty()) {
      for (part in exportedRaw.split(",")) {
        final trimmed = part.trim();
        if (!trimmed.isEmpty() && !out.contains(trimmed)) out.push(trimmed);
      }
    }
    return out;
  }

  static function parseCommands(raw:Null<String>):Array<SourceExtensionCommandSpec> {
    if (raw == null || raw.trim().isEmpty()) return [];
    final parsed:JsonValue = switch Json.parse(raw) {
      case Ok(value): value;
      case Err(error): throw Exception('Invalid extension commands JSON: $error');
    };
    final items:Array<JsonValue> = switch parsed {
      case List(values): values;
      default: throw Exception("Extension commands() must return a JSON array");
    };
    final specs:Array<SourceExtensionCommandSpec> = [];
    for (item in items) {
      final obj = item.asObject();
      if (obj == null) continue;
      final name = obj.string("name");
      if (name == null || name.trim().isEmpty()) continue;
      final doc = obj.string("doc") ?? "";
      final readOnly = obj.bool("readOnly") ?? false;
      final handler = obj.string("handler") ?? name;
      specs.push(SourceExtensionCommandSpec(name, doc, readOnly, handler));
    }
    return specs;
  }
}
