package app.extensions;

import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.EditorStyles;
import app.core.ui.PerspectiveCamera;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchDescriptor;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.plugins.SourcePlugin.RefreshOutcome;
import haxeon.ui.Canvas;
import haxeon.ui.CornerRadii;
import haxeon.ui.FontCollection;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Toggle;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Divider;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import std.Disposable;
import std.Exception;
import std.Observable;
import std.collections.ReadonlyArray;
import std.fs.Files;
import std.fs.Path;
import std.json.JsonValue;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

private class LiveExtensionOverlayGroup implements ViewportOverlayLayer {
  public function new(final liveExtensions:Array<SourceEditorExtension>) {}

  public function key():String {
    if (liveExtensions.length == 0) return "ext-live-overlays:0";
    final parts:Array<String> = ['ext-live-overlays:${liveExtensions.length}'];
    for (ext in liveExtensions) {
      if (ext.enabled) parts.push(ext.viewportOverlayLayer().key());
    }
    return parts.join("|");
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    for (ext in liveExtensions) {
      if (ext.enabled) ext.viewportOverlayLayer().paint(canvas, fonts, camera, width, height);
    }
  }
}

/**
 * Owns the desktop editor's runtime `.hx` extensions (from explicit `--extensions=PATH` flags and auto-discovered
 * `<configDir>/Materia/extensions`), exposing a built-in **Extensions** dock panel, persisted per-extension
 * enable/disable state (`settings.json`), live user-folder rescanning, and command palette actions.
 */
class SourceEditorExtensionManager implements EditorExtension implements Observable implements Disposable {
  /** Extension ID for the built-in runtime extensions manager workbench. */
  public static inline final EXTENSION_ID = "app.runtime-extensions-manager";

  /** Dock panel ID for the built-in Extensions manager panel. */
  public static inline final PANEL_ID = "extensions-manager";

  /** Persistent `SettingsStore` state key storing disabled runtime extension IDs. */
  public static inline final DISABLED_STATE_KEY = "extensions.disabled";

  /** Command ID that synchronously reloads every enabled runtime `.hx` extension. */
  public static inline final CMD_RELOAD_ALL = "extensions.reload-all";

  /** Command ID that toggles automatic frame-loop hot-reloading for loaded runtime extensions. */
  public static inline final CMD_TOGGLE_AUTO_RELOAD = "extensions.toggle-auto-reload";

  /** Command ID that prints all startup and live compile/reload diagnostics to the editor console. */
  public static inline final CMD_SHOW_DIAGNOSTICS = "extensions.show-diagnostics";

  /** Command ID that scans the user extensions folder for newly added extensions without restarting. */
  public static inline final CMD_RESCAN = "extensions.rescan";

  /** Command ID that creates (if missing) and opens the user extensions folder in the OS file manager. */
  public static inline final CMD_OPEN_FOLDER = "extensions.open-folder";

  /** Loaded desktop `.hx` extensions managed by this instance. */
  public final extensions:Array<SourceEditorExtension>;

  /** User extensions directory inspected on interactive desktop launches, or `null` when unavailable. */
  public final userDirectory:Null<Path>;

  /** Non-fatal startup or rescan diagnostics captured while discovering the user extensions directory. */
  public final startupDiagnostics:Array<String>;

  /** Whether automatic file-watch hot-reload is currently enabled for managed extensions. */
  public var autoHotReload:Bool = true;

  var panelRevision:Int = 0;

  @:unobservable final baselineExtensionIds:Array<String>;
  @:unobservable final stdlibPath:Null<String>;
  @:unobservable final startupDomainServices:Null<ReadonlyArray<ServiceMethodInfo>>;
  @:unobservable final liveAddedExtensions:Array<SourceEditorExtension> = [];
  @:unobservable final liveOverlayLayer:LiveExtensionOverlayGroup;
  @:unobservable final disabledIds:Array<String> = [];
  @:unobservable var disabledStateLoaded:Bool = false;
  @:unobservable var attachedCommands:Null<CommandRegistry> = null;
  @:unobservable var attachedWorkspace:Null<DockWorkspaceModel> = null;
  @:unobservable var attachedContents:Null<Array<DockPanelContent>> = null;
  @:unobservable var disposed:Bool = false;

  /** Creates a manager owning `extensions` with optional `userDirectory`, `startupDiagnostics`, and baseline IDs. */
  public function new(extensions:Array<SourceEditorExtension>, ?userDirectory:Path,
      ?startupDiagnostics:Array<String>, ?baselineExtensionIds:Array<String>, ?stdlibPath:String,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>) {
    this.extensions = extensions;
    this.userDirectory = userDirectory;
    this.startupDiagnostics = startupDiagnostics ?? [];
    this.baselineExtensionIds = baselineExtensionIds == null ? [] : baselineExtensionIds.copy();
    this.stdlibPath = stdlibPath;
    this.startupDomainServices = domainServices;
    liveOverlayLayer = LiveExtensionOverlayGroup(liveAddedExtensions);
  }

  /**
   * Loads explicit `--extensions` paths (failing fast on error) and optionally auto-discovers
   * `userDirectoryOverride ?? defaultUserDirectory()` (isolating per-extension errors into diagnostics).
   */
  public static function open(explicitPaths:ReadonlyArray<Path>, ?existingBundle:EditorPluginBundle,
      includeUserDirectory:Bool = true, ?userDirectoryOverride:Path, ?stdlibPath:String,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>):SourceEditorExtensionManager {
    final resolvedDomainServices:Null<ReadonlyArray<ServiceMethodInfo>> = domainServices
      ?? existingBundle?.collectDomainServiceSchemas();
    final loaded:Array<SourceEditorExtension> = [];
    if (explicitPaths.length > 0) {
      switch SourceEditorExtensionLoader.loadPaths(explicitPaths, stdlibPath, existingBundle, resolvedDomainServices) {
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
        alreadyIds, resolvedDomainServices);
      for (ext in userResult.extensions) loaded.push(ext);
      for (diag in userResult.diagnostics) diagnostics.push(diag);
    }
    final baselineIds:Array<String> = existingBundle == null
      ? [] : [for (ext in existingBundle.extensions()) ext.id];
    return SourceEditorExtensionManager(loaded, resolvedUserDir, diagnostics, baselineIds, stdlibPath,
      resolvedDomainServices);
  }

  /** Composes this manager (panel + commands) and all loaded runtime `.hx` extensions into `bundle`. */
  public function applyTo(bundle:EditorPluginBundle):EditorPluginBundle {
    for (ext in bundle.extensions()) {
      if (!baselineExtensionIds.contains(ext.id)) baselineExtensionIds.push(ext.id);
    }
    if (!baselineExtensionIds.contains(EXTENSION_ID)) baselineExtensionIds.push(EXTENSION_ID);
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
      [CMD_RELOAD_ALL, CMD_RESCAN, CMD_OPEN_FOLDER, CMD_TOGGLE_AUTO_RELOAD, CMD_SHOW_DIAGNOSTICS]);
    final panelDescriptor = DockPanelDescriptor(PANEL_ID, "Extensions", true, true);
    final placements = Map<String, PanelDockPlacement>();
    placements.set(PANEL_ID,
      PanelDockPlacement(defaultRegion: DockRegion.Right, defaultOrder: 200, showNeighbours: ["inspector"],
      menuCommandName: PANEL_ID, menuOrder: 200));
    return bundle.withExtensibleWorkbench("extensions", added -> DeclaredWorkbench(descriptor,
      (commands, host) -> registerCommands(commands, host), {
        contributed: added,
        panels: [panelDescriptor],
        placements: placements,
        registerPanels: (workspace, contents, host) -> registerPanel(workspace, contents, host),
        viewportOverlays: _ -> [liveOverlayLayer],
        onDocumentChanged: host -> notifyLiveDocumentChanged(host),
        onFrameUpdate: host -> notifyLiveFrameUpdate(host),
        onDispose: host -> notifyLiveDispose(host)
      }));
  }

  /** Returns all startup/rescan load diagnostics plus any current live compile/reload errors. */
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

  /** Returns whether extension `extensionId` is currently enabled. */
  public function isExtensionEnabled(extensionId:String):Bool {
    for (ext in extensions) {
      if (ext.manifest().id == extensionId) return ext.enabled;
    }
    return !disabledIds.contains(extensionId);
  }

  /** Enables or disables one extension live and persists the disabled ID list into `host.preferences.store`. */
  public function setExtensionEnabled(extensionId:String, enabled:Bool, host:WorkbenchHost):Bool {
    if (disposed) return false;
    syncDisabledStateFromHost(host);
    var found:Null<SourceEditorExtension> = null;
    for (ext in extensions) {
      if (ext.manifest().id == extensionId) {
        found = ext;
        break;
      }
    }
    if (found == null) return false;
    found.setEnabled(enabled);
    if (enabled) {
      _ = disabledIds.remove(extensionId);
    } else if (!disabledIds.contains(extensionId)) {
      disabledIds.push(extensionId);
    }
    persistDisabledState(host);
    host.log('Extension "$extensionId" ${enabled ? "enabled" : "disabled"}');
    panelRevision++;
    host.invalidateView();
    return true;
  }

  /**
   * Scans `userDirectory` for newly added `"editor"` extensions, loads and attaches them live without restarting,
   * and refreshes `startupDiagnostics`. Returns the number of newly loaded extensions.
   */
  public function rescanUserDirectory(host:WorkbenchHost):Int {
    if (disposed) return 0;
    syncDisabledStateFromHost(host);
    final dir = userDirectory;
    if (dir == null) {
      host.log("Extensions: no user extensions folder configured");
      return 0;
    }
    final alreadyIds = baselineExtensionIds.copy();
    for (ext in extensions) {
      final id = ext.manifest().id;
      if (!alreadyIds.contains(id)) alreadyIds.push(id);
    }
    final liveDomainServices = host.extensions.get(HostServices.DOMAIN_SERVICES)?.methods() ?? startupDomainServices;
    final result = SourceEditorExtensionLoader.loadUserDirectory(dir, stdlibPath, null, alreadyIds,
      liveDomainServices);
    startupDiagnostics.truncate(0);
    for (diag in result.diagnostics) startupDiagnostics.push(diag);
    var addedCount = 0;
    for (ext in result.extensions) {
      ext.autoHotReload = autoHotReload;
      if (disabledIds.contains(ext.manifest().id)) ext.setEnabled(false);
      extensions.push(ext);
      liveAddedExtensions.push(ext);
      ext.attachLive(attachedCommands ?? host.commands, attachedWorkspace, attachedContents, host);
      addedCount++;
      host.log('Loaded new extension "${ext.manifest().id}"');
    }
    if (addedCount == 0 && result.diagnostics.length == 0) {
      host.log("Extensions: no new extensions found in user folder");
    } else if (result.diagnostics.length > 0) {
      host.reportFailure(result.diagnostics[result.diagnostics.length - 1]);
    }
    panelRevision++;
    host.invalidateView();
    return addedCount;
  }

  /** Ensures `userDirectory` exists on disk and opens it via `host.openExternalUrl`. */
  public function openUserDirectory(host:WorkbenchHost):Bool {
    final dir = userDirectory;
    if (dir == null) {
      host.reportFailure("No user extensions folder is configured on this host");
      return false;
    }
    ensureDirectoryTree(dir);
    final target = dir.toString();
    final opened = host.openExternalUrl(target);
    host.log('Extensions folder: $target');
    return opened;
  }

  /** Synchronously refreshes every enabled runtime extension, returning the number that patched or reloaded. */
  public function reloadAll(host:WorkbenchHost):Int {
    if (disposed) return 0;
    var reloadedCount = 0;
    var failure:Null<String> = null;
    for (ext in extensions) {
      if (!ext.enabled) continue;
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
    panelRevision++;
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
          panelRevision++;
          host.invalidateView();
          return true;
        case Ok(Reloaded(rev, _)):
          host.log('Reloaded extension "$extensionId" (rev $rev)');
          host.clearFailure();
          panelRevision++;
          host.invalidateView();
          return true;
        case Ok(Unchanged):
          host.log('Extension "$extensionId" is unchanged');
          panelRevision++;
          host.invalidateView();
          return false;
        case Err(err):
          host.reportFailure('Failed to reload "$extensionId": $err');
          panelRevision++;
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
    panelRevision++;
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
  public function buildPanelView(host:WorkbenchHost, ?tokens:ThemeTokens):View {
    // Subscribe `DockPanelContent.observing` scopes to reloads, rescans, and enable/disable toggles.
    final _revision = panelRevision;
    final autoEnabled = autoHotReload;
    syncDisabledStateFromHost(host);
    final wrapParagraph = TextStyleOverride.paragraph(TextWrap.WordCharacter);
    final secondaryParagraph = TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)), wrapParagraph);
    final wrapTextStyle = LayoutStyle {width = LayoutAxis.grow()};
    final children:Array<Keyed> = [];
    final dirLabel = userDirectory == null ? "(unavailable)" : userDirectory.toString();

    if (tokens != null) {
      children.push(Keyed("section", EditorStyles.sectionHeading("EXTENSIONS", tokens)));
    }
    children.push(Keyed("header",
      Text('Loaded Extensions: ${extensions.length}', wrapTextStyle, tokens?.textPrimary, wrapParagraph)));
    children.push(Keyed("user-dir",
      Text('User folder: $dirLabel', wrapTextStyle, tokens?.textSecondary, secondaryParagraph)));

    final actionsStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 6.0,
      rowGap = 6.0,
      childAlignY = LayoutAlignmentY.Center,
      wrapMode = LayoutWrapMode.Wrap
    };
    children.push(Keyed("actions-primary", Row([Keyed("reload-all", Button("Reload All", onClick: () -> {
      _ = reloadAll(host);
    }, enabled: extensions.length > 0)),
      Keyed("rescan", Button("Rescan Folder", onClick: () -> {
      _ = rescanUserDirectory(host);
    }, enabled: userDirectory != null)),
      Keyed("open-folder", Button("Open Folder", onClick: () -> {
      _ = openUserDirectory(host);
    }, enabled: userDirectory != null))], actionsStyle)));
    children.push(Keyed("auto-reload", Toggle("Auto Hot-Reload", autoEnabled, onChange: next -> {
      setAutoHotReload(next);
      host.log('Extensions: auto hot-reload ${next ? "enabled" : "disabled"}');
      host.invalidateView();
    })));
    children.push(Keyed("sep-list", Divider()));

    if (extensions.length == 0) {
      children.push(Keyed("empty-hint",
        Text("Place plugin.toml + .hx extensions in the user folder above, then click Rescan Folder.", wrapTextStyle,
        tokens?.textSecondary, secondaryParagraph)));
    } else {
      for (index => ext in extensions) {
        final captured = ext;
        final meta = captured.manifest();
        final title = meta.displayName.isEmpty() ? meta.id : meta.displayName;
        final err = captured.lastError();
        final caps = captured.pluginManifest.capabilities;
        final capsSuffix = caps.length > 0 ? ' · caps: ${caps.join(", ")}' : "";
        final stateLabel = captured.enabled ? "" : " (disabled)";
        final statusText = err == null
          ? 'v${meta.version} · rev ${captured.revision()}$capsSuffix$stateLabel' : 'Error: $err';
        final cardStyle = LayoutStyle {
          width = LayoutAxis.grow(),
          childGap = 6.0,
          padding = Insets(8.0, 6.0, 8.0, 6.0)
        };
        if (tokens != null) {
          cardStyle.background = tokens.surfaceSunken;
          cardStyle.radius = CornerRadii.all(4.0);
        }
        final cardChildren:Array<Keyed> = [
          Keyed("title", Text(title, wrapTextStyle, tokens?.textPrimary, wrapParagraph))
        ];
        if (meta.id != title) {
          cardChildren.push(Keyed("id", Text(meta.id, wrapTextStyle, tokens?.textSecondary, secondaryParagraph)));
        }
        final controlRowStyle = LayoutStyle {
          width = LayoutAxis.grow(),
          childGap = 8.0,
          rowGap = 4.0,
          childAlignY = LayoutAlignmentY.Center,
          wrapMode = LayoutWrapMode.Wrap
        };
        cardChildren.push(Keyed("row",
          Row([Keyed("toggle", Toggle(captured.enabled ? "Enabled" : "Disabled", captured.enabled, onChange: next -> {
            _ = setExtensionEnabled(meta.id, next, host);
          }, accessibilityLabel: 'Enable $title')),
            Keyed("reload", Button("Reload", onClick: () -> {
          _ = reloadOne(meta.id, host);
        }, enabled: captured.enabled, accessibilityLabel: 'Reload $title'))], controlRowStyle)));
        cardChildren.push(Keyed("status", Text(statusText, wrapTextStyle, tokens?.textSecondary, secondaryParagraph)));
        children.push(Keyed('ext-$index', Column(cardChildren, cardStyle)));
      }
    }

    final allDiagnostics = diagnostics();
    if (allDiagnostics.length > 0) {
      children.push(Keyed("sep-diag", Divider()));
      children.push(Keyed("diag-hdr",
        tokens != null ? EditorStyles.sectionHeading('DIAGNOSTICS (${allDiagnostics.length})', tokens)
        : Text('Diagnostics (${allDiagnostics.length}):', wrapTextStyle, null, wrapParagraph)));
      for (index => entry in allDiagnostics) {
        final diagCardStyle = LayoutStyle {
          width = LayoutAxis.grow(),
          padding = Insets(8.0, 6.0, 8.0, 6.0)
        };
        if (tokens != null) {
          diagCardStyle.background = tokens.surfaceSunken;
          diagCardStyle.radius = CornerRadii.all(4.0);
        }
        children.push(Keyed('diag-$index',
          Column([Keyed("text", Text(entry, wrapTextStyle, tokens?.textPrimary, secondaryParagraph))], diagCardStyle)));
      }
    }

    return Column(children, LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(),
      childGap = 8.0,
      padding = Insets(10.0, 10.0, 10.0, 10.0)
    });
  }

  /** Disposes every owned `SourceEditorExtension`. */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    liveAddedExtensions.truncate(0);
    for (ext in extensions) ext.dispose();
  }

  function notifyLiveFrameUpdate(host:WorkbenchHost):Void {
    if (disposed) return;
    for (ext in liveAddedExtensions) ext.notifyFrameUpdate(host);
  }

  function notifyLiveDocumentChanged(host:WorkbenchHost):Void {
    if (disposed) return;
    for (ext in liveAddedExtensions) ext.notifyDocumentChanged(host);
  }

  function notifyLiveDispose(host:WorkbenchHost):Void {
    if (disposed) return;
    for (ext in liveAddedExtensions) ext.notifyDispose(host);
  }

  function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void {
    attachedCommands = commands;
    syncDisabledStateFromHost(host);
    commands.register(Command(CMD_RELOAD_ALL, "Extensions: Reload All", () -> {
      _ = reloadAll(host);
    }));
    commands.register(Command(CMD_RESCAN, "Extensions: Rescan User Folder", () -> {
      _ = rescanUserDirectory(host);
    }));
    commands.register(Command(CMD_OPEN_FOLDER, "Extensions: Open User Folder", () -> {
      _ = openUserDirectory(host);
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
    attachedWorkspace = workspace;
    attachedContents = contents;
    syncDisabledStateFromHost(host);
    if (workspace.get(PANEL_ID) == null) {
      workspace.register(DockPanelDescriptor(PANEL_ID, "Extensions", true, true));
    }
    contents.push(DockPanelContent.observing(PANEL_ID,
      context -> ScrollView(buildPanelView(host, context.theme.tokens), EditorStyles.fillStyle(), ScrollAxis.Vertical,
      label: "Extensions manager")));
  }

  function syncDisabledStateFromHost(host:WorkbenchHost):Void {
    if (disabledStateLoaded) return;
    disabledStateLoaded = true;
    final stored = host.preferences.store.getState(DISABLED_STATE_KEY);
    final items = stored?.asList();
    if (items == null) return;
    for (item in items) {
      final id = item.asText();
      if (id != null && !id.trim().isEmpty() && !disabledIds.contains(id.trim())) {
        disabledIds.push(id.trim());
      }
    }
    for (ext in extensions) {
      if (disabledIds.contains(ext.manifest().id)) ext.setEnabled(false);
    }
  }

  function persistDisabledState(host:WorkbenchHost):Void {
    host.preferences.store.setState(DISABLED_STATE_KEY,
      JsonValue.List([for (id in disabledIds) JsonValue.Text(id)]));
  }

  static function ensureDirectoryTree(dir:Path):Void {
    if (Files.metadata(dir) is Ok(_)) return;
    final parent = dir.parent();
    if (parent != null && parent.toString() != dir.toString()) ensureDirectoryTree(parent);
    _ = Files.createDirectory(dir);
  }
}
