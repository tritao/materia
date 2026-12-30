package app.extensions;

import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchDescriptor;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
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
import haxeon.ui.widgets.controls.Toggle;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Divider;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import std.Disposable;
import std.Exception;
import std.collections.ReadonlyArray;
import std.fs.Path;

/**
 * Owns the desktop editor's runtime `.hx` extensions (from explicit `--extensions=PATH` flags and auto-discovered
 * `<configDir>/Materia/extensions`), exposing a built-in **Extensions** dock panel and command palette actions
 * (`extensions.reload-all`, `extensions.toggle-auto-reload`, `extensions.show-diagnostics`).
 */
class SourceEditorExtensionManager implements EditorExtension implements Disposable {
  /** Extension ID for the built-in runtime extensions manager workbench. */
  public static inline final EXTENSION_ID = "app.runtime-extensions-manager";

  /** Dock panel ID for the built-in Extensions manager panel. */
  public static inline final PANEL_ID = "extensions-manager";

  /** Command ID that synchronously reloads every loaded runtime `.hx` extension. */
  public static inline final CMD_RELOAD_ALL = "extensions.reload-all";

  /** Command ID that toggles automatic frame-loop hot-reloading for loaded runtime extensions. */
  public static inline final CMD_TOGGLE_AUTO_RELOAD = "extensions.toggle-auto-reload";

  /** Command ID that prints all startup and live compile/reload diagnostics to the editor console. */
  public static inline final CMD_SHOW_DIAGNOSTICS = "extensions.show-diagnostics";

  /** Loaded desktop `.hx` extensions managed by this instance. */
  public final extensions:Array<SourceEditorExtension>;

  /** User extensions directory inspected on interactive desktop launches, or `null` when unavailable. */
  public final userDirectory:Null<Path>;

  /** Non-fatal startup diagnostics captured while auto-discovering the user extensions directory. */
  public final startupDiagnostics:Array<String>;

  /** Whether automatic file-watch hot-reload is currently enabled for managed extensions. */
  public var autoHotReload:Bool = true;

  var disposed:Bool = false;

  /** Creates a manager owning `extensions` with optional `userDirectory` and `startupDiagnostics`. */
  public function new(extensions:Array<SourceEditorExtension>, ?userDirectory:Path,
      ?startupDiagnostics:Array<String>) {
    this.extensions = extensions;
    this.userDirectory = userDirectory;
    this.startupDiagnostics = startupDiagnostics ?? [];
  }

  /**
   * Loads explicit `--extensions` paths (failing fast on error) and optionally auto-discovers
   * `userDirectoryOverride ?? defaultUserDirectory()` (isolating per-extension errors into diagnostics).
   */
  public static function open(explicitPaths:ReadonlyArray<Path>, ?existingBundle:EditorPluginBundle,
      includeUserDirectory:Bool = true, ?userDirectoryOverride:Path, ?stdlibPath:String):SourceEditorExtensionManager {
    final loaded:Array<SourceEditorExtension> = [];
    if (explicitPaths.length > 0) {
      switch SourceEditorExtensionLoader.loadPaths(explicitPaths, stdlibPath, existingBundle) {
        case Ok(batch):
          for (ext in batch) loaded.push(ext);
        case Err(err):
          throw Exception('Failed to load --extensions: $err');
      }
    }
    final resolvedUserDir = userDirectoryOverride ?? SourceEditorExtensionLoader.defaultUserDirectory();
    final diagnostics:Array<String> = [];
    if (includeUserDirectory) {
      final alreadyIds = [for (ext in loaded) ext.manifest().id];
      final userResult = SourceEditorExtensionLoader.loadUserDirectory(resolvedUserDir, stdlibPath, existingBundle,
        alreadyIds);
      for (ext in userResult.extensions) loaded.push(ext);
      for (diag in userResult.diagnostics) diagnostics.push(diag);
    }
    return SourceEditorExtensionManager(loaded, resolvedUserDir, diagnostics);
  }

  /** Composes this manager (panel + commands) and all loaded runtime `.hx` extensions into `bundle`. */
  public function applyTo(bundle:EditorPluginBundle):EditorPluginBundle {
    var next = bundle.withExtension(this);
    if (extensions.length > 0) next = SourceEditorExtensionLoader.applyTo(next, extensions);
    return next;
  }

  public function manifest():EditorExtensionManifest {
    return EditorExtensionManifest(EXTENSION_ID, "1.0.0", "Extensions", []);
  }

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle {
    final descriptor = WorkbenchDescriptor("extensions", "Extensions", WorkbenchDomain.All,
      "Manage and reload runtime .hx desktop extensions.", true,
      [CMD_RELOAD_ALL, CMD_TOGGLE_AUTO_RELOAD, CMD_SHOW_DIAGNOSTICS]);
    final panelDescriptor = DockPanelDescriptor(PANEL_ID, "Extensions", true, true);
    final placements = Map<String, PanelDockPlacement>();
    placements.set(PANEL_ID,
      PanelDockPlacement(defaultRegion: DockRegion.Right, menuCommandName: PANEL_ID, menuOrder: 200));
    return bundle.withExtensibleWorkbench("extensions", added -> DeclaredWorkbench(descriptor,
      (commands, host) -> registerCommands(commands, host), {
        contributed: added,
        panels: [panelDescriptor],
        placements: placements,
        registerPanels: (workspace, contents, host) -> registerPanel(workspace, contents, host)
      }));
  }

  /** Returns all startup load diagnostics plus any current live compile/reload errors. */
  public function diagnostics():Array<String> {
    final out:Array<String> = startupDiagnostics.copy();
    for (ext in extensions) {
      final err = ext.lastError();
      if (err != null && !err.trim().isEmpty()) {
        out.push('${ext.manifest().id}: $err');
      }
    }
    return out;
  }

  /** Synchronously refreshes every loaded runtime extension, returning the number that patched or reloaded. */
  public function reloadAll(host:WorkbenchHost):Int {
    if (disposed) return 0;
    var reloadedCount = 0;
    var failure:Null<String> = null;
    for (ext in extensions) {
      switch ext.refresh() {
        case Ok(Patched(rev)):
          reloadedCount++;
          host.log('Patched extension "${ext.manifest().id}" (rev $rev)');
        case Ok(Reloaded(rev, _)):
          reloadedCount++;
          host.log('Reloaded extension "${ext.manifest().id}" (rev $rev)');
        case Ok(Unchanged):
        case Err(err):
          failure = '${ext.manifest().id}: $err';
          host.log('Extension reload failed: $failure');
      }
    }
    if (failure != null) {
      host.reportFailure('Extension reload failed: $failure');
    } else if (reloadedCount > 0) {
      host.clearFailure();
    } else {
      host.log('Extensions: all ${extensions.length} loaded extension(s) are up to date');
    }
    host.invalidateView();
    return reloadedCount;
  }

  /** Synchronously refreshes one loaded extension by `extensionId`. */
  public function reloadOne(extensionId:String, host:WorkbenchHost):Bool {
    if (disposed) return false;
    for (ext in extensions) {
      if (ext.manifest().id != extensionId) continue;
      switch ext.refresh() {
        case Ok(Patched(rev)):
          host.log('Patched extension "$extensionId" (rev $rev)');
          host.clearFailure();
          host.invalidateView();
          return true;
        case Ok(Reloaded(rev, _)):
          host.log('Reloaded extension "$extensionId" (rev $rev)');
          host.clearFailure();
          host.invalidateView();
          return true;
        case Ok(Unchanged):
          host.log('Extension "$extensionId" is unchanged');
          host.invalidateView();
          return false;
        case Err(err):
          host.reportFailure('Failed to reload "$extensionId": $err');
          host.invalidateView();
          return false;
      }
    }
    return false;
  }

  /** Updates automatic frame-loop hot-reloading across all managed extensions. */
  public function setAutoHotReload(enabled:Bool):Void {
    autoHotReload = enabled;
    for (ext in extensions) ext.autoHotReload = enabled;
  }

  /** Logs every active startup and live extension diagnostic to `host`. */
  public function reportDiagnostics(host:WorkbenchHost):Void {
    final all = diagnostics();
    if (all.length == 0) {
      host.log("Extensions: no diagnostics");
      host.clearFailure();
      return;
    }
    for (entry in all) host.log('Extension diagnostic: $entry');
    host.reportFailure(all[all.length - 1]);
  }

  /** Builds the interactive **Extensions** management dock panel `View`. */
  public function buildPanelView(host:WorkbenchHost):View {
    final children:Array<Keyed> = [];
    final dirLabel = userDirectory == null ? "(unavailable)" : userDirectory.toString();
    children.push(Keyed("header", Text('Loaded Extensions: ${extensions.length}')));
    children.push(Keyed("user-dir", Text('User folder: $dirLabel')));
    children.push(Keyed("actions", Row([Keyed("reload-all", Button("Reload All", onClick: () -> {
      _ = reloadAll(host);
    }, enabled: extensions.length > 0)),
      Keyed("auto-reload", Toggle("Auto Hot-Reload", autoHotReload, onChange: next -> {
      setAutoHotReload(next);
      host.log('Extensions: auto hot-reload ${next ? "enabled" : "disabled"}');
      host.invalidateView();
    }))], LayoutStyle {childGap = 8.0})));
    children.push(Keyed("sep-list", Divider()));

    if (extensions.length == 0) {
      children.push(Keyed("empty-hint",
        Text("Place plugin.toml + .hx extensions in the user folder above, or pass --extensions=PATH.")));
    } else {
      for (index => ext in extensions) {
        final captured = ext;
        final meta = captured.manifest();
        final title = meta.displayName.isEmpty() ? meta.id : meta.displayName;
        final err = captured.lastError();
        final caps = captured.pluginManifest.capabilities;
        final capsSuffix = caps.length > 0 ? ' · caps: ${caps.join(", ")}' : "";
        final statusText = err == null ? 'v${meta.version} · rev ${captured.revision()}$capsSuffix' : 'Error: $err';
        children.push(Keyed('ext-$index', Column([Keyed("row", Row([Keyed("name", Text('$title (${meta.id})')),
          Keyed("reload", Button("Reload", onClick: () -> {
            _ = reloadOne(meta.id, host);
          }))], LayoutStyle {childGap = 8.0})),
            Keyed("status", Text(statusText))], LayoutStyle {childGap = 2.0})));
      }
    }

    final allDiagnostics = diagnostics();
    if (allDiagnostics.length > 0) {
      children.push(Keyed("sep-diag", Divider()));
      children.push(Keyed("diag-hdr", Text('Diagnostics (${allDiagnostics.length}):')));
      for (index => entry in allDiagnostics) {
        children.push(Keyed('diag-$index', Text(entry)));
      }
    }

    return Column(children, LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 6.0,
      padding = Insets(8.0, 8.0, 8.0, 8.0)
    });
  }

  /** Disposes every owned `SourceEditorExtension`. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    for (ext in extensions) ext.dispose();
  }

  function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void {
    commands.register(Command(CMD_RELOAD_ALL, "Extensions: Reload All", () -> {
      _ = reloadAll(host);
    }));
    commands.register(Command(CMD_TOGGLE_AUTO_RELOAD, "Extensions: Toggle Auto Hot-Reload", () -> {
      setAutoHotReload(!autoHotReload);
      host.log('Extensions: auto hot-reload ${autoHotReload ? "enabled" : "disabled"}');
      host.invalidateView();
    }));
    commands.register(Command(CMD_SHOW_DIAGNOSTICS, "Extensions: Show Diagnostics", () -> {
      reportDiagnostics(host);
    }));
  }

  function registerPanel(workspace:DockWorkspaceModel, contents:Array<DockPanelContent>, host:WorkbenchHost):Void {
    if (workspace.get(PANEL_ID) == null) {
      workspace.register(DockPanelDescriptor(PANEL_ID, "Extensions", true, true));
    }
    contents.push(DockPanelContent.observing(PANEL_ID, _ -> buildPanelView(host)));
  }
}
