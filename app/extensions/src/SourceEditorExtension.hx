package app.extensions;

import app.extensions.SourceEditorExtensionHost.SourceEditorInstanceHost;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchPanel;
import app.core.workbench.WorkbenchDescriptor;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.plugins.LivePluginReloader;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.SourcePlugin;
import haxeon.plugins.SourcePlugin.RefreshOutcome;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import std.Disposable;
import std.Exception;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonValue;

/** Declarative command exposed by a runtime `.hx` editor extension. */
struct SourceEditorCommandSpec {
  public final id:String;
  public final label:String;
  public final handler:String;
}

/** Declarative dock panel exposed by a runtime `.hx` editor extension. */
struct SourceEditorPanelSpec {
  public final id:String;
  public final title:String;
  public final handler:String;
  public final defaultRegion:Null<DockRegion>;
  public final menuOrder:Int;
}

/** Declarative workbench descriptor exposed by a runtime `.hx` editor extension. */
struct SourceEditorWorkbenchSpec {
  public final id:String;
  public final title:String;
  public final domain:WorkbenchDomain;
  public final description:String;
  public final defaultEnabled:Bool;
}

/**
 * Runtime `.hx` plugin implementing Materia's desktop `EditorExtension` contract on top of
 * `haxeon-plugins` (`SourcePlugin` + `LivePluginReloader` + token-strict `PluginHostRouter`).
 *
 * Plugins may either:
 * - contribute commands, dock panels, and lifecycle hooks to an existing extensible workbench by exporting
 *   `contributeTo():String` (e.g. `"cad"`, `"assembly"`, `"simulation"`), or
 * - declare their own workbench by exporting `workbench():String` (JSON descriptor) alongside `commands()` / `panels()`.
 *
 * Inside the plugin, `import materia.EditorHost;` provides typed, token-isolated access to the active `WorkbenchHost`.
 */
class SourceEditorExtension implements EditorExtension implements Disposable {
  /** Parsed declarative plugin manifest (`plugin.toml`, `haxeon.toml [plugin]`, or standalone `.hx`). */
  public final pluginManifest:PluginManifest;

  final plugin:SourcePlugin;
  final reloader:LivePluginReloader;
  final instanceHost:SourceEditorInstanceHost;
  final hostToken:String;
  final extensionManifest:EditorExtensionManifest;
  final commandSpecs:Array<SourceEditorCommandSpec>;
  final panelSpecs:Array<SourceEditorPanelSpec>;
  final workbenchSpec:Null<SourceEditorWorkbenchSpec>;
  final contributeTarget:Null<String>;
  final logEntries:Array<String> = [];
  var disposed:Bool = false;

  /** Compiles and initializes a desktop `.hx` editor extension described by `manifest`. */
  public function new(manifest:PluginManifest, ?stdlibPath:String) {
    pluginManifest = manifest;
    SourceEditorExtensionHost.acquire();
    var token = "";
    var loaded:Null<SourcePlugin> = null;
    final host = SourceEditorInstanceHost(manifest.id, logEntries);
    var id = manifest.id;
    var version = manifest.version;
    var displayName = manifest.displayName;
    var deps:Array<String> = [];
    var parsedCommands:Array<SourceEditorCommandSpec> = [];
    var parsedPanels:Array<SourceEditorPanelSpec> = [];
    var parsedWorkbench:Null<SourceEditorWorkbenchSpec> = null;
    var normalizedTarget:Null<String> = null;
    try {
      token = SourceEditorExtensionHost.register(host);
      final compiled = SourcePlugin.fromManifest(manifest, [
        {path: SourceEditorExtensionHost.SDK_PATH, content: SourceEditorExtensionHost.generateSdkSource()}
      ], null, stdlibPath, true, true, token);
      loaded = compiled;
      id = callOptionalString(compiled, "extensionId") ?? manifest.id;
      version = callOptionalString(compiled, "extensionVersion") ?? manifest.version;
      displayName = callOptionalString(compiled, "displayName") ?? manifest.displayName;
      deps = resolveDependencies(manifest.dependsOn, callOptionalString(compiled, "dependsOn"));
      final target = callOptionalString(compiled, "contributeTo");
      normalizedTarget = target != null && !target.trim().isEmpty() ? target.trim() : null;
      parsedCommands = parseCommands(callOptionalString(compiled, "commands"));
      parsedPanels = parsePanels(callOptionalString(compiled, "panels"));
      parsedWorkbench = parseWorkbench(callOptionalString(compiled, "workbench"), id, displayName);
    } catch (error:Exception) {
      loaded?.dispose();
      if (!token.isEmpty()) SourceEditorExtensionHost.unregister(token);
      SourceEditorExtensionHost.release();
      throw error;
    }
    final ready = loaded ?? throw Exception('Failed to initialize extension "${manifest.id}"');
    instanceHost = host;
    hostToken = token;
    plugin = ready;
    reloader = LivePluginReloader(ready);
    extensionManifest = EditorExtensionManifest(id, version, displayName, deps);
    commandSpecs = parsedCommands;
    panelSpecs = parsedPanels;
    contributeTarget = normalizedTarget;
    workbenchSpec = parsedWorkbench;
  }

  public function manifest():EditorExtensionManifest return extensionManifest;

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle {
    final target = contributeTarget;
    if (target != null) {
      return bundle.withWorkbenchContribution(target, () -> buildContribution());
    }
    final wb = workbenchSpec;
    if (wb != null) {
      return bundle.withExtensibleWorkbench(wb.id, added -> buildWorkbench(wb, added));
    }
    if (commandSpecs.length > 0 || panelSpecs.length > 0) {
      final fallbackTitle = extensionManifest.displayName.isEmpty()
        ? extensionManifest.id : extensionManifest.displayName;
      final fallback = SourceEditorWorkbenchSpec(extensionManifest.id, fallbackTitle, WorkbenchDomain.All,
        'Runtime extension "${extensionManifest.id}"', true);
      return bundle.withExtensibleWorkbench(fallback.id, added -> buildWorkbench(fallback, added));
    }
    return bundle;
  }

  /** Executes a plugin-declared command by `commandId` with `host` bound to this extension's isolated token. */
  public function executeCommand(commandId:String, host:WorkbenchHost):Bool {
    if (disposed) return false;
    for (spec in commandSpecs) {
      if (spec.id == commandId) {
        invokeHandler(spec.handler, host);
        return true;
      }
    }
    return false;
  }

  /** Evaluates a plugin-declared panel handler and returns its rendered UI `View`. */
  public function buildPanelView(panelId:String, host:WorkbenchHost):View {
    for (spec in panelSpecs) {
      if (spec.id == panelId) return renderPanelSpec(spec, host);
    }
    return Text('Unknown extension panel "$panelId"');
  }

  /** Drives debounced background file watching and hot-reload publication at monotonic timestamp `now` (seconds). */
  public function update(now:Float):Bool {
    if (disposed) return false;
    return reloader.update(now);
  }

  /** Synchronously re-reads source files and live-patches or reloads the extension in place. */
  public function refresh():Result<RefreshOutcome, String> {
    if (disposed) return Err("SourceEditorExtension has been disposed");
    return plugin.refresh();
  }

  /** Current compiled revision running inside this extension. */
  public function revision():Int return plugin.revision;

  /** Last compile or reload diagnostic, or `null` when healthy. */
  public function lastError():Null<String> return plugin.lastError;

  /** Messages logged by this extension via `materia.EditorHost.log(...)`. */
  public function logs():ReadonlyArray<String> return logEntries;

  /** Disposes the reloader and loaded plugin module, retiring its router token and releasing the bridge owner. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    instanceHost.activeHost = null;
    SourceEditorExtensionHost.unregister(hostToken);
    reloader.dispose();
    plugin.dispose();
    SourceEditorExtensionHost.release();
  }

  function buildWorkbench(spec:SourceEditorWorkbenchSpec,
      added:WorkbenchContributions):DeclaredWorkbench {
    final descriptor = WorkbenchDescriptor(spec.id, spec.title, spec.domain, spec.description, spec.defaultEnabled,
      [for (cmd in commandSpecs) cmd.id]);
    final panelDescriptors = [for (panel in panelSpecs) DockPanelDescriptor(panel.id, panel.title, true, true)];
    final placements = Map<String, PanelDockPlacement>();
    for (panel in panelSpecs) {
      placements.set(panel.id, PanelDockPlacement(defaultRegion: panel.defaultRegion, menuCommandName: panel.id,
        menuOrder: panel.menuOrder));
    }
    return DeclaredWorkbench(descriptor, (commands, host) -> registerCommandsInto(commands, host), {
      contributed: added,
      panels: panelDescriptors,
      placements: placements,
      registerPanels: (workspace, contents, host) -> registerPanelsInto(workspace, contents, host),
      onDocumentChanged: host -> callOptionalLifecycle("onDocumentChanged", host),
      onFrameUpdate: host -> callOptionalLifecycle("onFrameUpdate", host),
      onDispose: host -> callOptionalLifecycle("onDispose", host)
    });
  }

  function buildContribution():WorkbenchContribution {
    final panels:Array<WorkbenchPanel> = [];
    for (spec in panelSpecs) {
      final captured = spec;
      final placement = PanelDockPlacement(defaultRegion: captured.defaultRegion, menuCommandName: captured.id,
        menuOrder: captured.menuOrder);
      panels.push(WorkbenchPanel(DockPanelDescriptor(captured.id, captured.title, true, true),
        host -> DockPanelContent.observing(captured.id, _ -> renderPanelSpec(captured, host)), placement));
    }
    return WorkbenchContribution(commandIds: [for (cmd in commandSpecs) cmd.id],
      registerCommands: (commands, host) -> registerCommandsInto(commands, host),
      panels:,
      onDocumentChanged: host -> callOptionalLifecycle("onDocumentChanged", host),
      onFrameUpdate: host -> callOptionalLifecycle("onFrameUpdate", host),
      onDispose: host -> callOptionalLifecycle("onDispose", host));
  }

  function registerCommandsInto(commands:CommandRegistry, host:WorkbenchHost):Void {
    for (spec in commandSpecs) {
      final captured = spec;
      commands.register(Command(captured.id, captured.label, () -> invokeHandler(captured.handler, host)));
    }
  }

  function registerPanelsInto(workspace:DockWorkspaceModel, contents:Array<DockPanelContent>,
      host:WorkbenchHost):Void {
    for (spec in panelSpecs) {
      final captured = spec;
      if (workspace.get(captured.id) == null)
        workspace.register(DockPanelDescriptor(captured.id, captured.title, true, true));
      contents.push(DockPanelContent.observing(captured.id, _ -> renderPanelSpec(captured, host)));
    }
  }

  function invokeHandler(handlerName:String, host:WorkbenchHost):Void {
    if (disposed) return;
    withBoundHost(host, () -> {
      try {
        if (plugin.findFunctionId(handlerName) == null) {
          host.reportFailure('Extension "${extensionManifest.id}" missing handler "$handlerName"');
          return;
        }
        final result = plugin.callString(handlerName);
        if (result != null && result.startsWith("error:")) {
          host.reportFailure(result.removePrefix("error:"));
        }
      } catch (error:Exception) {
        host.reportFailure('Extension "${extensionManifest.id}" failed: ${error.message}');
      }
    });
  }

  function callOptionalLifecycle(handlerName:String, host:WorkbenchHost):Void {
    if (disposed || plugin.findFunctionId(handlerName) == null) return;
    withBoundHost(host, () -> {
      try {
        _ = plugin.callVoid(handlerName);
      } catch (error:Exception) {
        host.log('Extension "${extensionManifest.id}" $handlerName error: ${error.message}');
      }
    });
  }

  function renderPanelSpec(spec:SourceEditorPanelSpec, host:WorkbenchHost):View {
    if (disposed) return Text("Extension disposed");
    var raw = "";
    withBoundHost(host, () -> {
      try {
        if (plugin.findFunctionId(spec.handler) != null) {
          raw = plugin.callString(spec.handler) ?? "";
        }
      } catch (error:Exception) {
        raw = 'Error: ${error.message}';
      }
    });
    return buildViewFromPayload(spec.id, raw, host);
  }

  function buildViewFromPayload(panelId:String, raw:String, host:WorkbenchHost):View {
    final trimmed = raw.trim();
    if (trimmed.isEmpty()) return Text("");
    final parsed = switch Json.parse(trimmed) {
      case Ok(value): value;
      case Err(_): return Text(raw);
    };
    final items:Array<JsonValue> = switch parsed {
      case List(values): values;
      case Object(obj):
        obj.array("items") ?? [parsed];
      default:
        return Text(raw);
    };
    final children:Array<Keyed> = [];
    for (index => item in items) {
      final obj = item.asObject();
      if (obj == null) {
        final txt = item.asText();
        if (txt != null) children.push(Keyed('$panelId-line-$index', Text(txt)));
        continue;
      }
      final kind = (obj.string("type") ?? "text").trim().toLowerCase();
      switch kind {
        case "row":
          final label = obj.string("label") ?? "";
          final value = obj.string("value") ?? "";
          children.push(Keyed('$panelId-row-$index', Row([
            Keyed("label", Text('$label: ')),
            Keyed("value", Text(value))
          ], LayoutStyle {childGap = 6.0})));
        case "button":
          final label = obj.string("label") ?? "Run";
          final commandId = obj.string("command");
          final handler = obj.string("handler");
          children.push(Keyed('$panelId-btn-$index', Button(label, onClick: () -> {
            if (commandId != null && !commandId.isEmpty()) {
              _ = host.commands.execute(commandId);
            } else if (handler != null && !handler.isEmpty()) {
              invokeHandler(handler, host);
            }
          })));
        default:
          children.push(Keyed('$panelId-text-$index', Text(obj.string("text") ?? "")));
      }
    }
    return Column(children, LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 6.0,
      padding = Insets(8.0, 8.0, 8.0, 8.0)
    });
  }

  function withBoundHost(host:WorkbenchHost, action:() -> Void):Void {
    final prev = instanceHost.activeHost;
    instanceHost.activeHost = host;
    defer instanceHost.activeHost = prev;
    action();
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

  static function parseCommands(raw:Null<String>):Array<SourceEditorCommandSpec> {
    if (raw == null || raw.trim().isEmpty()) return [];
    final parsed = switch Json.parse(raw) {
      case Ok(value): value;
      case Err(error): throw Exception('Invalid editor extension commands JSON: $error');
    };
    final items:Array<JsonValue> = switch parsed {
      case List(values): values;
      default: throw Exception("Editor extension commands() must return a JSON array");
    };
    final specs:Array<SourceEditorCommandSpec> = [];
    for (item in items) {
      final obj = item.asObject();
      if (obj == null) continue;
      final id = obj.string("id") ?? obj.string("name") ?? "";
      if (id.trim().isEmpty()) continue;
      final label = obj.string("label") ?? id;
      final handler = obj.string("handler") ?? id;
      specs.push(SourceEditorCommandSpec(id, label, handler));
    }
    return specs;
  }

  static function parsePanels(raw:Null<String>):Array<SourceEditorPanelSpec> {
    if (raw == null || raw.trim().isEmpty()) return [];
    final parsed = switch Json.parse(raw) {
      case Ok(value): value;
      case Err(error): throw Exception('Invalid editor extension panels JSON: $error');
    };
    final items:Array<JsonValue> = switch parsed {
      case List(values): values;
      default: throw Exception("Editor extension panels() must return a JSON array");
    };
    final specs:Array<SourceEditorPanelSpec> = [];
    for (item in items) {
      final obj = item.asObject();
      if (obj == null) continue;
      final id = obj.string("id") ?? "";
      if (id.trim().isEmpty()) continue;
      final title = obj.string("title") ?? id;
      final handler = obj.string("handler") ?? "renderPanel";
      final region:Null<DockRegion> = switch (obj.string("region") ?? "").trim().toLowerCase() {
        case "left": DockRegion.Left;
        case "right": DockRegion.Right;
        case "bottom": DockRegion.Bottom;
        default: null;
      };
      final menuOrder = obj.int("menuOrder") ?? 100;
      specs.push(SourceEditorPanelSpec(id, title, handler, region, menuOrder));
    }
    return specs;
  }

  static function parseWorkbench(raw:Null<String>, fallbackId:String,
      fallbackDisplayName:String):Null<SourceEditorWorkbenchSpec> {
    if (raw == null || raw.trim().isEmpty()) return null;
    final parsed = switch Json.parse(raw) {
      case Ok(value): value;
      case Err(error): throw Exception('Invalid editor extension workbench JSON: $error');
    };
    final obj = parsed.asObject();
    if (obj == null) throw Exception("Editor extension workbench() must return a JSON object");
    final id = (obj.string("id") ?? fallbackId).trim();
    if (id.isEmpty()) throw Exception("Editor extension workbench requires a non-empty id");
    final defaultTitle = fallbackDisplayName.isEmpty() ? id : fallbackDisplayName;
    final title = obj.string("title") ?? defaultTitle;
    final domain = parseDomain(obj.string("domain") ?? "all");
    final description = obj.string("description") ?? "";
    final defaultEnabled = obj.bool("defaultEnabled") ?? true;
    return SourceEditorWorkbenchSpec(id, title, domain, description, defaultEnabled);
  }

  static function parseDomain(value:String):WorkbenchDomain {
    return switch value.trim().toLowerCase() {
      case "cad": WorkbenchDomain.Cad;
      case "sketch": WorkbenchDomain.Sketch;
      case "assembly": WorkbenchDomain.Assembly;
      case "machining": WorkbenchDomain.Machining;
      case "architecture": WorkbenchDomain.Architecture;
      case "simulation": WorkbenchDomain.Simulation;
      case "", "all": WorkbenchDomain.All;
      default: WorkbenchDomain.custom(value.trim());
    };
  }
}
