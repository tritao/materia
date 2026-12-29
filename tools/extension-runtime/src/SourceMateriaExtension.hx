package materia.extensions.runtime;

import haxeon.plugins.LivePluginReloader;
import haxeon.plugins.LivePluginReloader.LiveReloadOptions;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.SourcePlugin;
import haxeon.plugins.SourcePlugin.RefreshOutcome;
import materia.component.commands.ExtensionCatalog.ExtensionCommandDomain;
import materia.component.commands.ExtensionCatalog.ExtensionSessionAccess;
import materia.component.commands.ExtensionCatalog.MateriaExtension;
import materia.component.extensions.ExtensionManifest;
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
 * Accepts either a declarative `PluginManifest` (`plugin.json`) or a standalone `.hx` file (`fromFile`).
 * Supports synchronous `refresh()` as well as debounced background hot-reload via `update(now)`.
 */
class SourceMateriaExtension implements MateriaExtension implements Disposable {
  /** Declarative plugin manifest describing this extension's sources and metadata. */
  public final pluginManifest:PluginManifest;

  final plugin:SourcePlugin;
  final reloader:LivePluginReloader;
  final extensionIdValue:String;
  final extensionManifest:ExtensionManifest;
  final domainName:String;
  final commandSpecs:Array<SourceExtensionCommandSpec>;
  final logEntries:Array<String> = [];
  var sessionAccess:Null<ExtensionSessionAccess> = null;
  var disposed:Bool = false;

  /** Compiles and loads the extension described by `manifest`. */
  public function new(manifest:PluginManifest,
      ?stdlibPath:String,
      livePatching:Bool = true,
      ?reloadOptions:LiveReloadOptions) {
    pluginManifest = manifest;
    SourceExtensionHost.acquire();
    var loaded:Null<SourcePlugin> = null;
    try {
      loaded = SourcePlugin.fromManifest(manifest,
        [{path: SourceExtensionHost.SDK_PATH, content: SourceExtensionHost.SDK_SOURCE}], null, stdlibPath, livePatching,
        true);
    } catch (error:Exception) {
      SourceExtensionHost.release();
      throw error;
    }
    plugin = loaded;
    reloader = LivePluginReloader(loaded, reloadOptions ?? {threadName: "materia.ext.build"});
    final resolvedId = callOptionalString(loaded, manifest.id, logEntries, "extensionId") ?? manifest.id;
    extensionIdValue = resolvedId;
    final version = callOptionalString(loaded, resolvedId, logEntries, "extensionVersion") ?? manifest.version;
    final displayName = callOptionalString(loaded, resolvedId, logEntries, "extensionDisplayName")
      ?? manifest.displayName;
    final dependsOn = resolveDependencies(manifest.dependsOn,
      callOptionalString(loaded, resolvedId, logEntries, "extensionDependsOn"));
    extensionManifest = ExtensionManifest(resolvedId, version, displayName, dependsOn);
    final rawDomain = callOptionalString(loaded, resolvedId, logEntries, "commandDomain");
    domainName = rawDomain != null && !rawDomain.trim().isEmpty() ? rawDomain.trim() : resolvedId;
    commandSpecs = parseCommands(callOptionalString(loaded, resolvedId, logEntries, "commands"));
  }

  /** Convenience factory for a single standalone `.hx` extension file without a `plugin.json`. */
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
    sessionAccess = access;
    return [];
  }

  /** Polls file timestamps and drives debounced background hot-reload at monotonic time `now` (in seconds). */
  public function update(now:Float):Bool {
    if (disposed) return false;
    return SourceExtensionHost.withContext(extensionIdValue, "{}", logEntries, sessionAccess,
      () -> reloader.update(now));
  }

  /** Requests an asynchronous background recompile of this extension. */
  public function requestRefresh():Bool return reloader.requestRefresh();

  /** Whether a background compilation is currently in flight. */
  public function busy():Bool return reloader.busy();

  /** Synchronously re-reads source files and live-patches or reloads the extension in place. */
  public function refresh():Result<RefreshOutcome, String> {
    if (disposed) return Err("SourceMateriaExtension has been disposed");
    return SourceExtensionHost.withContext(extensionIdValue, "{}", logEntries, sessionAccess, () -> plugin.refresh());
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

  /** Disposes the reloader and loaded plugin module and releases the host bridge owner. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    sessionAccess = null;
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
    final encoded = Json.print(input);
    try {
      final raw = SourceExtensionHost.withContext(extensionIdValue, encoded, logEntries, sessionAccess,
        () -> plugin.callString(spec.handler) ?? "");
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

  static function callOptionalString(loaded:SourcePlugin,
      extId:String,
      logs:Array<String>,
      name:String):Null<String> {
    if (loaded.findFunctionId(name) == null) return null;
    return SourceExtensionHost.withContext(extId, "{}", logs, null, () -> loaded.callString(name));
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
