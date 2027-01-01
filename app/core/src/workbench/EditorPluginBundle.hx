package app.core.workbench;

import app.core.editor.ObjectKindProvider.WorkbenchObjectKinds;
import app.core.editor.ObjectKindRegistry;
import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.project.DocumentSessionSurface;
import app.core.project.FileDocumentOpener;
import app.core.project.FileDocumentOpener.FileOpenContext;
import app.core.project.HxonDocumentOpener;
import app.core.project.HxonDocumentOpener.HxonOpenContext;
import app.core.ui.AppSettings;
import app.core.ui.LaunchContributor;
import app.core.ui.LaunchContributor.LaunchContributors;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneRenderContributors;
import app.core.ui.SceneSurface;
import app.core.workbench.DocumentLifecycleContributor;
import app.core.workbench.DocumentLifecycleContributor.DocumentLifecycleContributors;
import app.core.ui.NoViewportPresentationHost;
import app.core.ui.ViewportPresentationHost;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution.WorkbenchContributions;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import haxeon.ui.settings.SettingsRegistry;
import materia.component.extensions.ExtensionManifest;
import materia.component.extensions.ExtensionOrder;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.project.scene.SceneObjectValidator;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Optional domain-specific provider turning an unopened document path into shaded meshes. */
typedef ThumbnailMeshProvider = (path:String) -> Null<Array<ShadedMeshItem>>;

private struct WorkbenchFactory {
  /** The workbench's id if it takes contributions. */
  public final extensibleId:Null<String>;
  public final create:(WorkbenchContributions) -> Workbench;
}

private struct TargetedContribution {
  public final workbenchId:String;
  public final create:() -> WorkbenchContribution;
}

private struct BundleData {
  public final extensions:Array<ExtensionManifest> = [];
  public final workbenchFactories:Array<WorkbenchFactory> = [];
  public final workbenchContributions:Array<TargetedContribution> = [];
  public final ownerWorkbenchFactories:Array<(WorkbenchDocumentOwner) -> Array<Workbench>> = [];
  public final onWorkbenchRegistered:Null<(Workbench) -> Void> = null;
  public final renderContributorFactories:Array<() -> SceneRenderContributor> = [];
  public final customHxonOpeners:Array<HxonDocumentOpener> = [];
  public final defaultHxonOpeners:Array<HxonDocumentOpener> = [];
  public final extensionOpenersProvider:Null<() -> Array<HxonDocumentOpener>> = null;
  public final customFileOpeners:Array<FileDocumentOpener> = [];
  public final defaultFileOpeners:Array<FileDocumentOpener> = [];
  public final viewportInputHandlerFactories:Array<() -> ViewportInputHandler> = [];
  public final viewportPresentationFactory:Null<() -> ViewportPresentationHost> = null;
  public final launchContributors:Array<LaunchContributor> = [];
  public final settingsContributors:Array<(SettingsRegistry) -> Void> = [];
  public final lifecycleFactories:Array<() -> DocumentLifecycleContributor> = [];
  public final objectValidators:Array<SceneObjectValidator> = [];
  public final hostInitHooks:Array<(WorkbenchHost) -> Void> = [];
  public final sessionInitHooks:Array<(DocumentSessionSurface) -> Void> = [];
  public final sceneInitHooks:Array<(SceneSurface) -> Void> = [];
  public final thumbnailMeshProviders:Array<ThumbnailMeshProvider> = [];
  public final domainServiceSchemaProviders:Array<() -> Array<ServiceMethodInfo>> = [];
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
  public static function empty():EditorPluginBundle return EditorPluginBundle(BundleData());

  /** Return a copy with everything `extension` contributes; see `withExtensions`. */
  public function withExtension(extension:EditorExtension):EditorPluginBundle return withExtensions([extension]);

  /**
   * Return a copy with everything `extensions` contribute, composed in dependency order and otherwise in the order
   * given. An extension whose id is composed already is left out. Throws when a dependency is neither composed nor
   * among `extensions`, or when dependencies form a cycle.
   */
  public function withExtensions(extensions:ReadonlyArray<EditorExtension>):EditorPluginBundle {
    final ordered = switch ExtensionOrder.resolve(extensions, ext -> ext.manifest(),
      id -> data.extensions.any(composed -> composed.id == id)) {
        case Ok(list): list;
        case Err(error): throw Exception(error.describe());
      };
    var bundle = this;
    for (extension in ordered) {
      final composed = bundle.data.extensions.concat([extension.manifest()]);
      var next = EditorPluginBundle(bundle.data.with(extensions: composed))
        .withHostInit(host -> extension.onHostInit(host))
        .withSessionInit(session -> extension.onSessionInit(session))
        .withSceneInit(scene -> extension.onSceneInit(scene));
      for (provider in extension.thumbnailMeshProviders()) next = next.withThumbnailMeshProvider(provider);
      bundle = extension.contribute(next);
    }
    return bundle;
  }

  /** The manifests of the extensions in this bundle, each after those it depends on. */
  public function extensions():ReadonlyArray<ExtensionManifest> return data.extensions;

  /** Return a copy with an additional standard workbench factory appended. It takes no contributions. */
  public function withWorkbench(escaping factory:() -> Workbench):EditorPluginBundle
    return withFactory(WorkbenchFactory(null, _ -> factory()));

  /** Return a copy with the workbench `id` appended, made by `factory` from what extensions contribute to it. */
  public function withExtensibleWorkbench(id:String,
      escaping factory:(WorkbenchContributions) -> Workbench):EditorPluginBundle
    return withFactory(WorkbenchFactory(id, factory));

  function withFactory(factory:WorkbenchFactory):EditorPluginBundle
    return EditorPluginBundle(data.with(workbenchFactories: data.workbenchFactories.concat([factory])));

  /**
   * Return a copy in which `contribution` adds to the extensible workbench `workbenchId`. The workbench may be added
   * to the bundle later, but `createWorkbenches` throws if it is missing then. Like the other factories,
   * `contribution` is called for each set of workbenches made.
   */
  public function withWorkbenchContribution(workbenchId:String,
      escaping contribution:() -> WorkbenchContribution):EditorPluginBundle
    return EditorPluginBundle(data.with(workbenchContributions: data.workbenchContributions
      .concat([TargetedContribution(workbenchId, contribution)])));

  /** Return a copy with an additional document-owner workbench factory appended. */
  public function withOwnerWorkbenches(escaping factory:(WorkbenchDocumentOwner) -> Array<Workbench>):EditorPluginBundle
    return EditorPluginBundle(data.with(ownerWorkbenchFactories: data.ownerWorkbenchFactories.concat([factory])));

  /** Return a copy with the listener invoked when a document-local workbench is registered. */
  public function withWorkbenchRegistrationListener(escaping listener:Null<(Workbench) -> Void>):EditorPluginBundle
    return EditorPluginBundle(data.with(onWorkbenchRegistered: listener));

  /** Return a copy with an additional per-scene render contributor factory appended. */
  public function withRenderContributor(escaping factory:() -> SceneRenderContributor):EditorPluginBundle
    return EditorPluginBundle(data.with(renderContributorFactories: data.renderContributorFactories.concat([factory])));

  /**
   * Return a copy with a custom HXON document opener appended ahead of extension and default
   * openers (preserving registration order among custom openers).
   */
  public function withHxonOpener(opener:HxonDocumentOpener):EditorPluginBundle {
    if (opener.id() == "") throw Exception("HXON document opener id must be non-empty");
    return EditorPluginBundle(data.with(customHxonOpeners: data.customHxonOpeners.concat([opener])));
  }

  /** Return a copy with a default HXON document opener appended (idempotent by `id()`). */
  public function withDefaultHxonOpener(opener:HxonDocumentOpener):EditorPluginBundle {
    final key = opener.id();
    if (key == "") throw Exception("HXON document opener id must be non-empty");
    if (data.defaultHxonOpeners.exists(existing -> existing.id() == key)) return this;
    return EditorPluginBundle(data.with(defaultHxonOpeners: data.defaultHxonOpeners.concat([opener])));
  }

  /** Return a copy with the provider contributing extension-catalog document-kind openers. */
  public function withExtensionOpenersProvider(escaping provider:Null<() -> Array<HxonDocumentOpener>>):EditorPluginBundle
    return EditorPluginBundle(data.with(extensionOpenersProvider: provider));

  /**
   * Return a copy with a custom file document opener appended ahead of default openers
   * (preserving registration order among custom openers).
   */
  public function withFileOpener(opener:FileDocumentOpener):EditorPluginBundle {
    if (opener.id() == "") throw Exception("File document opener id must be non-empty");
    return EditorPluginBundle(data.with(customFileOpeners: data.customFileOpeners.concat([opener])));
  }

  /** Return a copy with a default file document opener appended (idempotent by `id()`). */
  public function withDefaultFileOpener(opener:FileDocumentOpener):EditorPluginBundle {
    final key = opener.id();
    if (key == "") throw Exception("File document opener id must be non-empty");
    if (data.defaultFileOpeners.exists(existing -> existing.id() == key)) return this;
    return EditorPluginBundle(data.with(defaultFileOpeners: data.defaultFileOpeners.concat([opener])));
  }

  /** Return a copy with an additional per-viewport input handler factory appended. */
  public function withViewportInputHandler(escaping factory:() -> ViewportInputHandler):EditorPluginBundle
    return EditorPluginBundle(data.with(viewportInputHandlerFactories: data.viewportInputHandlerFactories
      .concat([factory])));

  /** Return a copy whose viewports show presentations with hosts made by `factory`. */
  public function withViewportPresentation(escaping factory:() -> ViewportPresentationHost):EditorPluginBundle
    return EditorPluginBundle(data.with(viewportPresentationFactory: factory));

  /** Return a copy with an additional launch contributor appended. */
  public function withLaunchContributor(contributor:LaunchContributor):EditorPluginBundle
    return EditorPluginBundle(data.with(launchContributors: data.launchContributors.concat([contributor])));

  /** Return a copy with an additional settings contributor appended. */
  public function withSettingsContributor(escaping contributor:(SettingsRegistry) -> Void):EditorPluginBundle
    return EditorPluginBundle(data.with(settingsContributors: data.settingsContributors.concat([contributor])));

  /** Return a copy with an additional per-session document lifecycle contributor factory appended. */
  public function withDocumentLifecycle(escaping factory:() -> DocumentLifecycleContributor):EditorPluginBundle
    return EditorPluginBundle(data.with(lifecycleFactories: data.lifecycleFactories.concat([factory])));

  /** Return a copy with an additional persisted `SceneObjectData.type` validator appended. */
  public function withObjectValidator(validator:SceneObjectValidator):EditorPluginBundle {
    if (validator.kinds.length == 0) throw Exception("Scene object validator must declare at least one kind");
    return EditorPluginBundle(data.with(objectValidators: data.objectValidators.concat([validator])));
  }

  /** Return a copy with a host initialization hook appended. */
  public function withHostInit(escaping hook:(WorkbenchHost) -> Void):EditorPluginBundle
    return EditorPluginBundle(data.with(hostInitHooks: data.hostInitHooks.concat([hook])));

  /** Return a copy with a session initialization hook appended. */
  public function withSessionInit(escaping hook:(DocumentSessionSurface) -> Void):EditorPluginBundle
    return EditorPluginBundle(data.with(sessionInitHooks: data.sessionInitHooks.concat([hook])));

  /** Return a copy with a scene initialization hook appended. */
  public function withSceneInit(escaping hook:(SceneSurface) -> Void):EditorPluginBundle
    return EditorPluginBundle(data.with(sceneInitHooks: data.sceneInitHooks.concat([hook])));

  /** Return a copy with a thumbnail mesh provider appended. */
  public function withThumbnailMeshProvider(escaping provider:ThumbnailMeshProvider):EditorPluginBundle
    return EditorPluginBundle(data.with(thumbnailMeshProviders: data.thumbnailMeshProviders.concat([provider])));

  /** Thumbnail mesh providers contributed by registered extensions, in composition order. */
  public function thumbnailMeshProviders():Array<ThumbnailMeshProvider> return data.thumbnailMeshProviders.copy();

  /** Return a copy with a provider contributing typed domain RPC `ServiceMethodInfo` schemas for extension SDKs. */
  public function withDomainServiceSchemas(escaping provider:() -> Array<ServiceMethodInfo>):EditorPluginBundle
    return EditorPluginBundle(data.with(domainServiceSchemaProviders: data.domainServiceSchemaProviders
      .concat([provider])));

  /** Collects all domain RPC `ServiceMethodInfo` schemas contributed by extensions in this bundle (deduplicated by name). */
  public function collectDomainServiceSchemas():Array<ServiceMethodInfo> {
    final out:Array<ServiceMethodInfo> = [];
    final seen = Map<String, Bool>();
    for (provider in data.domainServiceSchemaProviders) {
      for (method in provider()) {
        if (!seen.exists(method.name)) {
          seen.set(method.name, true);
          out.push(method);
        }
      }
    }
    return out;
  }

  /** Invoke all registered host initialization hooks in composition order. */
  public function notifyHostInit(host:WorkbenchHost):Void {
    for (hook in data.hostInitHooks) hook(host);
  }

  /** Invoke all registered session initialization hooks in composition order. */
  public function notifySessionInit(session:DocumentSessionSurface):Void {
    for (hook in data.sessionInitHooks) hook(session);
  }

  /** Invoke all registered scene initialization hooks in composition order. */
  public function notifySceneInit(scene:SceneSurface):Void {
    for (hook in data.sceneInitHooks) hook(scene);
  }

  /** Persisted scene object validators contributed by this bundle, in registration order. */
  public function objectValidators():ReadonlyArray<SceneObjectValidator> return data.objectValidators;

  /** Create fresh per-session document lifecycle contributors from this bundle's factories. */
  public function createDocumentLifecycle():DocumentLifecycleContributors
    return DocumentLifecycleContributors([for (factory in data.lifecycleFactories) factory()]);

  /** Create a fresh `WorkbenchRegistry` of this bundle's workbenches with the contributions to each. */
  public function createWorkbenches():WorkbenchRegistry {
    for (targeted in data.workbenchContributions) {
      if (!data.workbenchFactories.any(factory -> factory.extensibleId == targeted.workbenchId))
        throw Exception('No extensible workbench "${targeted.workbenchId}" for the contribution to it');
    }
    final registry = WorkbenchRegistry();
    for (factory in data.workbenchFactories) {
      final id = factory.extensibleId;
      final bench = factory.create(WorkbenchContributions([
        for (targeted in data.workbenchContributions) if (targeted.workbenchId == id) targeted.create()
      ]));
      if (id != null && bench.descriptor().id != id)
        throw Exception('The workbench added as "$id" is "${bench.descriptor().id}"');
      registry.register(bench);
    }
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

  /** A fresh per-viewport presentation host; one that shows nothing when no extension contributes one. */
  public function createViewportPresentation():ViewportPresentationHost {
    final factory = data.viewportPresentationFactory;
    return factory == null ? NoViewportPresentationHost() : factory();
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
