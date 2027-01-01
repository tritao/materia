package app.extensions;

import app.core.ui.EditorStyles;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchPanel;
import app.core.workbench.WorkbenchDescriptor;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import app.extensions.SourceEditorExtensionHost.SourceEditorInstanceHost;
import app.extensions.SourceEditorUiSchema.SourceEditorCommandSpec;
import app.extensions.SourceEditorUiSchema.SourceEditorPanelSpec;
import app.extensions.SourceEditorUiSchema.SourceEditorWorkbenchSpec;
import haxeon.plugins.ManagedSourcePlugin;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.PluginUiSchema;
import haxeon.plugins.SourcePlugin.RefreshOutcome;
import haxeon.plugins.SourcePlugin.VirtualSource;
import haxeon.ui.PluginUiHydrator;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import std.Disposable;
import std.Exception;
import std.Observable;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch.ServiceMethodInfo;
import std.time.Clock;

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
 * Declarative metadata (`id`, `version`, `displayName`, `dependsOn`, `[workbench]`, `[[commands]]`,
 * `[[panels]]`, `contributeTo`) is declared strictly in `plugin.toml` (or `haxeon.toml [plugin]`).
 * Inside the plugin, `import materia.EditorHost;` provides typed, token-isolated access to the active
 * `WorkbenchHost` and `SceneSurface`, and `haxeon.ui` widgets are hydrated via `PluginUiHydrator`.
 */
class SourceEditorExtension implements EditorExtension implements Observable implements Disposable {
  /** Parsed declarative plugin manifest (`plugin.toml`, `haxeon.toml [plugin]`, or standalone `.hx`). */
  @:unobservable public final pluginManifest:PluginManifest;

  /** Whether `onFrameUpdate` polls source timestamps and live-reloads edited `.hx` plugin files automatically. */
  @:unobservable public var autoHotReload:Bool = true;

  /** Whether this extension is currently enabled (commands, panels, and lifecycle hooks active). */
  public private(set) var enabled:Bool = true;

  var panelRevision:Int = 0;

  @:unobservable final managed:ManagedSourcePlugin;
  @:unobservable final instanceHost:SourceEditorInstanceHost;
  @:unobservable final extensionManifest:EditorExtensionManifest;
  @:unobservable final commandSpecs:Array<SourceEditorCommandSpec>;
  @:unobservable final panelSpecs:Array<SourceEditorPanelSpec>;
  @:unobservable final workbenchSpec:Null<SourceEditorWorkbenchSpec>;
  @:unobservable final contributeTarget:Null<String>;
  @:unobservable final attachedCommands:Array<AttachedCommandBinding> = [];
  @:unobservable final attachedPanels:Array<AttachedPanelBinding> = [];
  @:unobservable final logEntries:Array<String> = [];
  @:unobservable var disposed:Bool = false;

  /** Compiles and initializes a desktop `.hx` editor extension described by `manifest`. */
  public function new(manifest:PluginManifest, ?stdlibPath:String,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>) {
    pluginManifest = manifest;
    final host = SourceEditorInstanceHost(manifest.id, logEntries, manifest.capabilities);
    final virtualSources:Array<VirtualSource> = [
      {path: SourceEditorExtensionHost.SDK_PATH, content: SourceEditorExtensionHost.generateSdkSource()},
      {
        path: SourceEditorExtensionHost.COMMON_SDK_PATH,
        content: SourceEditorExtensionHost.generateCommonSdkSource()
      }
    ];
    if (domainServices != null && domainServices.length > 0) {
      for (file in SourceEditorExtensionHost.generateDomainSdkFiles(domainServices)) {
        virtualSources.push(file);
      }
    }
    final runtime = try {
      ManagedSourcePlugin({
        manifest: manifest,
        dispatch: (method, payload) -> host.dispatch(method, payload),
        virtualSources: virtualSources,
        stdlibPath: stdlibPath,
        livePatching: true,
        includePluginRpc: true,
        includePluginUi: true
      });
    } catch (error:Exception) {
      host.dispose();
      throw error;
    }
    final resolvedCommands = SourceEditorUiSchema.readCommandsFromManifest(manifest);
    final resolvedPanels = SourceEditorUiSchema.readPanelsFromManifest(manifest);
    final normalizedTarget = SourceEditorUiSchema.readContributeTargetFromManifest(manifest);
    final resolvedWorkbench = SourceEditorUiSchema.readWorkbenchFromManifest(manifest, manifest.id,
      manifest.displayName);
    try {
      final declaredHandlers = collectDeclaredHandlers(resolvedCommands, resolvedPanels);
      if (runtime.validateHandlers(declaredHandlers) is Err(missingErr)) throw Exception(missingErr);
    } catch (error:Exception) {
      runtime.dispose();
      host.dispose();
      throw error;
    }
    instanceHost = host;
    managed = runtime;
    instanceHost.hasHandler = name -> !disposed && managed.plugin.findFunctionId(name) != null;
    instanceHost.invokePickCallback = (handlerName, boundHost) -> {
      if (disposed || !enabled) return;
      invokeHandler(handlerName, boundHost);
      panelRevision++;
      boundHost.invalidateView();
    };
    extensionManifest = EditorExtensionManifest(manifest.id, manifest.version, manifest.displayName,
      manifest.dependsOn.copy());
    commandSpecs = resolvedCommands;
    panelSpecs = resolvedPanels;
    contributeTarget = normalizedTarget;
    workbenchSpec = resolvedWorkbench;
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
    if (disposed || !enabled) return false;
    for (spec in commandSpecs) {
      if (spec.id == commandId) {
        invokeHandler(spec.handler, host);
        return true;
      }
    }
    return false;
  }

  /** Enables or disables this extension live, attaching or detaching its commands and dock panels. */
  public function setEnabled(next:Bool):Void {
    if (disposed || enabled == next) return;
    enabled = next;
    if (!enabled) {
      _ = instanceHost.cancelOwnedPointPick();
      instanceHost.overlayLayer.clear();
      for (binding in attachedCommands) {
        for (id in binding.ids) _ = binding.registry.unregister(id);
        binding.ids.truncate(0);
      }
      for (binding in attachedPanels) {
        for (id in binding.ids) {
          _ = binding.workspace.unregister(id);
          removePanelContent(binding.contents, id);
        }
        binding.ids.truncate(0);
        binding.host.invalidateView();
      }
    } else {
      syncAttachedRegistries();
    }
  }

  /** Dynamically attaches this extension's commands and panels into a live host (used after user-folder rescan). */
  public function attachLive(commands:Null<CommandRegistry>, workspace:Null<DockWorkspaceModel>,
      contents:Null<Array<DockPanelContent>>, host:WorkbenchHost):Void {
    if (disposed) return;
    if (commands != null) registerCommandsInto(commands, host);
    if (workspace != null && contents != null) registerPanelsInto(workspace, contents, host);
    host.invalidateView();
  }

  /** Evaluates a plugin-declared panel handler and returns its rendered UI `View`. */
  public function buildPanelView(panelId:String, host:WorkbenchHost):View {
    for (spec in panelSpecs) {
      if (spec.id == panelId) return renderPanelSpec(spec, host);
    }
    return Text('Unknown extension panel "$panelId"');
  }

  /** Evaluates a plugin-declared panel handler and returns its dock-ready `View` (wrapping non-`ScrollView` roots). */
  public function buildDockPanelView(panelId:String, host:WorkbenchHost):View {
    for (spec in panelSpecs) {
      if (spec.id == panelId) return renderPanelContent(spec, host);
    }
    return Text('Unknown extension panel "$panelId"');
  }

  /** Dispatches an interactive `haxeon.ui.PluginUi` callback (`actionId`, `valueJson`) with `host` bound. */
  public function dispatchUiAction(actionId:String, valueJson:String, host:WorkbenchHost):Bool {
    if (disposed) return false;
    var dispatched = false;
    withBoundHost(host, () -> {
      try {
        dispatched = managed.dispatchUiAction(actionId, valueJson);
        if (dispatched) {
          panelRevision++;
          host.invalidateView();
        }
      } catch (error:Exception) {
        host.reportFailure('Extension "${extensionManifest.id}" UI action failed: ${error.message}');
      }
    });
    return dispatched;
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

  /** Declarative 3D viewport overlay layer contributed by this extension. */
  public function viewportOverlayLayer():ExtensionViewportOverlayLayer return instanceHost.overlayLayer;

  /** Runs frame-loop auto-hot-reload polling and the optional `onFrameUpdate()` plugin hook when enabled. */
  public function notifyFrameUpdate(host:WorkbenchHost):Void {
    if (disposed || !enabled) return;
    if (autoHotReload && update(Clock.unixTime())) {
      host.log('Reloaded extension "${extensionManifest.id}" (rev ${managed.revision()})');
      host.invalidateView();
    }
    callOptionalLifecycle("onFrameUpdate", host);
  }

  /** Invokes the optional `onDocumentChanged()` plugin hook when enabled. */
  public function notifyDocumentChanged(host:WorkbenchHost):Void {
    if (disposed || !enabled) return;
    callOptionalLifecycle("onDocumentChanged", host);
  }

  /** Invokes the optional `onDispose()` plugin hook before host shutdown. */
  public function notifyDispose(host:WorkbenchHost):Void {
    if (disposed) return;
    callOptionalLifecycle("onDispose", host);
  }

  /** Disposes the reloader and loaded plugin module, retiring its router token and releasing the bridge owner. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    detachAllBindings();
    instanceHost.dispose();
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
      placements.set(panel.id,
        PanelDockPlacement(defaultRegion: panel.defaultRegion, showNeighbours: neighboursForRegion(panel.defaultRegion),
        menuCommandName: panel.id, menuOrder: panel.menuOrder));
    }
    return DeclaredWorkbench(descriptor, (commands, host) -> registerCommandsInto(commands, host), {
      contributed: added,
      panels: panelDescriptors,
      placements: placements,
      registerPanels: (workspace, contents, host) -> registerPanelsInto(workspace, contents, host),
      viewportOverlays: _ -> [instanceHost.overlayLayer],
      onDocumentChanged: host -> notifyDocumentChanged(host),
      onFrameUpdate: host -> notifyFrameUpdate(host),
      onDispose: host -> notifyDispose(host)
    });
  }

  function buildContribution():WorkbenchContribution {
    final panels:Array<WorkbenchPanel> = [];
    for (spec in panelSpecs) {
      final captured = spec;
      final placement = PanelDockPlacement(defaultRegion: captured.defaultRegion,
        showNeighbours: neighboursForRegion(captured.defaultRegion), menuCommandName: captured.id,
        menuOrder: captured.menuOrder);
      panels.push(WorkbenchPanel(DockPanelDescriptor(captured.id, captured.title, true, true),
        host -> panelContent(captured, host), placement));
    }
    return WorkbenchContribution(commandIds: [for (cmd in commandSpecs) cmd.id],
      registerCommands: (commands, host) -> registerCommandsInto(commands, host), panels:,
      viewportOverlays: _ -> [instanceHost.overlayLayer],
      onDocumentChanged: host -> notifyDocumentChanged(host),
      onFrameUpdate: host -> notifyFrameUpdate(host),
      onDispose: host -> notifyDispose(host));
  }

  function registerCommandsInto(commands:CommandRegistry, host:WorkbenchHost):Void {
    final registeredIds:Array<String> = [];
    if (enabled) {
      for (spec in commandSpecs) {
        final captured = spec;
        if (commands.get(captured.id) == null) {
          commands.register(Command(captured.id, captured.label, () -> invokeHandler(captured.handler, host)));
          registeredIds.push(captured.id);
        }
      }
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
    if (enabled) {
      for (spec in panelSpecs) {
        final captured = spec;
        if (workspace.get(captured.id) == null)
          workspace.register(DockPanelDescriptor(captured.id, captured.title, true, true));
        removePanelContent(contents, captured.id);
        contents.push(panelContent(captured, host));
        registeredIds.push(captured.id);
      }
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

  /** Validates manifest-declared handlers after a live reload and refreshes attached panels. */
  function syncDescriptors():Void {
    if (disposed) return;
    final declaredHandlers = collectDeclaredHandlers(commandSpecs, panelSpecs);
    if (managed.validateHandlers(declaredHandlers) is Err(missingErr)) {
      logEntries.push('Reload handler check failed: $missingErr');
    }
    panelRevision++;
    if (enabled) {
      for (binding in attachedPanels) binding.host.invalidateView();
    }
  }

  static function collectDeclaredHandlers(commands:Array<SourceEditorCommandSpec>,
      panels:Array<SourceEditorPanelSpec>):Array<String> {
    final declaredHandlers:Array<String> = [];
    for (cmd in commands) declaredHandlers.push(cmd.handler);
    for (panel in panels) declaredHandlers.push(panel.handler);
    return declaredHandlers;
  }

  function syncAttachedRegistries():Void {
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
        binding.contents.push(panelContent(captured, binding.host));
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

  function panelContent(spec:SourceEditorPanelSpec, host:WorkbenchHost):DockPanelContent {
    return DockPanelContent.observing(spec.id, _ -> {
      // Subscribe the dock panel's TrackedScope to plugin UI actions, reloads, and host selection changes.
      final _rev = panelRevision;
      final _sel = host.selectedTreeKey();
      return renderPanelContent(spec, host);
    });
  }

  static function neighboursForRegion(region:Null<app.core.workbench.WorkbenchContribution.DockRegion>):Array<String> {
    return switch region {
      case Left: ["hierarchy"];
      case Bottom: ["console"];
      case Right, null: ["inspector"];
    };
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
    return renderPanelView(spec, host, false);
  }

  function renderPanelContent(spec:SourceEditorPanelSpec, host:WorkbenchHost):View {
    return renderPanelView(spec, host, true);
  }

  function renderPanelView(spec:SourceEditorPanelSpec, host:WorkbenchHost, wrapInScroll:Bool):View {
    if (disposed) return wrapDockPanel(Text("Extension disposed"), spec.title, wrapInScroll);
    var raw = "";
    var failure:Null<String> = null;
    withBoundHost(host, () -> {
      try {
        if (managed.plugin.findFunctionId(spec.handler) != null) {
          raw = managed.plugin.callString(spec.handler) ?? "";
        }
      } catch (error:Exception) {
        failure = error.message;
      }
    });
    if (failure != null) return wrapDockPanel(Text('Panel "${spec.id}" failed: $failure'), spec.title, wrapInScroll);
    final trimmed = raw.trim();
    if (trimmed.isEmpty()) return wrapDockPanel(Text(""), spec.title, wrapInScroll);
    if (!trimmed.startsWith("{")) return wrapDockPanel(Text(raw), spec.title, wrapInScroll);
    return switch PluginUiSchema.decode(raw) {
      case Ok(node):
        final hydrated = PluginUiHydrator.hydrate(node, (actionId, valueJson) -> {
          _ = dispatchUiAction(actionId, valueJson, host);
        }, commandId -> {
          _ = host.commands.execute(commandId);
        });
        final alreadyScroll = hydrated is ScrollView;
        alreadyScroll ? hydrated : wrapDockPanel(hydrated, spec.title, wrapInScroll);
      case Err(error):
        wrapDockPanel(Text('Invalid panel "${spec.id}": $error'), spec.title, wrapInScroll);
    };
  }

  static function wrapDockPanel(view:View, title:String, wrapInScroll:Bool):View {
    return wrapInScroll ? ScrollView(view, EditorStyles.fillStyle(), ScrollAxis.Vertical, label: title) : view;
  }

  function withBoundHost(host:WorkbenchHost, action:() -> Void):Void {
    final prev = instanceHost.activeHost;
    instanceHost.activeHost = host;
    defer instanceHost.activeHost = prev;
    defer instanceHost.cancelPendingSceneEditBatch();
    action();
  }
}
