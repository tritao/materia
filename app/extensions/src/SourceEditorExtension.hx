package app.extensions;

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
import app.extensions.SourceEditorExtensionHost.SourceEditorInstanceHost;
import haxeon.plugins.ManagedSourcePlugin;
import haxeon.plugins.PluginManifest;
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
import std.time.Clock;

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

private class AttachedCommandBinding {
  public final ids:Array<String>;

  public function new(public final registry:CommandRegistry, public final host:WorkbenchHost,
      initialIds:Array<String>) {
    ids = initialIds;
  }
}

private class AttachedPanelBinding {
  public final ids:Array<String>;

  public function new(public final workspace:DockWorkspaceModel, public final contents:Array<DockPanelContent>,
      public final host:WorkbenchHost, initialIds:Array<String>) {
    ids = initialIds;
  }
}

/**
 * Runtime `.hx` plugin implementing Materia's desktop `EditorExtension` contract on top of
 * `ManagedSourcePlugin` (`haxeon-plugins`).
 *
 * Inside the plugin:
 * - `import materia.EditorHost;` provides typed, token-isolated access to the active `WorkbenchHost`.
 * - `import materia.EditorUi;` provides typed builders (`EditorUi.workbench`, `EditorUi.commands`, `EditorUi.panels`,
 *   `EditorUi.panelBuilder()`) so plugins never hand-escape JSON strings.
 * - On desktop frame ticks (`onFrameUpdate`), `autoHotReload` automatically live-patches edited `.hx` sources
 *   and invalidates the editor view.
 */
class SourceEditorExtension implements EditorExtension implements Disposable {
  /** Parsed declarative plugin manifest (`plugin.toml`, `haxeon.toml [plugin]`, or standalone `.hx`). */
  public final pluginManifest:PluginManifest;

  /** Whether `onFrameUpdate` polls source timestamps and live-reloads edited `.hx` plugin files automatically. */
  public var autoHotReload:Bool = true;

  final managed:ManagedSourcePlugin;
  final instanceHost:SourceEditorInstanceHost;
  final extensionManifest:EditorExtensionManifest;
  var commandSpecs:Array<SourceEditorCommandSpec>;
  var panelSpecs:Array<SourceEditorPanelSpec>;
  final workbenchSpec:Null<SourceEditorWorkbenchSpec>;
  final contributeTarget:Null<String>;
  final attachedCommands:Array<AttachedCommandBinding> = [];
  final attachedPanels:Array<AttachedPanelBinding> = [];
  final logEntries:Array<String> = [];
  var disposed:Bool = false;

  /** Compiles and initializes a desktop `.hx` editor extension described by `manifest`. */
  public function new(manifest:PluginManifest, ?stdlibPath:String) {
    pluginManifest = manifest;
    final host = SourceEditorInstanceHost(manifest.id, logEntries);
    final runtime = ManagedSourcePlugin({
      manifest: manifest,
      dispatch: (method, payload) -> host.dispatch(method, payload),
      virtualSources: [
        {path: SourceEditorExtensionHost.SDK_PATH, content: SourceEditorExtensionHost.generateSdkSource()},
        {path: SourceEditorExtensionHost.UI_DSL_PATH, content: SourceEditorExtensionHost.UI_DSL_SOURCE}
      ],
      stdlibPath: stdlibPath,
      livePatching: true,
      includePluginRpc: true
    });
    var id = manifest.id;
    var version = manifest.version;
    var displayName = manifest.displayName;
    var deps:Array<String> = [];
    var parsedCommands:Array<SourceEditorCommandSpec> = [];
    var parsedPanels:Array<SourceEditorPanelSpec> = [];
    var parsedWorkbench:Null<SourceEditorWorkbenchSpec> = null;
    var normalizedTarget:Null<String> = null;
    try {
      id = runtime.callOptionalString("extensionId") ?? manifest.id;
      version = runtime.callOptionalString("extensionVersion") ?? manifest.version;
      displayName = runtime.callOptionalString("displayName") ?? manifest.displayName;
      deps = ManagedSourcePlugin.mergeDependencies(manifest.dependsOn, runtime.callOptionalString("dependsOn"));
      final target = runtime.callOptionalString("contributeTo");
      normalizedTarget = target != null && !target.trim().isEmpty() ? target.trim() : null;
      parsedCommands = parseCommands(runtime.callOptionalString("commands"));
      parsedPanels = parsePanels(runtime.callOptionalString("panels"));
      parsedWorkbench = parseWorkbench(runtime.callOptionalString("workbench"), id, displayName);
    } catch (error:Exception) {
      runtime.dispose();
      throw error;
    }
    instanceHost = host;
    managed = runtime;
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
    final published = managed.update(now);
    if (published) syncDescriptors();
    return published;
  }

  /** Synchronously re-reads source files and live-patches or reloads the extension in place. */
  public function refresh():Result<RefreshOutcome, String> {
    if (disposed) return Err("SourceEditorExtension has been disposed");
    final outcome = managed.plugin.refresh();
    switch outcome {
      case Ok(Patched(_)), Ok(Reloaded(_, _)):
        syncDescriptors();
      default:
    }
    return outcome;
  }

  /** Current compiled revision running inside this extension. */
  public function revision():Int return managed.revision();

  /** Last compile or reload diagnostic, or `null` when healthy. */
  public function lastError():Null<String> return managed.lastError();

  /** Messages logged by this extension via `materia.EditorHost.log(...)`. */
  public function logs():ReadonlyArray<String> return logEntries;

  /** Disposes the reloader and loaded plugin module, retiring its router token and releasing the bridge owner. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    detachAllBindings();
    instanceHost.activeHost = null;
    managed.dispose();
  }

  function buildWorkbench(spec:SourceEditorWorkbenchSpec,
      added:app.core.workbench.WorkbenchContribution.WorkbenchContributions):DeclaredWorkbench {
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
      onFrameUpdate: host -> handleFrameUpdate(host),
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
      registerCommands: (commands, host) -> registerCommandsInto(commands, host), panels:,
      onDocumentChanged: host -> callOptionalLifecycle("onDocumentChanged", host),
      onFrameUpdate: host -> handleFrameUpdate(host),
      onDispose: host -> callOptionalLifecycle("onDispose", host));
  }

  function handleFrameUpdate(host:WorkbenchHost):Void {
    if (disposed) return;
    if (autoHotReload && update(Clock.unixTime())) {
      host.log('Reloaded extension "${extensionManifest.id}" (rev ${managed.revision()})');
      host.invalidateView();
    }
    callOptionalLifecycle("onFrameUpdate", host);
  }

  function registerCommandsInto(commands:CommandRegistry, host:WorkbenchHost):Void {
    final registeredIds:Array<String> = [];
    for (spec in commandSpecs) {
      final captured = spec;
      commands.register(Command(captured.id, captured.label, () -> invokeHandler(captured.handler, host)));
      registeredIds.push(captured.id);
    }
    for (binding in attachedCommands) {
      if (binding.registry == commands) {
        binding.ids.truncate(0);
        for (id in registeredIds) binding.ids.push(id);
        return;
      }
    }
    attachedCommands.push(AttachedCommandBinding(commands, host, registeredIds));
  }

  function registerPanelsInto(workspace:DockWorkspaceModel, contents:Array<DockPanelContent>,
      host:WorkbenchHost):Void {
    final registeredIds:Array<String> = [];
    for (spec in panelSpecs) {
      final captured = spec;
      if (workspace.get(captured.id) == null)
        workspace.register(DockPanelDescriptor(captured.id, captured.title, true, true));
      contents.push(DockPanelContent.observing(captured.id, _ -> renderPanelSpec(captured, host)));
      registeredIds.push(captured.id);
    }
    for (binding in attachedPanels) {
      if (binding.workspace == workspace && binding.contents == contents) {
        binding.ids.truncate(0);
        for (id in registeredIds) binding.ids.push(id);
        return;
      }
    }
    attachedPanels.push(AttachedPanelBinding(workspace, contents, host, registeredIds));
  }

  /** Re-parses exported `commands()` and `panels()` after a live reload and syncs attached editor registries. */
  function syncDescriptors():Void {
    if (disposed) return;
    var nextCommands = commandSpecs;
    var nextPanels = panelSpecs;
    try {
      nextCommands = parseCommands(managed.callOptionalString("commands"));
      nextPanels = parsePanels(managed.callOptionalString("panels"));
    } catch (error:Exception) {
      logEntries.push('Descriptor reload skipped: ${error.message}');
      return;
    }
    commandSpecs = nextCommands;
    panelSpecs = nextPanels;

    for (binding in attachedCommands) {
      for (oldId in binding.ids) _ = binding.registry.unregister(oldId);
      binding.ids.truncate(0);
      for (spec in commandSpecs) {
        final captured = spec;
        if (binding.registry.get(captured.id) == null) {
          binding.registry.register(Command(captured.id, captured.label,
            () -> invokeHandler(captured.handler, binding.host)));
          binding.ids.push(captured.id);
        }
      }
    }

    for (binding in attachedPanels) {
      final nextIds = [for (spec in panelSpecs) spec.id];
      for (oldId in binding.ids) {
        if (!nextIds.contains(oldId)) {
          _ = binding.workspace.unregister(oldId);
          removePanelContent(binding.contents, oldId);
        }
      }
      binding.ids.truncate(0);
      for (spec in panelSpecs) {
        final captured = spec;
        if (binding.workspace.get(captured.id) == null) {
          binding.workspace.register(DockPanelDescriptor(captured.id, captured.title, true, true));
        }
        removePanelContent(binding.contents, captured.id);
        binding.contents.push(DockPanelContent.observing(captured.id, _ -> renderPanelSpec(captured, binding.host)));
        binding.ids.push(captured.id);
      }
      binding.host.invalidateView();
    }
  }

  function detachAllBindings():Void {
    for (binding in attachedCommands) {
      for (id in binding.ids) _ = binding.registry.unregister(id);
      binding.ids.truncate(0);
    }
    attachedCommands.truncate(0);
    for (binding in attachedPanels) {
      for (id in binding.ids) {
        _ = binding.workspace.unregister(id);
        removePanelContent(binding.contents, id);
      }
      binding.ids.truncate(0);
    }
    attachedPanels.truncate(0);
  }

  static function removePanelContent(contents:Array<DockPanelContent>, panelId:String):Void {
    var index = contents.length - 1;
    while (index >= 0) {
      if (contents[index].panelId == panelId) contents.splice(index, 1);
      index--;
    }
  }

  function invokeHandler(handlerName:String, host:WorkbenchHost):Void {
    if (disposed) return;
    withBoundHost(host, () -> {
      try {
        if (managed.plugin.findFunctionId(handlerName) == null) {
          host.reportFailure('Extension "${extensionManifest.id}" missing handler "$handlerName"');
          return;
        }
        final result = managed.plugin.callString(handlerName);
        if (result != null && result.startsWith("error:")) {
          host.reportFailure(result.removePrefix("error:"));
        }
      } catch (error:Exception) {
        host.reportFailure('Extension "${extensionManifest.id}" failed: ${error.message}');
      }
    });
  }

  function callOptionalLifecycle(handlerName:String, host:WorkbenchHost):Void {
    if (disposed || managed.plugin.findFunctionId(handlerName) == null) return;
    withBoundHost(host, () -> {
      try {
        _ = managed.plugin.callVoid(handlerName);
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
        if (managed.plugin.findFunctionId(spec.handler) != null) {
          raw = managed.plugin.callString(spec.handler) ?? "";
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
