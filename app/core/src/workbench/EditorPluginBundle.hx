package app.core.workbench;

import app.core.editor.ObjectKindProvider.WorkbenchObjectKinds;
import app.core.editor.ObjectKindRegistry;
import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.project.FileDocumentOpener;
import app.core.project.FileDocumentOpener.FileOpenContext;
import app.core.project.HxonDocumentOpener;
import app.core.project.HxonDocumentOpener.HxonOpenContext;
import app.core.ui.AppSettings;
import app.core.ui.LaunchContributor;
import app.core.ui.LaunchContributor.LaunchContributors;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneRenderContributors;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import haxeon.ui.settings.SettingsRegistry;

private typedef BundleData = {
  final workbenchFactories:Array<() -> Workbench>;
  final ownerWorkbenchFactories:Array<(WorkbenchDocumentOwner) -> Array<Workbench>>;
  final onWorkbenchRegistered:Null<(Workbench) -> Void>;
  final renderContributorFactories:Array<() -> SceneRenderContributor>;
  final customHxonOpeners:Array<HxonDocumentOpener>;
  final defaultHxonOpeners:Array<HxonDocumentOpener>;
  final extensionOpenersProvider:Null<() -> Array<HxonDocumentOpener>>;
  final customFileOpeners:Array<FileDocumentOpener>;
  final defaultFileOpeners:Array<FileDocumentOpener>;
  final viewportInputHandlerFactories:Array<() -> ViewportInputHandler>;
  final launchContributors:Array<LaunchContributor>;
  final settingsContributors:Array<(SettingsRegistry) -> Void>;
}

/**
 * Immutable, injectable set of extension contributions for one editor host instance.
 *
 * Every `with*()` method returns a new `EditorPluginBundle` without mutating `this`, and each
 * `create*()` method instantiates a fresh per-host/per-scene/per-viewport registry so independent
 * editors and tests never share mutable plugin state.
 */
class EditorPluginBundle {
  function new(final data:BundleData) {}

  /** Return an immutable bundle containing no plugins. */
  public static function empty():EditorPluginBundle
    return EditorPluginBundle({
      workbenchFactories: [],
      ownerWorkbenchFactories: [],
      onWorkbenchRegistered: null,
      renderContributorFactories: [],
      customHxonOpeners: [],
      defaultHxonOpeners: [],
      extensionOpenersProvider: null,
      customFileOpeners: [],
      defaultFileOpeners: [],
      viewportInputHandlerFactories: [],
      launchContributors: [],
      settingsContributors: []
    });

  /** Return a copy with an additional standard workbench factory appended. */
  public function withWorkbench(escaping factory:() -> Workbench):EditorPluginBundle
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories.concat([factory]),
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });

  /** Return a copy with an additional document-owner workbench factory appended. */
  public function withOwnerWorkbenches(escaping factory:(WorkbenchDocumentOwner) -> Array<Workbench>):EditorPluginBundle
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories.concat([factory]),
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });

  /** Return a copy with the listener invoked when a document-local workbench is registered. */
  public function withWorkbenchRegistrationListener(escaping listener:Null<(Workbench) -> Void>):EditorPluginBundle
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: listener,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });

  /** Return a copy with an additional per-scene render contributor factory appended. */
  public function withRenderContributor(escaping factory:() -> SceneRenderContributor):EditorPluginBundle
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories.concat([factory]),
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });

  /**
   * Return a copy with a custom HXON document opener appended ahead of extension and default
   * openers (preserving registration order among custom openers).
   */
  public function withHxonOpener(opener:HxonDocumentOpener):EditorPluginBundle {
    if (opener.id() == "") throw Exception("HXON document opener id must be non-empty");
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners.concat([opener]),
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });
  }

  /** Return a copy with a default HXON document opener appended (idempotent by `id()`). */
  public function withDefaultHxonOpener(opener:HxonDocumentOpener):EditorPluginBundle {
    final key = opener.id();
    if (key == "") throw Exception("HXON document opener id must be non-empty");
    if (data.defaultHxonOpeners.exists(existing -> existing.id() == key)) return this;
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners.concat([opener]),
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });
  }

  /** Return a copy with the provider contributing extension-catalog document-kind openers. */
  public function withExtensionOpenersProvider(escaping provider:Null<() -> Array<HxonDocumentOpener>>):EditorPluginBundle
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: provider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });

  /**
   * Return a copy with a custom file document opener appended ahead of default openers
   * (preserving registration order among custom openers).
   */
  public function withFileOpener(opener:FileDocumentOpener):EditorPluginBundle {
    if (opener.id() == "") throw Exception("File document opener id must be non-empty");
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners.concat([opener]),
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });
  }

  /** Return a copy with a default file document opener appended (idempotent by `id()`). */
  public function withDefaultFileOpener(opener:FileDocumentOpener):EditorPluginBundle {
    final key = opener.id();
    if (key == "") throw Exception("File document opener id must be non-empty");
    if (data.defaultFileOpeners.exists(existing -> existing.id() == key)) return this;
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners.concat([opener]),
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });
  }

  /** Return a copy with an additional per-viewport input handler factory appended. */
  public function withViewportInputHandler(escaping factory:() -> ViewportInputHandler):EditorPluginBundle
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories.concat([factory]),
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors
    });

  /** Return a copy with an additional launch contributor appended. */
  public function withLaunchContributor(contributor:LaunchContributor):EditorPluginBundle
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors.concat([contributor]),
      settingsContributors: data.settingsContributors
    });

  /** Return a copy with an additional settings contributor appended. */
  public function withSettingsContributor(escaping contributor:(SettingsRegistry) -> Void):EditorPluginBundle
    return EditorPluginBundle({
      workbenchFactories: data.workbenchFactories,
      ownerWorkbenchFactories: data.ownerWorkbenchFactories,
      onWorkbenchRegistered: data.onWorkbenchRegistered,
      renderContributorFactories: data.renderContributorFactories,
      customHxonOpeners: data.customHxonOpeners,
      defaultHxonOpeners: data.defaultHxonOpeners,
      extensionOpenersProvider: data.extensionOpenersProvider,
      customFileOpeners: data.customFileOpeners,
      defaultFileOpeners: data.defaultFileOpeners,
      viewportInputHandlerFactories: data.viewportInputHandlerFactories,
      launchContributors: data.launchContributors,
      settingsContributors: data.settingsContributors.concat([contributor])
    });

  /** Create a fresh `WorkbenchRegistry` populated by this bundle's workbench factories. */
  public function createWorkbenches():WorkbenchRegistry {
    final registry = WorkbenchRegistry();
    for (factory in data.workbenchFactories) registry.register(factory());
    return registry;
  }

  /**
   * Create a fresh `ObjectKindRegistry` seeded with the editor primitive plus the object kinds
   * contributed by `workbenches` (or by a freshly created standard workbench registry when omitted).
   */
  public function createObjectKinds(?workbenches:WorkbenchRegistry):ObjectKindRegistry {
    final registry = ObjectKindRegistry();
    registry.contribute(WorkbenchObjectKinds.collect(workbenches ?? createWorkbenches()));
    return registry;
  }

  /** Instantiate document-local workbenches for `owner` from this bundle's owner factories. */
  public function createWorkbenchesFor(owner:WorkbenchDocumentOwner):Array<Workbench> {
    final result:Array<Workbench> = [];
    for (factory in data.ownerWorkbenchFactories) {
      for (bench in factory(owner)) result.push(bench);
    }
    return result;
  }

  /** Notify this bundle's registration listener when a document-local workbench is registered. */
  public function notifyWorkbenchRegistered(bench:Workbench):Void {
    final listener = data.onWorkbenchRegistered;
    if (listener != null) listener(bench);
  }

  /** Create a fresh per-scene `SceneRenderContributors` registry from this bundle's factories. */
  public function createRenderContributors():SceneRenderContributors {
    final registry = SceneRenderContributors();
    for (factory in data.renderContributorFactories) registry.register(factory());
    return registry;
  }

  /** Create a fresh per-viewport `ViewportInputHandlers` registry from this bundle's factories. */
  public function createViewportInputHandlers():ViewportInputHandlers {
    final registry = ViewportInputHandlers();
    for (factory in data.viewportInputHandlerFactories) registry.register(factory());
    return registry;
  }

  /** Create a fresh `LaunchContributors` registry from this bundle's launch contributors. */
  public function createLaunchContributors():LaunchContributors {
    final registry = LaunchContributors();
    for (contributor in data.launchContributors) registry.register(contributor);
    return registry;
  }

  /** Register all plugin-contributed settings into `registry` in registration order. */
  public function defineSettings(registry:SettingsRegistry):Void {
    for (contributor in data.settingsContributors) contributor(registry);
  }

  /** Create a fresh `SettingsRegistry` seeded with `AppSettings` plus this bundle's settings contributors. */
  public function createSettingsRegistry():SettingsRegistry {
    final registry = AppSettings.registry();
    defineSettings(registry);
    return registry;
  }

  /**
   * Priority-ordered HXON document openers for this bundle:
   * custom openers -> extension document-kind openers -> default openers (deduplicated by id).
   */
  public function hxonOpeners():Array<HxonDocumentOpener> {
    final out:Array<HxonDocumentOpener> = [];
    final seen = Map<String, Bool>();
    function add(opener:HxonDocumentOpener):Void {
      final key = opener.id();
      if (seen.exists(key)) return;
      seen.set(key, true);
      out.push(opener);
    }
    for (opener in data.customHxonOpeners) add(opener);
    final provider = data.extensionOpenersProvider;
    if (provider != null) {
      for (opener in provider()) add(opener);
    }
    for (opener in data.defaultHxonOpeners) add(opener);
    return out;
  }

  /** Open `context` using the first matching opener in this bundle. */
  public function openHxon(context:HxonOpenContext):Void {
    for (opener in hxonOpeners()) {
      if (opener.matches(context)) {
        opener.open(context);
        return;
      }
    }
    throw Exception("Unsupported design document " + context.rootKind);
  }

  /**
   * Priority-ordered file document openers for this bundle:
   * custom openers -> default openers (deduplicated by id).
   */
  public function fileOpeners():Array<FileDocumentOpener> {
    final out:Array<FileDocumentOpener> = [];
    final seen = Map<String, Bool>();
    function add(opener:FileDocumentOpener):Void {
      final key = opener.id();
      if (seen.exists(key)) return;
      seen.set(key, true);
      out.push(opener);
    }
    for (opener in data.customFileOpeners) add(opener);
    for (opener in data.defaultFileOpeners) add(opener);
    return out;
  }

  /** Whether any file opener in this bundle accepts the file name `path`. */
  public function matchesFile(path:String):Bool return fileOpeners().exists(opener -> opener.matches(path));

  /** Open `context` using the first matching file opener in this bundle. */
  public function openFile(context:FileOpenContext):Void {
    for (opener in fileOpeners()) {
      if (opener.matches(context.absolute)) {
        opener.open(context);
        return;
      }
    }
    throw Exception("Unsupported document file " + context.absolute);
  }
}
