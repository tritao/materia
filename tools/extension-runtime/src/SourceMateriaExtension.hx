package materia.extensions.runtime;

import haxeon.plugins.ManagedSourcePlugin;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.SourcePlugin.RefreshOutcome;
import materia.component.commands.ExtensionCatalog.ExtensionCommandDomain;
import materia.component.commands.ExtensionCatalog.ExtensionSessionAccess;
import materia.component.commands.ExtensionCatalog.MateriaExtension;
import materia.component.extensions.ExtensionManifest;
import materia.extensions.runtime.SourceExtensionHost.SourceExtensionInstanceHost;
import std.Disposable;
import std.Exception;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.rpc.ServiceDispatch.DispatchError;
import std.rpc.ServiceDispatch.ProgressEvent;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Declarative command exposed by a runtime `.hx` Materia extension. */
struct SourceExtensionCommandSpec {
  public final name:String;
  public final doc:String;
  public final readOnly:Bool;
  public final handler:String;
}

/**
 * Runtime `.hx` plugin implementing `MateriaExtension` on top of `ManagedSourcePlugin` (`haxeon-plugins`).
 *
 * Uses a strictly token-bound per-instance `SourceExtensionInstanceHost` with auto-generated
 * `materia.ExtensionHost` SDK, exposing built-in `McpSession` services via `setHostServices(...)`.
 */
class SourceMateriaExtension implements MateriaExtension implements Disposable {
  /** Parsed declarative plugin manifest (`plugin.toml`, `haxeon.toml [plugin]`, or standalone `.hx`). */
  public final pluginManifest:PluginManifest;

  final managed:ManagedSourcePlugin;
  final instanceHost:SourceExtensionInstanceHost;
  final extensionManifest:ExtensionManifest;
  final domainName:String;
  final commandSpecs:Array<SourceExtensionCommandSpec>;
  final logEntries:Array<String> = [];
  var disposed:Bool = false;

  /** Compiles and initializes a runtime `.hx` Materia extension described by `manifest`. */
  public function new(manifest:PluginManifest, ?stdlibPath:String) {
    pluginManifest = manifest;
    final host = SourceExtensionInstanceHost(manifest.id, logEntries, manifest.capabilities);
    final runtime = ManagedSourcePlugin({
      manifest: manifest,
      dispatch: (method, payload) -> host.dispatch(method, payload),
      virtualSources: [
        {path: SourceExtensionHost.SDK_PATH, content: SourceExtensionHost.generateSdkSource()}
      ],
      stdlibPath: stdlibPath,
      livePatching: true,
      includePluginRpc: true
    });
    var id = manifest.id;
    var version = manifest.version;
    var displayName = manifest.displayName;
    var deps:Array<String> = [];
    var domain = manifest.id;
    var parsedCommands:Array<SourceExtensionCommandSpec> = [];
    try {
      id = runtime.callOptionalString("extensionId") ?? manifest.id;
      version = runtime.callOptionalString("extensionVersion") ?? manifest.version;
      displayName = runtime.callOptionalString("displayName") ?? manifest.displayName;
      deps = ManagedSourcePlugin.mergeDependencies(manifest.dependsOn, runtime.callOptionalString("dependsOn"));
      domain = manifest.hostString("commandDomain") ?? runtime.callOptionalString("commandDomain") ?? id;
      final commands = manifest.hostArray("commands");
      if (commands != null && commands.length > 0) {
        for (entry in commands) {
          if (entry is Table(tbl)) {
            final name = (tbl.string("name") ?? "").trim();
            if (name.isEmpty()) throw Exception("Headless [[commands]] requires a non-empty name");
            final handler = (tbl.string("handler") ?? name).trim();
            if (handler.isEmpty()) throw Exception('Empty handler for command "$name"');
            parsedCommands.push(SourceExtensionCommandSpec(name, tbl.string("doc") ?? "", tbl.bool("readOnly") ?? false,
              handler));
          } else {
            throw Exception("Headless commands must be an array of tables");
          }
        }
      } else {
        parsedCommands = parseCommands(runtime.callOptionalString("commands"));
      }
      if (runtime.validateHandlers([for (command in parsedCommands) command.handler]) is Err(err)) throw Exception(err);
    } catch (error:Exception) {
      runtime.dispose();
      throw error;
    }
    instanceHost = host;
    managed = runtime;
    extensionManifest = ExtensionManifest(id, version, displayName, deps);
    domainName = domain;
    commandSpecs = parsedCommands;
  }

  public function id():String return extensionManifest.id;

  public function manifest():ExtensionManifest return extensionManifest;

  /** Attaches built-in host `ServiceMethodInfo` entries (e.g. `McpSession` domains) callable via `callService`. */
  public function setHostServices(methods:ReadonlyArray<ServiceMethodInfo>):Void {
    instanceHost.hostServices = methods;
  }

  public function commandDomains():Array<ExtensionCommandDomain> {
    if (commandSpecs.length == 0) return [];
    return [{name: domainName, build: () -> buildMethods()}];
  }

  public function sessionCommandDomains(access:ExtensionSessionAccess):Array<ExtensionCommandDomain> {
    instanceHost.session = access;
    return [];
  }

  /** Drives debounced background file watching and hot-reload publication at monotonic timestamp `now` (seconds). */
  public function update(now:Float):Bool {
    if (disposed) return false;
    return managed.update(now);
  }

  /** Requests an asynchronous background recompile of this extension. */
  public function requestRefresh():Bool return managed.requestRefresh();

  /** Whether a background compilation is currently in flight. */
  public function busy():Bool return managed.busy();

  /** Synchronously re-reads source files and live-patches or reloads the extension in place. */
  public function refresh():Result<RefreshOutcome, String> {
    if (disposed) return Err("SourceMateriaExtension has been disposed");
    return managed.plugin.refresh();
  }

  /** Invokes exported command `commandName` directly with JSON arguments `input`. */
  public function invokeCommand(commandName:String, input:JsonValue):Result<JsonValue, DispatchError> {
    for (spec in commandSpecs) {
      if (spec.name == commandName) return invokeSpec(spec, input);
    }
    return Err(InvalidArgs('Unknown extension command "$commandName"'));
  }

  /** Current compiled revision running inside this extension. */
  public function revision():Int return managed.revision();

  /** Last compile or reload diagnostic, or `null` when healthy. */
  public function lastError():Null<String> return managed.lastError();

  /** Messages logged by this extension via `materia.ExtensionHost.log(...)`. */
  public function logs():ReadonlyArray<String> return logEntries;

  /** Disposes the reloader and loaded plugin module, retiring its router token and releasing the bridge owner. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    instanceHost.session = null;
    instanceHost.hostServices = [];
    managed.dispose();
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
      final raw = managed.plugin.callString(spec.handler) ?? "";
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
      final handler = (obj.string("handler") ?? name).trim();
      if (handler.isEmpty()) throw Exception('Empty handler for command "$name"');
      specs.push(SourceExtensionCommandSpec(name, doc, readOnly, handler));
    }
    return specs;
  }
}
