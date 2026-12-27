package app.blueprint;

import app.blueprint.BlueprintAssemblyExporter.BlueprintBundleExportSummary;
import app.blueprint.BlueprintAssemblyExporter.BlueprintExportSummary;
import app.blueprint.BlueprintQuantityInput.DisplayUnitSystem;
import app.cad.HxonCodePanel.HxonCodeState;
import app.cad.HxonSourceLinks;
import app.cad.HxonSourceLinks.HxonSourceLocation;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.BlueprintCompiler.FastPreviewMesh;
import cadkit.parametric.BlueprintIntegrity;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityReport;
import cadkit.parametric.BlueprintIntegrity.BlueprintSweepReport;
import cadkit.parametric.CompiledBlueprintCache;
import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import componentkit.commands.BlueprintSimulationBridge.BlueprintSceneSource;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditHistory.EditOperation;
import projectkit.authoring.BlueprintLockfileController;
import projectkit.authoring.BlueprintLockfileController.PreparedBulkUpgrade;
import projectkit.authoring.BlueprintLockfileController.SiblingLockfileProbe;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.AssemblyVariant;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.InsertComponentOptions;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import projectkit.authoring.ComponentAssembly.UnresolvedOccurrence;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ComponentLockfile.LockDriftKind;
import projectkit.authoring.ComponentLockfile.LockTransition;
import projectkit.authoring.ComponentLockfile.LockVerification;
import projectkit.authoring.ComponentProjectDiscovery;
import simkit.assembly.AssemblySimModel;
import std.Observable;
import std.expression.Value;
import std.fs.Files;

typedef LockfileVerification = LockVerification;

/** Live inspector descriptor for one kinematic mate (`prismatic`, `revolute`, or `continuous`). */
typedef KinematicJointState = {
  final key:String;
  final id:Null<String>;
  final label:String;
  final kind:String;
  final axis:String;
  final from:String;
  final to:String;
  final unit:String;
  final min:Null<Float>;
  final max:Null<Float>;
  final sliderMin:Float;
  final sliderMax:Float;
  final home:Float;
  final value:Float;
  final previewValue:Float;
  final isPreviewDirty:Bool;
}

private typedef CompiledRevision = {
  final assembly:EvaluatedAssembly;
  final compiledById:Map<String, CompiledBlueprint>;
  final newlyCompiledByHash:Map<String, CompiledBlueprint>;
  final promotedFromPreview:Map<String, CompiledBlueprint>;
  final nonSelfContainedHashes:Map<String, Bool>;
  final newlyCompiledCount:Int;
  final cacheHits:Int;
}

private typedef SessionSnapshot = {
  final source:String;
  final lockfileSource:Null<String>;
  final previousLockfileSource:Null<String>;
}

/**
 * Live editor session controller for fixed-grammar ADR-006 `.assembly.hxon` documents.
 *
 * Maintains source-snapshot undo/redo history, a scoped `ComponentRegistry` (with `.part.hxon`
 * auto-discovery via `PartComponent.describe`), the current `EvaluatedAssembly`, and compiled
 * CadKit `CompiledBlueprint` solids with resolved 3D `ResolvedPort` frames. Every edit validates
 * and compiles its candidate before swapping state and atomically disposing the previous OCCT
 * handles, leaving accepted state, geometry, and redo history untouched on rejection.
 */
class BlueprintAssemblySession implements BlueprintSceneSource implements Observable implements std.Disposable {
  static inline final MAX_SUBASSEMBLY_DEPTH = ComponentProjectDiscovery.MAX_SUBASSEMBLY_DEPTH;

  public private(set) var source:String = "";
  public private(set) var path:Null<String>;
  public private(set) var lockfilePath:Null<String> = null;
  public private(set) var lockfileSource:Null<String> = null;
  public private(set) var lockfileError:Null<String> = null;
  public private(set) var assembly:Null<EvaluatedAssembly>;
  public private(set) var registry:ComponentRegistry;
  public private(set) var revision:Int = 0;
  public private(set) var drawingRevision:Int = 0;
  public private(set) var integrityRevision:Int = 0;
  public private(set) var jointPreviewRevision:Int = 0;
  public private(set) var liveJointClashCheck:Bool = true;
  public private(set) var liveJointClashCount:Int = 0;
  public private(set) var liveJointMaxOverlapMm3:Float = 0.0;
  public private(set) var liveJointCheckActive:Bool = false;
  public private(set) var parameterPreviewRevision:Int = 0;
  public private(set) var fastPreviewActive:Bool = false;
  public private(set) var parameterErrorRevision:Int = 0;
  public private(set) var authoringToolRevision:Int = 0;
  public private(set) var exportRevision:Int = 0;
  public private(set) var explodeFactor:Float = 0.0;
  public private(set) var explodeRevision:Int = 0;
  public private(set) var displayUnitSystem:DisplayUnitSystem = Metric;
  public private(set) var snapFromPort:Null<String> = null;
  public private(set) var snapToPort:Null<String> = null;
  public private(set) var lastExportStatus:Null<String> = null;
  public private(set) var lastError:Null<String>;
  public private(set) var closed:Bool = false;

  @:unobservable var portSnapToolBacking:Null<BlueprintPortSnapTool> = null;
  @:unobservable var jointGizmoBacking:Null<BlueprintJointGizmo> = null;
  /** Interactive 3D port-to-port snap mating controller for this session. */
  public var portSnapTool:BlueprintPortSnapTool {
    get {
      var tool = portSnapToolBacking;
      if (tool == null) {
        tool = new BlueprintPortSnapTool(this);
        portSnapToolBacking = tool;
      }
      return tool;
    }
  }
  /** Interactive 3D kinematic joint-drag gizmo controller for this session. */
  public var jointGizmo:BlueprintJointGizmo {
    get {
      var gizmo = jointGizmoBacking;
      if (gizmo == null) {
        gizmo = new BlueprintJointGizmo(this);
        jointGizmoBacking = gizmo;
      }
      return gizmo;
    }
  }
  /** Live 3D clash & floating-mate highlight state derived from `runIntegrityCheck()`. */
  @:unobservable public final integrityOverlay:BlueprintIntegrityOverlay = new BlueprintIntegrityOverlay();

  /** Optional listener invoked after every accepted state mutation (edit, undo, redo, retry). */
  @:unobservable public var onChanged:Null<() -> Void> = null;
  /** Optional listener invoked whenever 3D integrity clash/floating highlights change. */
  @:unobservable public var onIntegrityOverlayChanged:Null<() -> Void> = null;

  @:unobservable var assetResolver:Null<(String) -> Result<String, String>>;
  @:unobservable var authoredAssembly:Null<EvaluatedAssembly> = null;
  @:unobservable var previewSourceText:Null<String> = null;
  @:unobservable var previewAuthoredAssembly:Null<EvaluatedAssembly> = null;
  @:unobservable var jointOverrides:Map<String, Float> = new Map();
  @:unobservable var parameterErrors:Map<String, String> = new Map();
  // Ownership contract for committed OCCT handles:
  // - `blueprintCache` owns all cached `CompiledBlueprint` solids (session-private when `ownsBlueprintCache`,
  //   caller-shared otherwise).
  // - `sessionOwnedByHash` holds ONLY non-self-contained (`SubAssembly` / `PinnedAsset`) handles compiled
  //   against a changed registry that collided with an existing hash in a shared (`!ownsBlueprintCache`)
  //   `blueprintCache`; always empty when `ownsBlueprintCache` is true.
  // - `compiledById` stores borrowed pointers to each occurrence's active `CompiledBlueprint`.
  @:unobservable var compiledById:Map<String, CompiledBlueprint> = new Map();
  @:unobservable var sessionOwnedByHash:Map<String, CompiledBlueprint> = new Map();
  @:unobservable var pinnedCacheHashes:Map<String, Bool> = new Map();
  @:unobservable public private(set) var blueprintCache:CompiledBlueprintCache;
  @:unobservable final ownsBlueprintCache:Bool;
  @:unobservable var previewMeshesById:Map<String, FastPreviewMesh> = new Map();
  @:unobservable var previewMeshesByHash:Map<String, FastPreviewMesh> = new Map();
  @:unobservable var previewResolvedCompiledById:Map<String, CompiledBlueprint> = new Map();
  @:unobservable var previewOwnedCompiledByHash:Map<String, CompiledBlueprint> = new Map();
  @:unobservable public private(set) var compileCount:Int = 0;
  @:unobservable public private(set) var fastPreviewCompileCount:Int = 0;
  @:unobservable var history:EditHistory;
  @:unobservable var savedSource:Null<String>;
  @:unobservable var savedLockfileSource:Null<String> = null;
  @:unobservable var previousLockfileSource:Null<String> = null;
  @:unobservable var cachedLockVerification:Null<LockVerification> = null;
  @:unobservable var integrityState:Null<{revision:Int, report:BlueprintIntegrityReport}> = null;

  public var canUndo:Bool {
    get {
      _ = revision;
      return history.canUndo;
    }
  }

  public var canRedo:Bool {
    get {
      _ = revision;
      return history.canRedo;
    }
  }

  public var undoCount:Int {
    get {
      _ = revision;
      return history.undoCount;
    }
  }

  public var redoCount:Int {
    get {
      _ = revision;
      return history.redoCount;
    }
  }

  public var isLockfileDirty:Bool {
    get {
      _ = revision;
      return assembly != null && lockfileSource != savedLockfileSource;
    }
  }

  public var isDirty:Bool {
    get {
      _ = revision;
      return assembly != null && ((savedSource != null && source != savedSource) || isLockfileDirty);
    }
  }

  public function new(?registry:ComponentRegistry, ?assetResolver:(String) -> Result<String, String>,
      ?history:EditHistory, ?blueprintCache:CompiledBlueprintCache) {
    this.registry = registry == null ? new ComponentRegistry() : registry.fork();
    this.assetResolver = assetResolver;
    this.history = history ?? new EditHistory();
    this.ownsBlueprintCache = blueprintCache == null;
    this.blueprintCache = blueprintCache ?? new CompiledBlueprintCache();
    this.portSnapToolBacking = new BlueprintPortSnapTool(this);
    this.jointGizmoBacking = new BlueprintJointGizmo(this);
  }

  /** Detect whether `source` is a fixed-grammar `.assembly.hxon` blueprint document. */
  public static function isBlueprintAssembly(source:String):Bool
    return ComponentProjectDiscovery.isBlueprintAssembly(source);

  /** Document-level variant of `isBlueprintAssembly` for callers that have already parsed the HXON tree. */
  public static function isBlueprintAssemblyDocument(doc:std.document.Document):Bool
    return ComponentProjectDiscovery.isBlueprintAssemblyDocument(doc);

  /** Register all built-in mechanical (`MachineKitBlueprints`), ADR-006 AEC (`AecComponentRegistry`), and cabinetry (`KitchenCabinetBlueprint`) descriptors. */
  public static function registerBuiltinBlueprints(registry:ComponentRegistry):Result<Array<String>, String>
    return BlueprintRegistryDiscovery.registerBuiltinBlueprints(registry);

  /** Default host context values for inserting a blueprint that declares required host inputs (e.g. `wallDepth`). */
  public static function defaultHostInputs(descriptor:ComponentDescriptor):Null<Map<String, Value>> {
    var host:Null<Map<String, Value>> = null;
    for (spec in descriptor.hostInputs) {
      if (!spec.required) continue;
      final value:Null<Value> = switch spec.name {
        case "wallDepth": Value.Number(200.0, "length");
        default: spec.type.startsWith("quantity:")
          ? Value.Number(200.0, spec.type.removePrefix("quantity:")) : null;
      };
      if (value != null) {
        if (host == null) host = new Map();
        host.set(spec.name, value);
      }
    }
    return host;
  }

  /** All component descriptors currently registered in this session's scoped `ComponentRegistry`. */
  public function availableComponents():Array<ComponentDescriptor> {
    _ = revision;
    return registry.list();
  }

  /**
   * Build a fresh scoped `ComponentRegistry` combining explicit host/built-in descriptors with
   * auto-discovered `.part.hxon` files (on disk and/or in-memory) via `PartComponent.describe`.
   */
  public static function discoverRegistry(?descriptors:Array<ComponentDescriptor>, ?partsDirectory:String,
      ?partSources:Map<String, String>, ?idPrefix:String):Result<ComponentRegistry, String>
    return ComponentProjectDiscovery.createRegistry(descriptors, partsDirectory, partSources, idPrefix);

  /**
   * Recursively discover all `.part.hxon` files (and sibling ADR-006 `.assembly.hxon` sub-assemblies)
   * beneath `partsDirectory`, describe each via `PartComponent.describe` / `ComponentAssembly.asDescriptor`,
   * and register them into `registry`. Returns sorted registered IDs.
   */
  public static function registerProjectParts(registry:ComponentRegistry, partsDirectory:String,
      ?idPrefix:String):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectParts(registry, partsDirectory, idPrefix);

  /**
   * Recursively discover all ADR-006 `.assembly.hxon` files beneath `assembliesDirectory`, wrap each
   * via `ComponentAssembly.asDescriptor`, and register them into `registry` (skipping legacy non-ADR-006
   * assemblies and any already-registered component IDs). Returns sorted registered IDs.
   */
  public static function registerProjectAssemblies(registry:ComponentRegistry, assembliesDirectory:String,
      ?idPrefix:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectAssemblies(registry, assembliesDirectory, idPrefix, version);

  /**
   * Discover and register all local `.part.hxon` files and ADR-006 `.assembly.hxon` sub-assemblies
   * beneath `directory`, registering each under its relative slash path (`parts/<stem>`) as well as
   * its project-scoped dotted aliases (`project.<folder>.<stem>`, `<parent>.<folder>.<stem>`, and
   * `<parent>.<folder>` for a root `<folder>.assembly.hxon`). Skips `excludeAssemblyPath` when given.
   */
  public static function registerProjectTree(registry:ComponentRegistry, directory:String,
      ?excludeAssemblyPath:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectTree(registry, directory, excludeAssemblyPath, version);

  /**
   * Discover and register a complete project context beneath `rootDir` (local parts, transitive
   * cross-project siblings referenced by root or local sub-assemblies, and local sub-assemblies).
   */
  public static function registerProjectContext(registry:ComponentRegistry, rootDir:String,
      ?assemblySource:String, ?excludeAssemblyPath:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectContext(registry, rootDir, assemblySource, excludeAssemblyPath,
      version);

  /**
   * Inspect `use` declarations in `assemblySource` and auto-register any unresolved sibling
   * cross-machine projects under `Path.of(rootDir).parent()` whose IDs match `<parent>.<sibling>`
   * or `<parent>.<sibling>.<item>` (for example `machines.robot-arm` from `../robot-arm/`).
   */
  public static function registerReferencedSiblings(registry:ComponentRegistry, rootDir:String,
      assemblySource:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerReferencedSiblings(registry, rootDir, assemblySource, version);

  /** Directories of any existing cross-machine sibling projects referenced by `use` declarations. */
  public static function referencedSiblingDirs(rootDir:String, assemblySource:String):Array<String>
    return ComponentProjectDiscovery.referencedSiblingDirs(rootDir, assemblySource);

  /** Open an ADR-006 `.assembly.hxon` source string against a scoped `ComponentRegistry`. */
  public function open(source:String, registry:ComponentRegistry,
      ?assetResolver:(String) -> Result<String, String>):Result<EvaluatedAssembly, String> {
    if (blueprintCache.closed) {
      if (ownsBlueprintCache) {
        blueprintCache = new CompiledBlueprintCache();
      } else {
        final reason = "CompiledBlueprintCache is closed";
        lastError = reason;
        return Err(reason);
      }
    }
    final scoped = registry.fork();
    final resolver = assetResolver ?? this.assetResolver;
    final built = switch evaluateAndCompile(source, scoped, resolver, null, null, blueprintCache, true) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final previousPreviewOwned = clearPreviewStateOnly();
    this.registry = scoped;
    this.assetResolver = resolver;
    this.source = source;
    this.path = null;
    this.lockfilePath = null;
    this.lockfileSource = null;
    this.lockfileError = null;
    this.savedSource = source;
    this.savedLockfileSource = null;
    this.previousLockfileSource = null;
    this.cachedLockVerification = null;
    this.integrityState = null;
    clearLiveJointClashState();
    this.integrityOverlay.clear();
    this.portSnapTool.cancel();
    this.jointGizmo.reset();
    this.authoredAssembly = built.assembly;
    this.assembly = built.assembly;
    this.jointOverrides = new Map();
    this.parameterErrors = new Map();
    this.snapFromPort = null;
    this.snapToPort = null;
    this.lastExportStatus = null;
    installCompiled(built, true, true);
    this.fastPreviewCompileCount = 0;
    this.history.clear();
    this.lastError = null;
    this.closed = false;
    this.revision++;
    this.drawingRevision++;
    this.integrityRevision++;
    this.jointPreviewRevision++;
    this.parameterPreviewRevision++;
    this.parameterErrorRevision++;
    this.exportRevision++;
    disposeUnique(previousPreviewOwned);
    notifyIntegrityOverlayChanged();
    notifyChanged();
    return Ok(built.assembly);
  }

  /** Conventional sibling lockfile path (`materia.lock.hxon`) beside an assembly or project file. */
  public static function siblingLockfilePath(filePath:String):String
    return BlueprintLockfileController.siblingLockfilePath(filePath);

  /** Associate an opened in-memory assembly with its path on disk without re-reading the assembly file. */
  public function attachPath(filePath:Null<String>, ?extraLockSearchPaths:Array<String>):Void {
    this.path = filePath;
    this.savedSource = source;
    if (filePath == null) {
      this.lockfilePath = null;
      this.savedLockfileSource = lockfileSource;
    } else {
      final candidates = [filePath];
      if (extraLockSearchPaths != null) {
        for (extra in extraLockSearchPaths) candidates.push(extra);
      }
      _ = detectSiblingLockfile(candidates);
    }
    this.revision++;
  }

  /**
   * Auto-detect a sibling `materia.lock.hxon` beside the assembly (or any fallback path such as
   * the enclosing `.project.hxon`). Attaches the lockfile cleanly when found, or records the default
   * target path so a subsequent `captureLockfile()` + `save()` persists beside the assembly.
   */
  public function detectSiblingLockfile(?searchPaths:Array<String>):Bool {
    final basePaths = searchPaths ?? (path == null ? [] : [path]);
    return switch BlueprintLockfileController.probeSiblingLockfile(basePaths) {
      case null:
        false;
      case Found(candidate, content):
        this.lockfilePath = candidate;
        this.lockfileSource = content;
        this.savedLockfileSource = content;
        this.previousLockfileSource = null;
        refreshLockfileCache();
        true;
      case ReadFailed(candidate, message):
        this.lockfilePath = candidate;
        this.lockfileSource = null;
        this.savedLockfileSource = null;
        this.cachedLockVerification = null;
        this.lockfileError = message;
        false;
      case Missing(defaultTarget):
        this.lockfilePath = defaultTarget;
        this.lockfileSource = null;
        this.savedLockfileSource = null;
        this.previousLockfileSource = null;
        this.cachedLockVerification = null;
        this.lockfileError = null;
        false;
    };
  }

  /** Attach (or clear when `lockSource == null`) an in-memory lockfile string for verification and transitions. */
  public function attachLockfile(lockSource:Null<String>, ?lockPath:String, markClean:Bool = true):Void {
    this.lockfileSource = lockSource;
    if (lockPath != null) this.lockfilePath = lockPath;
    if (markClean) this.savedLockfileSource = lockSource;
    this.previousLockfileSource = null;
    refreshLockfileCache();
    this.revision++;
    notifyChanged();
  }

  /** Record that the current source has been written to `savedPath` (e.g. via `ProjectPersistence.save`). */
  public function markSaved(savedPath:String):Void {
    this.path = savedPath;
    this.savedSource = source;
    this.lastError = switch writeDirtyLockfile(savedPath) {
      case Ok(): null;
      case Err(reason): reason;
    };
    this.revision++;
  }

  /** Open an ADR-006 `.assembly.hxon` file from disk against a scoped `ComponentRegistry`. */
  public function openFile(filePath:String, registry:ComponentRegistry,
      ?assetResolver:(String) -> Result<String, String>):Result<EvaluatedAssembly, String> {
    final text = switch Files.readText(filePath) {
      case Ok(content): content;
      case Err(error):
        final reason = 'Could not read "$filePath": ${error.describe()}';
        lastError = reason;
        return Err(reason);
    };
    final opened = try open(text, registry, assetResolver);
    this.path = filePath;
    this.savedSource = text;
    _ = detectSiblingLockfile([filePath]);
    this.revision++;
    return Ok(opened);
  }

  /** Write the current accepted assembly source snapshot (and any dirty lockfile) to disk atomically. */
  public function save(?targetPath:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final destination = targetPath ?? path;
    if (destination == null || destination.trim() == "") return Err("No file path specified for save");
    switch Files.writeAtomicText(destination, source) {
      case Ok(_):
        this.path = destination;
        this.savedSource = source;
        if (writeDirtyLockfile(destination) is Err(reason)) {
          lastError = reason;
          return Err(reason);
        }
        this.lastError = null;
        this.revision++;
        return Ok(destination);
      case Err(error):
        final reason = 'Could not save "$destination": ${error.describe()}';
        lastError = reason;
        return Err(reason);
    }
  }

  /** Explicitly save the current lockfile to `targetPath` (or the sibling `materia.lock.hxon`) atomically. */
  public function saveLockfile(?targetPath:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final content = lockfileSource;
    if (content == null) return Err("No lockfile captured to save");
    final fallbackPath:Null<String> = path == null ? null : siblingLockfilePath(path);
    final destination:Null<String> = targetPath ?? lockfilePath ?? fallbackPath;
    if (destination == null || destination.trim() == "") return Err("No lockfile path specified for save");
    switch Files.writeAtomicText(destination, content) {
      case Ok(_):
        this.lockfilePath = destination;
        this.savedLockfileSource = content;
        this.lastError = null;
        this.revision++;
        return Ok(destination);
      case Err(error):
        final reason = 'Could not save lockfile "$destination": ${error.describe()}';
        lastError = reason;
        return Err(reason);
    }
  }

  function writeDirtyLockfile(anchorPath:String):Result<Void, String> {
    final lockContent = lockfileSource;
    if (lockContent == null || lockContent == savedLockfileSource) return Ok();
    final lockDest = lockfilePath ?? siblingLockfilePath(anchorPath);
    return switch Files.writeAtomicText(lockDest, lockContent) {
      case Ok(_):
        this.lockfilePath = lockDest;
        this.savedLockfileSource = lockContent;
        Ok();
      case Err(error):
        Err('Could not save lockfile "$lockDest": ${error.describe()}');
    };
  }

  /** Current evaluated ADR-006 assembly (including any live kinematic joint or Manifold parameter preview), or null when closed. */
  public function evaluated():Null<EvaluatedAssembly> {
    _ = revision;
    _ = jointPreviewRevision;
    _ = parameterPreviewRevision;
    return assembly;
  }

  /**
   * Current committed ADR-006 assembly (ignoring transient Manifold parameter previews and live
   * kinematic joint drags), or null when closed. Subscribes only to `drawingRevision`.
   */
  public function committedAssembly():Null<EvaluatedAssembly> {
    _ = drawingRevision;
    return closed ? null : authoredAssembly;
  }

  /**
   * Resolve exact HXON source location (`file`, `line`, `column`, `blockId`) for any assembly
   * `component`/`part`/`occurrence`/`mate`/`param`/`variant`/`use` `#id`, scene key, or parameter name.
   */
  public function sourceLocation(id:String):Null<HxonSourceLocation> {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return null;
    final clean = stripBlueprintPrefix(HxonSourceLinks.normalizeId(id));
    if (clean == "") return null;
    final doc = current.document;
    final direct = HxonSourceLinks.sourceLocation(doc, clean, path);
    if (direct != null) return direct;
    final param = current.param(clean);
    if (param != null) {
      if (param.id != null) {
        final byParamId = HxonSourceLinks.sourceLocation(doc, param.id, path);
        if (byParamId != null) return byParamId;
      }
      final paramBlock = findLabeledChild(doc, "param", param.name);
      if (paramBlock != null) return HxonSourceLinks.locationOfBlock(doc, paramBlock, path, param.name);
    }
    final useEntry = current.useByAlias(clean);
    if (useEntry != null) {
      final useBlock = findLabeledChild(doc, "use", useEntry.alias);
      if (useBlock != null) return HxonSourceLinks.locationOfBlock(doc, useBlock, path, useEntry.alias);
    }
    final dot = clean.splitOnce(".");
    if (dot != null && dot.before != "") return HxonSourceLinks.sourceLocation(doc, dot.before, path);
    return null;
  }

  /** Reverse lookup: authored HXON block `#id` (without `#`) covering 1-based `line` in this assembly, or null. */
  public function blockIdAtLine(line:Int):Null<String> {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return null;
    return HxonSourceLinks.blockIdAtLine(current.document, line);
  }

  /**
   * Focus an authored assembly `#id` (occurrence, mate, parameter, variant, or scene key) in `codeState`
   * against the assembly HXON source without modifying the document.
   */
  public function focusBlock(id:String, ?codeState:HxonCodeState):Bool {
    final loc = sourceLocation(id);
    if (loc == null) return false;
    if (codeState != null) return HxonSourceLinks.focusLocation(codeState, source, loc);
    return true;
  }

  static function stripBlueprintPrefix(raw:String):String {
    if (raw.startsWith(BlueprintScene.OBJECT_PREFIX)) return raw.removePrefix(BlueprintScene.OBJECT_PREFIX);
    if (raw.startsWith(BlueprintScene.VARIANT_PREFIX)) return raw.removePrefix(BlueprintScene.VARIANT_PREFIX);
    if (raw.startsWith(BlueprintScene.UNRESOLVED_PREFIX)) return raw.removePrefix(BlueprintScene.UNRESOLVED_PREFIX);
    return raw;
  }

  static function findLabeledChild(doc:std.document.Document, kind:String, label:String):Null<std.document.Block> {
    for (root in doc.roots) {
      for (child in root.children) {
        if (child.kind == kind && child.labels.length > 0 && child.labels[0] == label) return child;
      }
    }
    return null;
  }

  /** Set the active display unit system (`Metric` or `Imperial`) for inspector formatting and bare-number input. */
  public function setDisplayUnitSystem(system:DisplayUnitSystem):Void {
    if (displayUnitSystem == system) return;
    displayUnitSystem = system;
    parameterErrorRevision++;
  }

  /** Toggle between `Metric` and `Imperial` display unit systems and return the newly active system. */
  public function toggleDisplayUnitSystem():DisplayUnitSystem {
    final next = BlueprintQuantityInput.toggle(displayUnitSystem);
    setDisplayUnitSystem(next);
    return next;
  }

  /** Inline validation error for `(targetId, paramName)`, or null if valid. */
  public function parameterError(targetId:String, paramName:String):Null<String> {
    _ = parameterErrorRevision;
    return parameterErrors.get(paramErrorKey(targetId, paramName));
  }

  /** Clear any stored inline validation error for `(targetId, paramName)`. */
  public function clearParameterError(targetId:String, paramName:String):Void {
    final key = paramErrorKey(targetId, paramName);
    if (!parameterErrors.exists(key)) return;
    parameterErrors.remove(key);
    parameterErrorRevision++;
  }

  /** Clear all inline parameter validation errors. */
  public function clearAllParameterErrors():Void {
    var hasAny = false;
    for (_ in parameterErrors.keys()) {
      hasAny = true;
      break;
    }
    if (!hasAny) return;
    parameterErrors = new Map();
    parameterErrorRevision++;
  }

  /**
   * Parse and apply a raw text parameter value (supporting physical units such as `"1.5in"`, `"0.6m"`,
   * `"0.5kW"`, `"0.5rad"`, or bare numbers in the active `displayUnitSystem`) as one undo step.
   * Rejects incompatible dimensions or out-of-range values with a clear inline error without corrupting state.
   */
  public function setParameterFromText(targetId:String, paramName:String, rawText:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final param = switch inspectParam(targetId, paramName) {
      case Ok(state): state;
      case Err(reason):
        setParamError(targetId, paramName, reason);
        lastError = reason;
        return Err(reason);
    };
    final parsed = switch BlueprintQuantityInput.parseParameterText(rawText, param, displayUnitSystem) {
      case Ok(val): val;
      case Err(reason):
        setParamError(targetId, paramName, reason);
        lastError = reason;
        return Err(reason);
    };
    return switch setInput(targetId, paramName, parsed) {
      case Ok(changed):
        clearParameterError(targetId, paramName);
        Ok(changed);
      case Err(reason):
        setParamError(targetId, paramName, reason);
        Err(reason);
    };
  }

  /** Parse and apply a raw text host input value (with physical unit conversion and validation) as one undo step. */
  public function setHostParameterFromText(occurrenceId:String, hostName:String,
      rawText:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final occ = occurrence(occurrenceId);
    if (occ == null) {
      final reason = 'Unknown component #$occurrenceId';
      lastError = reason;
      return Err(reason);
    }
    var hostType = "Any";
    for (spec in occ.descriptor.hostInputs) {
      if (spec.name == hostName) {
        hostType = spec.type;
        break;
      }
    }
    final currentVal = occ.resolvedHost.get(hostName);
    final parsed = switch BlueprintQuantityInput.parseTypedText(rawText, hostType, currentVal, displayUnitSystem) {
      case Ok(val): val;
      case Err(reason):
        setParamError(occurrenceId, "host:" + hostName, reason);
        lastError = reason;
        return Err(reason);
    };
    return switch setHostInput(occurrenceId, hostName, parsed) {
      case Ok(changed):
        clearParameterError(occurrenceId, "host:" + hostName);
        Ok(changed);
      case Err(reason):
        setParamError(occurrenceId, "host:" + hostName, reason);
        Err(reason);
    };
  }

  /** Insert any component kind (`HxonPart`, `PinnedAsset`, `Code`, `Assembly`) as one undo step. */
  public function insertComponent(componentId:String, label:String,
      ?options:InsertComponentOptions):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final inserted = switch ComponentAssembly.insertComponent(source, registry, componentId, label, options) {
      case Ok(result): result;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    _ = try commitCandidate(inserted.source);
    return Ok(inserted.id);
  }

  /** Add a `component` occurrence referencing an existing `use` alias as one undo step. */
  public function addComponent(id:String, alias:String, ?variantName:String, ?inputs:Map<String, Value>,
      ?label:String, x:Float = 0.0, y:Float = 0.0, z:Float = 0.0, yaw:Float = 0.0, pitch:Float = 0.0,
      roll:Float = 0.0, ?host:Map<String, Value>):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.addComponent(source, id, alias, variantName, inputs, label, x, y, z,
      yaw, pitch, roll, host) {
        case Ok(next): next;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    return commitCandidate(candidate);
  }

  /** Remove component `#id` (and optionally its dangling mates/connections/ports/bomItems) as one undo step. */
  public function removeComponent(id:String, pruneReferences:Bool = true):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeComponent(source, id, pruneReferences) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Update an occurrence's pose (`x`, `y`, `z`, optional rotation) as one undo step. */
  public function setPose(occurrenceId:String, x:Float, y:Float, z:Float, ?yaw:Float, ?pitch:Float,
      ?roll:Float):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.setPose(source, occurrenceId, x, y, z, yaw, pitch, roll) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /**
   * Losslessly remove authored pose fields (`x`/`y`/`z`/`yaw`/`pitch`/`roll`) on `#occurrenceId` as one
   * undo step so the rigid port-to-port mate solver (`solveRigidMates`) owns its placement.
   */
  public function clearPose(occurrenceId:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.clearPose(source, occurrenceId) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /**
   * Pin `#occurrenceId` at its current solved 3D `BlueprintPose` by writing explicit pose fields into
   * `.assembly.hxon` as one undo step.
   */
  public function pinPose(occurrenceId:String):Result<Bool, String> {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final occ = current.occurrence(occurrenceId);
    if (occ == null) {
      final reason = 'Unknown component #$occurrenceId';
      lastError = reason;
      return Err(reason);
    }
    final euler = occ.pose.toEulerDeg();
    final hasRot = Math.abs(euler.yaw) > 1e-6 || Math.abs(euler.pitch) > 1e-6 || Math.abs(euler.roll) > 1e-6;
    return hasRot
      ? setPose(occurrenceId, occ.pose.ox, occ.pose.oy, occ.pose.oz, euler.yaw, euler.pitch, euler.roll)
      : setPose(occurrenceId, occ.pose.ox, occ.pose.oy, occ.pose.oz);
  }

  /**
   * Atomically add a `fixed` mate `fromInstance.fromPort -> toInstance.toPort` AND clear manual pose fields
   * on `#toInstance` (when `autoClearPose` is true and `#toInstance` is not otherwise constrained) as ONE
   * undo step, so `solveRigidMates` immediately snaps `#toInstance` flush onto `fromInstance.fromPort`.
   */
  public function snapMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      ?label:String, ?id:String, autoClearPose:Bool = true, ?align:String, ?roll:Float,
      ?offset:Array<Float>):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final snapped = switch ComponentAssembly.snapMate(source, fromInstance, fromPort, toInstance, toPort, label, id,
      autoClearPose, align, roll, offset) {
        case Ok(result): result;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    _ = try commitCandidate(snapped.source);
    return Ok(snapped.id);
  }

  /** Notify reactive inspector and viewport subscribers that 3D authoring tool state changed. */
  public function notifyAuthoringToolChanged():Void {
    authoringToolRevision++;
  }

  /** Toggle interactive 3D port-to-port snap mating mode and return whether it is now active. */
  public function togglePortSnapMode():Bool return portSnapTool.toggle();

  /** Exit interactive 3D port-to-port snap mating mode cleanly. */
  public function cancelPortSnapMode():Void portSnapTool.cancel();

  /**
   * Set the interactive assembly explode factor in `[0.0 .. 1.0]`.
   * Shared between the 3D viewport (`BlueprintSimulationBridge`) and 2D Mechanical Drawings.
   */
  public function setExplodeFactor(next:Float):Void {
    final clamped = !Math.isFinite(next) ? 0.0 : Math.max(0.0, Math.min(1.0, next));
    if (Math.abs(explodeFactor - clamped) < 1e-4) return;
    explodeFactor = clamped;
    explodeRevision++;
    authoringToolRevision++;
    revision++;
    drawingRevision++;
    final cb = onChanged;
    if (cb != null) cb();
  }

  /**
   * Display pose for `occ`: returns `occ.pose` at rest (`explodeFactor == 0`), or shifts outward
   * radially from the assembly centroid proportional to `explodeFactor` while preserving orientation.
   */
  public function displayPose(occ:ResolvedOccurrence):BlueprintPose {
    return displayPoseFor(evaluated(), occ);
  }

  /**
   * Committed display pose for `occ` (subscribing only to `drawingRevision` / `explodeFactor`,
   * never transient Manifold or kinematic drag previews).
   */
  public function committedDisplayPose(occ:ResolvedOccurrence):BlueprintPose {
    return displayPoseFor(committedAssembly(), occ);
  }

  function displayPoseFor(eval:Null<EvaluatedAssembly>, occ:ResolvedOccurrence):BlueprintPose {
    final factor = explodeFactor;
    if (factor <= 1e-6) return occ.pose;
    if (eval == null || eval.resolved.length <= 1) return occ.pose;
    var cx = 0.0, cy = 0.0, cz = 0.0;
    var minX = Math.POSITIVE_INFINITY, minY = Math.POSITIVE_INFINITY, minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY, maxY = Math.NEGATIVE_INFINITY, maxZ = Math.NEGATIVE_INFINITY;
    final n = eval.resolved.length;
    for (item in eval.resolved) {
      final p = item.pose;
      cx += p.ox;
      cy += p.oy;
      cz += p.oz;
      minX = Math.min(minX, p.ox);
      minY = Math.min(minY, p.oy);
      minZ = Math.min(minZ, p.oz);
      maxX = Math.max(maxX, p.ox);
      maxY = Math.max(maxY, p.oy);
      maxZ = Math.max(maxZ, p.oz);
    }
    cx /= n;
    cy /= n;
    cz /= n;
    final span = Math.max(40.0, Math.sqrt((maxX - minX) * (maxX - minX) + (maxY - minY) * (maxY - minY)
      + (maxZ - minZ) * (maxZ - minZ)));
    final p = occ.pose;
    var dx = p.ox - cx, dy = p.oy - cy, dz = p.oz - cz;
    final dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (dist < 1e-4) {
      // Deterministic vertical spread for occurrences sharing the centroid.
      final idx = eval.resolved.indexOf(occ);
      dx = 0.0;
      dy = 0.0;
      dz = (idx - (n - 1) * 0.5) * (span * 0.35);
    } else {
      final push = (dist * 0.65 + span * 0.15) / dist;
      dx *= push;
      dy *= push;
      dz *= push;
    }
    return new BlueprintPose(p.ox + dx * factor, p.oy + dy * factor, p.oz + dz * factor,
      p.xx, p.xy, p.xz,
      p.yx, p.yy, p.yz,
      p.zx, p.zy, p.zz);
  }

  /** Toggle live 3D clash & floating-mate highlights on or off. */
  public function setIntegrityHighlightsEnabled(nextEnabled:Bool):Void {
    integrityOverlay.setEnabled(nextEnabled);
    if (nextEnabled) {
      final report = lastIntegrityReport();
      if (report != null) integrityOverlay.updateFromReport(this, report);
      else if (liveJointClashCheck && !fastPreviewActive && hasDirtyJointPreview()) {
        final current = assembly;
        if (current != null) runLiveJointClashCheck(current, false);
      }
    }
    authoringToolRevision++;
    integrityRevision++;
    notifyIntegrityOverlayChanged();
  }

  /** Enable or disable live zero-recompile clash checking while scrubbing kinematic joints. */
  public function setLiveJointClashCheck(enabled:Bool):Void {
    if (liveJointClashCheck == enabled) return;
    liveJointClashCheck = enabled;
    if (!enabled) {
      if (liveJointCheckActive) {
        clearLiveJointClashState();
        final cachedReport = lastIntegrityReport();
        if (cachedReport != null && !cachedReport.isOk()) integrityOverlay.updateFromReport(this, cachedReport);
        else integrityOverlay.clear();
        integrityRevision++;
        notifyIntegrityOverlayChanged();
      }
    } else if (!closed && !fastPreviewActive && hasDirtyJointPreview()) {
      final current = assembly;
      if (current != null) runLiveJointClashCheck(current);
    }
    authoringToolRevision++;
  }

  /** Clear all active 3D clash & floating-mate highlights without discarding the assembly state. */
  public function clearIntegrityHighlights():Void {
    clearLiveJointClashState();
    integrityOverlay.clear();
    authoringToolRevision++;
    integrityRevision++;
    notifyIntegrityOverlayChanged();
  }

  /** Whether occurrence `#occurrenceId` is currently auto-positioned by rigid/kinematic mates rather than pinned. */
  public function isAutoPosed(occurrenceId:String):Bool {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return false;
    final occ = current.occurrence(occurrenceId);
    if (occ == null || occ.hasExplicitPose) return false;
    for (mate in current.mates) {
      final fromOcc = BlueprintJointPreview.splitPortRef(mate.from)?.occId;
      final toOcc = BlueprintJointPreview.splitPortRef(mate.to)?.occId;
      if (fromOcc == occurrenceId || toOcc == occurrenceId) return true;
    }
    return false;
  }

  /** All sorted `"occurrenceId.portName"` port references available on currently resolved occurrences. */
  public function availablePortRefs():Array<String> {
    _ = revision;
    final current = assembly;
    if (closed || current == null) return [];
    final refs:Array<String> = [];
    for (occ in current.resolved) {
      final bp = occ.blueprint;
      if (bp == null) continue;
      for (port in bp.ports) {
        final ref = '${occ.id}.${port.name}';
        if (!refs.contains(ref)) refs.push(ref);
      }
    }
    refs.sort((a, b) -> std.Comparison.compare(a, b));
    return refs;
  }

  /** Set the draft source `"occ.port"` selection for the inspector's Snap Fixed Mate control. */
  public function setSnapFromPort(portRef:Null<String>):Void {
    snapFromPort = portRef;
    parameterErrorRevision++;
  }

  /** Set the draft target `"occ.port"` selection for the inspector's Snap Fixed Mate control. */
  public function setSnapToPort(portRef:Null<String>):Void {
    snapToPort = portRef;
    parameterErrorRevision++;
  }

  /**
   * All kinematic mates (`prismatic`, `revolute`, `continuous`) in the open assembly with their
   * limits, home position, authored value, and current live preview coordinate.
   */
  public function kinematicJoints():Array<KinematicJointState> {
    _ = revision;
    _ = jointPreviewRevision;
    final base = authoredAssembly;
    return (closed || base == null) ? [] : BlueprintJointPreview.kinematicJoints(base, jointOverrides);
  }

  /** Whether any live kinematic joint preview currently differs from its authored `.assembly.hxon` value. */
  public function hasDirtyJointPreview():Bool {
    _ = revision;
    _ = jointPreviewRevision;
    final base = authoredAssembly;
    return (closed || base == null) ? false : BlueprintJointPreview.hasDirtyPreview(base, jointOverrides);
  }

  /**
   * Scrub a kinematic joint live (clamped to `[min, max]` when limited) via `EvaluatedAssembly.withJointValues`,
   * updating evaluated poses and the live 3D scene immediately WITHOUT modifying or dirtying `.assembly.hxon`.
   */
  public function setJointPreview(jointKey:String, value:Float):Result<Float, String> {
    final base = previewAuthoredAssembly ?? authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final next = switch BlueprintJointPreview.withJointValue(base, jointOverrides, jointKey, value) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    _ = try applyJointOverrides(base, next.nextOverrides);
    return Ok(next.clamped);
  }

  /** Reset a single kinematic joint's live preview coordinate to its authored `home` value. */
  public function resetJointToHome(jointKey:String):Result<Float, String> {
    final base = previewAuthoredAssembly ?? authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final mate = BlueprintJointPreview.findKinematicMate(base, jointKey);
    if (mate == null) {
      final reason = 'Unknown kinematic joint "$jointKey"';
      lastError = reason;
      return Err(reason);
    }
    return setJointPreview(BlueprintJointPreview.canonicalMateKey(mate), mate.home);
  }

  /** Reset all kinematic joints' live preview coordinates to their authored `home` values in one update. */
  public function resetJointsToHome():Result<Bool, String> {
    final base = previewAuthoredAssembly ?? authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final reset = BlueprintJointPreview.resetAllOverrides(base);
    if (!reset.hasKinematic) return Ok(false);
    _ = try applyJointOverrides(base, reset.nextOverrides);
    return Ok(true);
  }

  /**
   * Persist all currently previewed kinematic joint values into `.assembly.hxon` as one undoable edit
   * ("Apply to File"). Returns `Ok(false)` when no preview differs from the authored file.
   */
  public function commitJointValues():Result<Bool, String> {
    final base = authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final dirty = BlueprintJointPreview.dirtyValuesForCommit(base, jointOverrides);
    if (dirty.count == 0) return Ok(false);
    final candidate = switch ComponentAssembly.setMateValues(source, dirty.values) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final savedOverrides = BlueprintJointPreview.copyFloatMap(jointOverrides);
    jointOverrides = new Map();
    return switch commitCandidate(candidate) {
      case Ok(changed):
        jointPreviewRevision++;
        Ok(changed);
      case Err(reason):
        jointOverrides = savedOverrides;
        Err(reason);
    };
  }

  /** Add a `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort` as one undo step. */
  public function addMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      kind:String = "fixed", ?label:String, ?id:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final added = switch ComponentAssembly.addMate(source, fromInstance, fromPort, toInstance, toPort, kind, label,
      id) {
        case Ok(result): result;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    _ = try commitCandidate(added.source);
    return Ok(added.id);
  }

  /** Remove the `mate` block at 0-based `index` as one undo step. */
  public function removeMate(index:Int):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeMate(source, index) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Remove the `mate` block with `#id` as one undo step. */
  public function removeMateById(id:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeMateById(source, id) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Remove the first `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort` as one undo step. */
  public function removeMateByEndpoints(fromInstance:String, fromPort:String, toInstance:String,
      toPort:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeMateByEndpoints(source, fromInstance, fromPort, toInstance,
      toPort) {
        case Ok(next): next;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    return commitCandidate(candidate);
  }

  /** Add a `connection` block routing a service between two occurrence ports as one undo step. */
  public function addConnection(id:String, fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      kind:String, ?length:String, ?spec:String, ?label:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final added = switch ComponentAssembly.addConnectionBetween(source, id, fromInstance, fromPort, toInstance,
      toPort, kind, length, spec, label) {
        case Ok(result): result;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    _ = try commitCandidate(added.source);
    return Ok(added.id);
  }

  /** Remove the `connection` block with `#id` as one undo step. */
  public function removeConnection(id:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeConnection(source, id) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Add a parts-list-only `bomItem` block (`sku` stored as `partNumber`) as one undo step. */
  public function addBomItem(id:String, sku:String, qty:Float, unit:String = "ea", ?description:String,
      category:String = "consumable", ?manufacturer:String, ?forOccurrence:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final added = switch ComponentAssembly.addBomItem(source, description ?? sku, sku, qty, unit, category,
      manufacturer, forOccurrence, id) {
        case Ok(result): result;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    _ = try commitCandidate(added.source);
    return Ok(added.id);
  }

  /** Remove the `bomItem` block with `#id` as one undo step. */
  public function removeBomItem(id:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeBomItem(source, id) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /**
   * Live-preview a candidate `.assembly.hxon` source string using the Manifold fast-preview mesh
   * backend for changed occurrences without dirtying `.assembly.hxon` or pushing an undo step.
   *
   * Unchanged occurrences whose `Blueprint.hash()` is already in `sessionOwnedByHash` or `blueprintCache`
   * reuse their exact OCCT handles with 0 compiles; changed occurrences use `BlueprintCompiler.compileFastPreviewMesh`
   * (zero OCCT shape allocations) and fall back to OCCT only when Manifold cannot preview a body directly.
   */
  public function previewSource(candidateSource:String, circularSegments:Int = 0):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    if (candidateSource == source) {
      if (!fastPreviewActive && previewSourceText == null) {
        lastError = null;
        return Ok(false);
      }
      cancelParameterPreview();
      return Ok(true);
    }
    if (fastPreviewActive && previewSourceText == candidateSource) {
      lastError = null;
      return Ok(false);
    }

    final evaluated = switch ComponentAssembly.open(candidateSource, registry) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      final reason = errors.join("; ");
      lastError = reason;
      return Err(reason);
    }

    final nextPreviewMeshesById = new Map<String, FastPreviewMesh>();
    final nextPreviewMeshesByHash = new Map<String, FastPreviewMesh>();
    final nextResolvedCompiledById = new Map<String, CompiledBlueprint>();
    final nextOwnedCompiledByHash = new Map<String, CompiledBlueprint>();
    final newlyCompiledOcct:Array<CompiledBlueprint> = [];
    var newlyPreviewedManifold = 0;

    for (occ in evaluated.resolved) {
      final bp = occ.blueprint;
      if (bp == null) {
        disposeList(newlyCompiledOcct);
        final reason = 'Occurrence #${occ.id} ("${occ.componentId}") produced no blueprint';
        lastError = reason;
        return Err(reason);
      }
      final key = occ.hash ?? bp.hash();

      final committedHit = lookupCommittedByHash(key, isSelfContainedBlueprint(bp));
      if (committedHit != null) {
        nextResolvedCompiledById.set(occ.id, committedHit);
        continue;
      }

      final inPassPreview = nextPreviewMeshesByHash.get(key);
      if (inPassPreview != null) {
        nextPreviewMeshesById.set(occ.id, inPassPreview);
        continue;
      }
      final prevPreview = previewMeshesByHash.get(key);
      if (prevPreview != null) {
        nextPreviewMeshesByHash.set(key, prevPreview);
        nextPreviewMeshesById.set(occ.id, prevPreview);
        continue;
      }

      final inPassOcct = nextOwnedCompiledByHash.get(key);
      if (inPassOcct != null) {
        nextResolvedCompiledById.set(occ.id, inPassOcct);
        continue;
      }
      final prevOcct = previewOwnedCompiledByHash.get(key);
      if (prevOcct != null) {
        nextOwnedCompiledByHash.set(key, prevOcct);
        nextResolvedCompiledById.set(occ.id, prevOcct);
        continue;
      }

      switch BlueprintCompiler.compileFastPreviewMeshWithRegistry(bp, registry, circularSegments, false,
        MAX_SUBASSEMBLY_DEPTH) {
        case Ok(fastMesh):
          nextPreviewMeshesByHash.set(key, fastMesh);
          nextPreviewMeshesById.set(occ.id, fastMesh);
          newlyPreviewedManifold++;
        case Err(_):
          switch BlueprintCompiler.compileWithRegistry(bp, registry, assetResolver, MAX_SUBASSEMBLY_DEPTH) {
            case Ok(compiledBp):
              nextOwnedCompiledByHash.set(key, compiledBp);
              nextResolvedCompiledById.set(occ.id, compiledBp);
              newlyCompiledOcct.push(compiledBp);
            case Err(reason):
              disposeList(newlyCompiledOcct);
              final errMsg = 'Occurrence #${occ.id} ("${occ.componentId}"): $reason';
              lastError = errMsg;
              return Err(errMsg);
          }
      }
    }

    final oldPreviewOwned = previewOwnedCompiledByHash;
    previewSourceText = candidateSource;
    previewAuthoredAssembly = evaluated;
    previewMeshesById = nextPreviewMeshesById;
    previewMeshesByHash = nextPreviewMeshesByHash;
    previewResolvedCompiledById = nextResolvedCompiledById;
    previewOwnedCompiledByHash = nextOwnedCompiledByHash;
    fastPreviewActive = true;
    fastPreviewCompileCount += newlyPreviewedManifold;
    compileCount += newlyCompiledOcct.length;
    applyActiveAssembly(evaluated);
    lastError = null;
    parameterPreviewRevision++;
    disposeUnretained(oldPreviewOwned, nextOwnedCompiledByHash);
    notifyChanged();
    return Ok(true);
  }

  /**
   * Live-preview a parameter change on a component occurrence or shared variant via Manifold fast preview
   * without dirtying `.assembly.hxon` or recording an undo step.
   */
  public function previewParameter(targetId:String, paramName:String, value:Null<Value>,
      circularSegments:Int = 0):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final baseSource = previewSourceText ?? source;
    final candidate = switch ComponentAssembly.setInput(baseSource, targetId, paramName, value) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return previewSource(candidate, circularSegments);
  }

  /**
   * Parse raw text (with physical unit conversion) and live-preview a parameter change via Manifold
   * fast preview without dirtying `.assembly.hxon` or recording an undo step.
   */
  public function previewParameterFromText(targetId:String, paramName:String, rawText:String,
      circularSegments:Int = 0):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final param = switch inspectParam(targetId, paramName) {
      case Ok(state): state;
      case Err(reason):
        setParamError(targetId, paramName, reason);
        lastError = reason;
        return Err(reason);
    };
    final parsed = switch BlueprintQuantityInput.parseParameterText(rawText, param, displayUnitSystem) {
      case Ok(val): val;
      case Err(reason):
        setParamError(targetId, paramName, reason);
        lastError = reason;
        return Err(reason);
    };
    return switch previewParameter(targetId, paramName, parsed, circularSegments) {
      case Ok(changed):
        clearParameterError(targetId, paramName);
        Ok(changed);
      case Err(reason):
        setParamError(targetId, paramName, reason);
        Err(reason);
    };
  }

  /**
   * Promote the active Manifold parameter preview into one undoable edit backed by exact OCCT B-Rep
   * solids, clearing temporary preview meshes cleanly. Returns `Ok(false)` when no preview is active.
   */
  public function commitParameterPreview(label:String = "Edit blueprint parameter"):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = previewSourceText;
    if (!fastPreviewActive || candidate == null) return Ok(false);
    if (candidate == source) {
      cancelParameterPreview();
      return Ok(false);
    }

    final built = switch evaluateAndCompile(candidate, registry, assetResolver, sessionOwnedByHash,
      previewOwnedCompiledByHash, blueprintCache, false) {
        case Ok(v): v;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };

    final before = currentSnapshot();
    source = candidate;
    final after = currentSnapshot();
    final oldPreviewOwned = clearPreviewStateOnly();
    installAuthoredAssembly(built.assembly);
    installCompiled(built, false);
    recordHistoryStep(label, before, after);
    refreshLockfileCache();
    clearLiveJointClashState();
    integrityOverlay.clear();
    lastError = null;
    revision++;
    drawingRevision++;
    parameterPreviewRevision++;
    disposeUnretained(oldPreviewOwned, built.promotedFromPreview);
    notifyIntegrityOverlayChanged();
    notifyChanged();
    return Ok(true);
  }

  /** Cancel any active Manifold parameter preview, disposing temporary preview resources and restoring `authoredAssembly`. */
  public function cancelParameterPreview():Void {
    if (!fastPreviewActive && previewSourceText == null) return;
    final oldPreviewOwned = clearPreviewStateOnly();
    disposeUnique(oldPreviewOwned);
    final base = authoredAssembly;
    if (base != null) applyActiveAssembly(base);
    lastError = null;
    parameterPreviewRevision++;
    notifyChanged();
  }

  /**
   * Edit or reset (`value == null`) a parameter on any component occurrence or shared variant as
   * one undo step. Rejects invalid candidates while preserving accepted state, geometry, and redo stack.
   */
  public function setInput(targetId:String, paramName:String, value:Null<Value>):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.setInput(source, targetId, paramName, value) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /**
   * Edit or reset (`value == null`) a host context binding on an occurrence as one undo step.
   * Rejects invalid candidates while preserving accepted state, geometry, and redo stack.
   */
  public function setHostInput(occurrenceId:String, hostName:String, value:Null<Value>):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.setHostInput(source, occurrenceId, hostName, value) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Fork a shared variant referenced by `occurrenceId` into `#newVariantId` as one undo step. */
  public function makeUnique(occurrenceId:String, newVariantId:String, label:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.makeUnique(source, occurrenceId, newVariantId, label) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Uniform inspector view across all resolved component kinds, unresolved occurrences, and variants. */
  public function inspect(targetId:String):Result<Array<AssemblyParameterState>, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    return ComponentAssembly.inspect(current, targetId);
  }

  /** Inspect one parameter on a component occurrence or variant. */
  public function inspectParam(targetId:String, paramName:String):Result<AssemblyParameterState, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    return ComponentAssembly.inspectParam(current, targetId, paramName);
  }

  /** Current `ComponentLockfile.verify` result against the attached lockfile, or null if none is attached. */
  public function lockfileStatus():Null<LockfileVerification> {
    _ = revision;
    return closed || assembly == null ? null : cachedLockVerification;
  }

  /** Whether a lockfile rollback action is currently meaningful (either post-upgrade or drifted version). */
  public function canRollbackLockfile():Bool {
    _ = revision;
    if (closed || assembly == null) return false;
    if (previousLockfileSource != null) return true;
    final status = cachedLockVerification;
    return status != null && !status.clean && status.findingsOf(VersionMismatch).length > 0;
  }

  /** Deterministically capture a canonical `.lock.hxon` for the current evaluated assembly as one undo step. */
  public function captureLockfile():Result<String, String> {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final captured = switch ComponentLockfile.capture(current) {
      case Ok(text): text;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final before = currentSnapshot();
    if (lockfileSource != null && lockfileSource != captured) previousLockfileSource = lockfileSource;
    lockfileSource = captured;
    final after = currentSnapshot();
    recordHistoryStep("Capture lockfile", before, after);
    refreshLockfileCache();
    lastError = null;
    revision++;
    notifyChanged();
    return Ok(captured);
  }

  /**
   * Explicitly upgrade a component (or all drifted packages/hashes when `componentId == null`) and
   * re-pin the lockfile as one undoable, saveable session transition.
   */
  public function upgradeLockfile(?componentId:String, ?targetVersion:String):Result<LockTransition, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final currentLock = lockfileSource;
    if (currentLock == null) {
      final reason = "No lockfile attached; capture a lockfile first";
      lastError = reason;
      return Err(reason);
    }

    if (componentId != null && componentId.trim() != "") {
      final transition = switch BlueprintLockfileController.singleComponentUpgrade(source, currentLock, registry,
        componentId, targetVersion) {
          case Ok(tr): tr;
          case Err(reason):
            lastError = reason;
            return Err(reason);
        };
      _ = try commitTransition(transition.assemblySource, transition.lockSource, currentLock);
      return Ok(transition);
    }

    final status = cachedLockVerification;
    if (status != null && status.clean) {
      final unchanged = [for (occ in current.resolved) occ.id];
      unchanged.sort((a, b) -> std.Comparison.compare(a, b));
      return Ok(new LockTransition(source, currentLock, "", "", [], unchanged));
    }

    final prepared = switch BlueprintLockfileController.prepareBulkUpgrade(source, currentLock, registry, status) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };

    final built = switch evaluateAndCompile(prepared.workingSource, registry, assetResolver, sessionOwnedByHash, null,
      blueprintCache, false) {
        case Ok(v): v;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    final capturedLock = switch ComponentLockfile.capture(built.assembly) {
      case Ok(text): text;
      case Err(reason):
        disposeUnique(built.newlyCompiledByHash);
        lastError = reason;
        return Err(reason);
    };

    final diff = BlueprintLockfileController.diffOccurrences(prepared.prevLockData, built.assembly);
    final before = currentSnapshot();
    previousLockfileSource = currentLock;
    source = prepared.workingSource;
    lockfileSource = capturedLock;
    final after = currentSnapshot();
    final oldPreviewOwned = clearPreviewStateOnly();
    installAuthoredAssembly(built.assembly);
    installCompiled(built, false);
    recordHistoryStep("Upgrade lockfile", before, after);
    refreshLockfileCache();
    lastError = null;
    revision++;
    drawingRevision++;
    parameterPreviewRevision++;
    disposeUnique(oldPreviewOwned);
    notifyChanged();
    return Ok(new LockTransition(prepared.workingSource, capturedLock, prepared.previousVersion,
      prepared.nextVersion, diff.changed, diff.unchanged));
  }

  /**
   * Explicitly roll back a component (or drifted/upgraded components) to a prior pinned lockfile,
   * verifying exact `blueprintSha256` reproduction as one undoable, saveable session transition.
   */
  public function rollbackLockfile(?componentId:String, ?targetLockSource:String):Result<LockTransition, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");

    final planned = switch BlueprintLockfileController.computeRollback(source, current, registry,
      cachedLockVerification, lockfileSource, previousLockfileSource, componentId, targetLockSource) {
        case Ok(v): v;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    _ = try commitTransition(planned.transition.assemblySource, planned.transition.lockSource,
      planned.nextPreviousLock);
    return Ok(planned.transition);
  }

  /** Resolve an occurrence's local port pose (`DatumFrame` first, falling back to compiled `TopologyAnchor` ports). */
  public function resolvePortLocalPose(occ:ResolvedOccurrence, portName:String):Null<BlueprintPose> {
    final port = occ.blueprint?.port(portName);
    if (port != null) {
      if (port.anchor is DatumFrame(pose)) return pose;
    }
    return compiled(occ.id)?.port(portName)?.pose;
  }

  /** Resolve an occurrence's world-space port pose (`occ.pose * localPose`), or null if unresolved. */
  public function resolvePortWorldPose(occ:ResolvedOccurrence, portName:String):Null<BlueprintPose> {
    final local = resolvePortLocalPose(occ, portName);
    return local == null ? null : occ.pose.compose(local);
  }

  /** Collect all resolved local port poses for `occ` (compiled `TopologyAnchor` ports overlaid with live `DatumFrame` ports). */
  public function resolvePortPosesForOccurrence(occ:ResolvedOccurrence):Map<String, BlueprintPose> {
    final out = new Map<String, BlueprintPose>();
    final comp = compiled(occ.id);
    if (comp != null) {
      for (portName => resolvedPort in comp.ports) {
        out.set(portName, resolvedPort.pose);
      }
    }
    final bp = occ.blueprint;
    if (bp != null) {
      for (bpPort in bp.ports) {
        if (bpPort.anchor is DatumFrame(pose)) {
          out.set(bpPort.name, pose);
        }
      }
    }
    return out;
  }

  /** Run on-demand `BlueprintIntegrity` checks (rest overlaps + fixed-mate contacts) for the active revision. */
  public function runIntegrityCheck(?options:BlueprintIntegrityOptions):Result<BlueprintIntegrityReport, String> {
    if (fastPreviewActive || previewSourceText != null) cancelParameterPreview();
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final opts = resolveIntegrityOptions(options);
    final report = allOccurrencesCompiled(current)
      ? BlueprintIntegrity.checkCompiled(current, compiledById, opts)
      : BlueprintIntegrity.check(current, registry, opts);
    integrityState = {revision: revision, report: report};
    clearLiveJointClashState();
    if (report.isOk()) integrityOverlay.clear();
    else integrityOverlay.updateFromReport(this, report);
    integrityRevision++;
    authoringToolRevision++;
    notifyIntegrityOverlayChanged();
    return Ok(report);
  }

  /**
   * Run an on-demand `BlueprintIntegrity` kinematic sweep across all limited kinematic mates,
   * reusing the session's already-compiled OCCT solids via `BlueprintIntegrity.checkSweepCompiled`
   * when available so no redundant OCCT compilations occur.
   */
  public function runIntegritySweep(?samplesPerJoint:Int = 3,
      ?options:BlueprintIntegrityOptions):Result<BlueprintSweepReport, String> {
    if (fastPreviewActive || previewSourceText != null) cancelParameterPreview();
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final opts = resolveIntegrityOptions(options);
    return allOccurrencesCompiled(current)
      ? BlueprintIntegrity.checkSweepCompiled(current, registry, compiledById, samplesPerJoint, opts)
      : BlueprintIntegrity.checkSweep(current, registry, samplesPerJoint, opts);
  }

  function resolveIntegrityOptions(options:Null<BlueprintIntegrityOptions>):BlueprintIntegrityOptions {
    if (options == null) return {assetResolver: assetResolver, cache: blueprintCache};
    if ((options.assetResolver == null && assetResolver != null) || options.cache == null) {
      return {
        contactTolerance: options.contactTolerance,
        overlapLimit: options.overlapLimit,
        meshOverlapLimit: options.meshOverlapLimit,
        floorZ: options.floorZ,
        allowedInterfaces: options.allowedInterfaces,
        assetResolver: options.assetResolver ?? assetResolver,
        maxDepth: options.maxDepth,
        cache: options.cache ?? blueprintCache
      };
    }
    return options;
  }

  function allOccurrencesCompiled(current:EvaluatedAssembly):Bool {
    for (occ in current.resolved) {
      if (!compiledById.exists(occ.id)) return false;
    }
    return true;
  }

  /** Last integrity report for the current accepted revision, or null if unchecked or stale after an edit. */
  public function lastIntegrityReport():Null<BlueprintIntegrityReport> {
    _ = revision;
    _ = integrityRevision;
    final held = integrityState;
    return (held == null || closed || assembly == null || held.revision != revision) ? null : held.report;
  }

  /** Discard any cached integrity report without modifying the assembly. */
  public function clearIntegrityReport():Void {
    final hadOverlay = integrityOverlay.active || integrityOverlay.hasIssues() || liveJointCheckActive;
    if (integrityState == null && !hadOverlay) return;
    integrityState = null;
    clearLiveJointClashState();
    integrityOverlay.clear();
    integrityRevision++;
    authoringToolRevision++;
    notifyIntegrityOverlayChanged();
  }

  /** Undo the previous accepted edit, restoring exact source, lockfile, blueprint hashes, and compiled solids. */
  public function undo():Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    if (!history.canUndo) return Ok(false);
    try {
      return Ok(history.undo());
    } catch (error:Exception) {
      lastError = error.message;
      return Err(error.message);
    }
  }

  /** Redo the most recently undone edit, restoring exact source, lockfile, blueprint hashes, and compiled solids. */
  public function redo():Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    if (!history.canRedo) return Ok(false);
    try {
      return Ok(history.redo());
    } catch (error:Exception) {
      lastError = error.message;
      return Err(error.message);
    }
  }

  function restoreSnapshot(target:SessionSnapshot):Void {
    if (target.source == source) {
      final oldPreviewOwned = clearPreviewStateOnly();
      disposeUnique(oldPreviewOwned);
      if (authoredAssembly != null) applyActiveAssembly(authoredAssembly);
      lockfileSource = target.lockfileSource;
      previousLockfileSource = target.previousLockfileSource;
      clearAllParameterErrors();
      refreshLockfileCache();
      lastError = null;
      revision++;
      parameterPreviewRevision++;
      notifyChanged();
      return;
    }
    final built = switch evaluateAndCompile(target.source, registry, assetResolver, sessionOwnedByHash, null,
      blueprintCache, false) {
        case Ok(v): v;
        case Err(reason):
          lastError = reason;
          throw new Exception(reason);
      };
    final oldPreviewOwned = clearPreviewStateOnly();
    source = target.source;
    lockfileSource = target.lockfileSource;
    previousLockfileSource = target.previousLockfileSource;
    installAuthoredAssembly(built.assembly);
    installCompiled(built, false);
    clearAllParameterErrors();
    refreshLockfileCache();
    clearLiveJointClashState();
    integrityOverlay.clear();
    lastError = null;
    revision++;
    drawingRevision++;
    parameterPreviewRevision++;
    disposeUnique(oldPreviewOwned);
    notifyIntegrityOverlayChanged();
    notifyChanged();
  }

  function recordHistoryStep(label:String, before:SessionSnapshot, after:SessionSnapshot):Void {
    final bytes = before.source.byteLength() + after.source.byteLength()
      + (before.lockfileSource == null ? 0 : before.lockfileSource.byteLength())
      + (after.lockfileSource == null ? 0 : after.lockfileSource.byteLength());
    history.record(new EditOperation(label, () -> restoreSnapshot(after), () -> restoreSnapshot(before),
      estimatedRetainedBytes: bytes));
  }

  /**
   * Reload an externally edited `.assembly.hxon` source string from disk against `nextRegistry`,
   * atomically swapping the evaluated assembly and compiled solids in-place while preserving the
   * live viewport/session. Leaves existing state untouched if the external edit does not validate.
   */
  public function reloadExternal(diskSource:String, nextRegistry:ComponentRegistry,
      ?nextAssetResolver:(String) -> Result<String, String>):Result<EvaluatedAssembly, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final scoped = nextRegistry.fork();
    final resolver = nextAssetResolver ?? assetResolver;
    final built = switch evaluateAndCompile(diskSource, scoped, resolver, null, null, blueprintCache, true) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldPreviewOwned = clearPreviewStateOnly();
    registry = scoped;
    assetResolver = resolver;
    source = diskSource;
    savedSource = diskSource;
    history.clear();
    authoredAssembly = built.assembly;
    assembly = built.assembly;
    jointOverrides = new Map();
    parameterErrors = new Map();
    installCompiled(built, true);
    refreshLockfileCache();
    lastError = null;
    revision++;
    drawingRevision++;
    integrityState = null;
    clearLiveJointClashState();
    integrityOverlay.clear();
    portSnapTool.cancel();
    jointGizmo.reset();
    integrityRevision++;
    jointPreviewRevision++;
    parameterPreviewRevision++;
    parameterErrorRevision++;
    disposeUnique(oldPreviewOwned);
    notifyIntegrityOverlayChanged();
    notifyChanged();
    return Ok(built.assembly);
  }

  /**
   * Re-evaluate and recompile the current accepted source against `nextRegistry` (e.g. after
   * installing a previously missing package), preserving all edits and undo/redo history.
   */
  public function retryWithRegistry(nextRegistry:ComponentRegistry,
      ?nextAssetResolver:(String) -> Result<String, String>):Result<EvaluatedAssembly, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final scoped = nextRegistry.fork();
    final resolver = nextAssetResolver ?? assetResolver;
    final built = switch evaluateAndCompile(source, scoped, resolver, null, null, blueprintCache, true) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldPreviewOwned = clearPreviewStateOnly();
    registry = scoped;
    assetResolver = resolver;
    installAuthoredAssembly(built.assembly);
    installCompiled(built, true);
    refreshLockfileCache();
    lastError = null;
    revision++;
    drawingRevision++;
    parameterPreviewRevision++;
    disposeUnique(oldPreviewOwned);
    notifyChanged();
    return Ok(built.assembly);
  }

  /** Active Manifold fast-preview mesh for `occurrenceId` during live parameter drag, or null. */
  public function previewMesh(occurrenceId:String):Null<FastPreviewMesh> {
    _ = revision;
    _ = parameterPreviewRevision;
    return previewMeshesById.get(occurrenceId);
  }

  /** Materialized CadKit solid and resolved 3D `ResolvedPort` frames for `occurrenceId`, or null. */
  @:borrowed public function compiled(occurrenceId:String):Null<CompiledBlueprint> {
    _ = revision;
    _ = parameterPreviewRevision;
    if (fastPreviewActive) {
      final resolved = previewResolvedCompiledById.get(occurrenceId);
      if (resolved != null) return resolved;
    }
    return compiledById.get(occurrenceId);
  }

  /**
   * Committed exact OCCT solid and resolved 3D `ResolvedPort` frames for `occurrenceId`, or null.
   * Ignores transient Manifold preview state and subscribes only to `drawingRevision`.
   */
  @:borrowed public function committedCompiled(occurrenceId:String):Null<CompiledBlueprint> {
    _ = drawingRevision;
    return closed ? null : compiledById.get(occurrenceId);
  }

  /** Sorted occurrence IDs currently materialized in this session. */
  public function compiledIds():Array<String> {
    _ = revision;
    final ids = [for (id in compiledById.keys()) id];
    ids.sort((a, b) -> std.Comparison.compare(a, b));
    return ids;
  }

  /** Sorted unique `Blueprint.hash()` content hashes currently referenced by materialized occurrences in this session. */
  public function activeBlueprintHashes():Array<String> {
    _ = revision;
    final seen = new Map<String, Bool>();
    final out:Array<String> = [];
    for (compiled in compiledById) {
      final hash = compiled.blueprintHash;
      if (hash != "" && !seen.exists(hash)) {
        seen.set(hash, true);
        out.push(hash);
      }
    }
    out.sort((a, b) -> std.Comparison.compare(a, b));
    return out;
  }

  public function occurrence(occurrenceId:String):Null<ResolvedOccurrence> return assembly?.occurrence(occurrenceId);

  public function unresolvedOccurrence(occurrenceId:String):Null<UnresolvedOccurrence>
    return assembly?.unresolvedOccurrence(occurrenceId);

  public function variant(variantId:String):Null<AssemblyVariant> return assembly?.variant(variantId);

  public function clearError():Void {
    lastError = null;
  }

  /** Clear the last production export status banner. */
  public function clearExportStatus():Void {
    if (lastExportStatus == null) return;
    lastExportStatus = null;
    exportRevision++;
  }

  /** Export the open assembly to an exact world-space OCCT B-Rep STEP file. */
  public function exportStep(outputPath:String):Result<BlueprintExportSummary, String> {
    return runExport(() -> BlueprintAssemblyExporter.exportStep(this, outputPath),
      s -> 'Exported STEP (${s.occurrenceCount} parts, ${s.byteSize} B) -> ${s.outputPath}');
  }

  /** Export the open assembly to a world-space binary STL triangle mesh file. */
  public function exportStl(outputPath:String, ?linearDeflection:Float):Result<BlueprintExportSummary, String> {
    return runExport(() -> BlueprintAssemblyExporter.exportStl(this, outputPath, linearDeflection),
      s -> 'Exported STL (${s.triangleCount} triangles, ${s.byteSize} B) -> ${s.outputPath}');
  }

  /** Export deterministic schema-v1 BOM JSON (`machinekit.bom` v1). */
  public function exportBomJson(outputPath:String):Result<BlueprintExportSummary, String> {
    return runExport(() -> BlueprintAssemblyExporter.exportBomJson(this, outputPath),
      s -> 'Exported BOM JSON (${s.bomLineCount} lines) -> ${s.outputPath}');
  }

  /** Export clean RFC-4180 BOM CSV. */
  public function exportBomCsv(outputPath:String):Result<BlueprintExportSummary, String> {
    return runExport(() -> BlueprintAssemblyExporter.exportBomCsv(this, outputPath),
      s -> 'Exported BOM CSV (${s.bomLineCount} lines) -> ${s.outputPath}');
  }

  /** Export a MuJoCo MJCF `.xml` simulation model compiled with OCCT-measured bounds and resolved ports. */
  public function exportMjcf(outputPath:String,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintExportSummary, String> {
    return runExport(() -> BlueprintAssemblyExporter.exportMjcf(this, outputPath, precompiledSimModel),
      s -> 'Exported MJCF (${s.bodyCount} bodies, ${s.jointCount} joints) -> ${s.outputPath}');
  }

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as physical-size SVG. */
  public function exportDrawingSvg(outputPath:String):Result<BlueprintExportSummary, String> {
    return runExport(() -> BlueprintAssemblyExporter.exportDrawingSvg(this, outputPath),
      s -> 'Exported Drawing SVG (${s.bomLineCount} BOM lines, ${s.byteSize} B) -> ${s.outputPath}');
  }

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as vector PDF/A-2b. */
  public function exportDrawingPdf(outputPath:String):Result<BlueprintExportSummary, String> {
    return runExport(() -> BlueprintAssemblyExporter.exportDrawingPdf(this, outputPath),
      s -> 'Exported Drawing PDF (${s.bomLineCount} BOM lines, ${s.byteSize} B) -> ${s.outputPath}');
  }

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as AutoCAD R12 DXF. */
  public function exportDrawingDxf(outputPath:String):Result<BlueprintExportSummary, String> {
    return runExport(() -> BlueprintAssemblyExporter.exportDrawingDxf(this, outputPath),
      s -> 'Exported Drawing DXF (${s.bomLineCount} BOM lines, ${s.byteSize} B) -> ${s.outputPath}');
  }

  /**
   * Export all 8 production files (`STEP`, `STL`, `BOM JSON`, `BOM CSV`, `MJCF XML`,
   * `Drawing PDF`, `Drawing SVG`, and `Drawing DXF`) into `outputDir`.
   */
  public function exportProductionBundle(outputDir:String, ?linearDeflection:Float,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintBundleExportSummary, String> {
    if (closed || assembly == null) return failBundleExport("No open blueprint assembly");
    if (fastPreviewActive || previewSourceText != null) cancelParameterPreview();
    return switch BlueprintAssemblyExporter.exportBundle(this, outputDir, linearDeflection, precompiledSimModel) {
      case Ok(bundle):
        lastError = null;
        lastExportStatus = 'Exported 8 production files (${bundle.slug}) -> ${bundle.outputDir}';
        exportRevision++;
        Ok(bundle);
      case Err(reason):
        failBundleExport(reason);
    };
  }

  /** Record the outcome of an externally driven production drawing export on the UI thread. */
  public function recordExportOutcome(result:Result<BlueprintExportSummary, String>):Void {
    switch result {
      case Ok(summary):
        lastError = null;
        lastExportStatus =
          'Exported ${summary.format.toUpperCase()} (${summary.bomLineCount} BOM lines, ${summary.byteSize} B) -> ${summary.outputPath}';
        exportRevision++;
      case Err(reason):
        lastError = reason;
        lastExportStatus = 'Export failed: $reason';
        exportRevision++;
    }
  }

  function runExport(action:() -> Result<BlueprintExportSummary, String>,
      describe:(BlueprintExportSummary) -> String):Result<BlueprintExportSummary, String> {
    if (closed || assembly == null) return failExport("No open blueprint assembly");
    if (fastPreviewActive || previewSourceText != null) cancelParameterPreview();
    return switch action() {
      case Ok(summary):
        lastError = null;
        lastExportStatus = describe(summary);
        exportRevision++;
        Ok(summary);
      case Err(reason):
        failExport(reason);
    };
  }

  function failExport(reason:String):Result<BlueprintExportSummary, String> {
    lastError = reason;
    lastExportStatus = 'Export failed: $reason';
    exportRevision++;
    return Err(reason);
  }

  function failBundleExport(reason:String):Result<BlueprintBundleExportSummary, String> {
    lastError = reason;
    lastExportStatus = 'Export failed: $reason';
    exportRevision++;
    return Err(reason);
  }

  /** Cleanly dispose all compiled OCCT handles and release session state. Safe to call repeatedly. */
  public function close():Void {
    onChanged = null;
    onIntegrityOverlayChanged = null;
    final oldSessionOwned = sessionOwnedByHash;
    final oldPreviewOwned = clearPreviewStateOnly();
    compiledById = new Map();
    sessionOwnedByHash = new Map();
    releaseAllCachePins();
    disposeUnique(oldSessionOwned);
    disposeUnique(oldPreviewOwned);
    if (ownsBlueprintCache) blueprintCache.close();
    history.clear();
    authoredAssembly = null;
    assembly = null;
    jointOverrides = new Map();
    parameterErrors = new Map();
    snapFromPort = null;
    snapToPort = null;
    lockfileSource = null;
    savedLockfileSource = null;
    previousLockfileSource = null;
    cachedLockVerification = null;
    lockfileError = null;
    integrityState = null;
    clearLiveJointClashState();
    integrityOverlay.clear();
    portSnapTool.cancel();
    jointGizmo.reset();
    lastExportStatus = null;
    lastError = null;
    closed = true;
    revision++;
    drawingRevision++;
    integrityRevision++;
    jointPreviewRevision++;
    parameterPreviewRevision++;
    parameterErrorRevision++;
    authoringToolRevision++;
    exportRevision++;
  }

  public function dispose():Void close();

  function currentSnapshot():SessionSnapshot {
    return {
      source: source,
      lockfileSource: lockfileSource,
      previousLockfileSource: previousLockfileSource
    };
  }

  function refreshLockfileCache():Void {
    final current = authoredAssembly ?? assembly;
    final content = lockfileSource;
    if (current == null || content == null) {
      cachedLockVerification = null;
      lockfileError = null;
      return;
    }
    switch ComponentLockfile.verify(current, content) {
      case Ok(verification):
        cachedLockVerification = verification;
        lockfileError = null;
      case Err(reason):
        cachedLockVerification = null;
        lockfileError = reason;
    }
  }

  function lookupCommittedByHash(hash:String, selfContained:Bool):Null<CompiledBlueprint> {
    final owned = sessionOwnedByHash.get(hash);
    if (owned != null) return owned;
    if (selfContained || ownsBlueprintCache) {
      final cached = blueprintCache.get(hash);
      if (cached != null) return cached.borrowCompiled();
    } else {
      for (compiled in compiledById) {
        if (compiled.blueprintHash == hash) return compiled;
      }
    }
    return null;
  }

  function installCompiled(built:CompiledRevision, registryChanged:Bool, resetCompileCount:Bool = false):Void {
    final oldSessionOwned = sessionOwnedByHash;
    final nextSessionOwned = new Map<String, CompiledBlueprint>();
    final nextById = built.compiledById;
    final retainedHashes = new Map<String, Bool>();

    // Track active hashes and retain any previously session-owned handles still referenced by this revision.
    for (compiled in nextById) {
      final hash = compiled.blueprintHash;
      retainedHashes.set(hash, true);
      if (oldSessionOwned.get(hash) == compiled) nextSessionOwned.set(hash, compiled);
    }

    function absorbEntry(hash:String, compiled:CompiledBlueprint):Void {
      final isNonSelfContained = built.nonSelfContainedHashes.exists(hash);
      if (!ownsBlueprintCache && registryChanged && isNonSelfContained && blueprintCache.contains(hash)) {
        nextSessionOwned.set(hash, compiled);
        return;
      }
      final canonical = blueprintCache.absorb(hash, compiled, ownsBlueprintCache).borrowCompiled();
      if (canonical != compiled) {
        for (occId => occCompiled in nextById) {
          if (occCompiled == compiled) nextById.set(occId, canonical);
        }
      }
    }

    for (hash => compiled in built.newlyCompiledByHash) absorbEntry(hash, compiled);
    for (hash => compiled in built.promotedFromPreview) absorbEntry(hash, compiled);
    blueprintCache.recordHits(built.cacheHits);

    compiledById = nextById;
    sessionOwnedByHash = nextSessionOwned;
    compileCount = resetCompileCount ? built.newlyCompiledCount : (compileCount + built.newlyCompiledCount);

    if (ownsBlueprintCache) _ = blueprintCache.retainHashes(retainedHashes);
    else syncCachePins(retainedHashes);
    disposeUnretained(oldSessionOwned, sessionOwnedByHash);
  }

  function syncCachePins(activeHashes:Map<String, Bool>):Void {
    final nextPinned = new Map<String, Bool>();
    for (hash in activeHashes.keys()) {
      if (sessionOwnedByHash.exists(hash) || !blueprintCache.contains(hash)) continue;
      nextPinned.set(hash, true);
      if (!pinnedCacheHashes.exists(hash)) blueprintCache.pin(hash);
    }
    for (hash in pinnedCacheHashes.keys()) {
      if (!nextPinned.exists(hash)) blueprintCache.unpin(hash);
    }
    pinnedCacheHashes = nextPinned;
  }

  function releaseAllCachePins():Void {
    if (!ownsBlueprintCache && !blueprintCache.closed) {
      for (hash in pinnedCacheHashes.keys()) blueprintCache.unpin(hash);
    }
    pinnedCacheHashes = new Map();
  }

  function clearPreviewStateOnly():Map<String, CompiledBlueprint> {
    final owned = previewOwnedCompiledByHash;
    previewSourceText = null;
    previewAuthoredAssembly = null;
    previewMeshesById = new Map();
    previewMeshesByHash = new Map();
    previewResolvedCompiledById = new Map();
    previewOwnedCompiledByHash = new Map();
    fastPreviewActive = false;
    return owned;
  }

  function commitTransition(candidateSource:String, nextLockSource:Null<String>,
      nextPreviousLock:Null<String>):Result<Bool, String> {
    final built = switch evaluateAndCompile(candidateSource, registry, assetResolver, sessionOwnedByHash, null,
      blueprintCache, false) {
        case Ok(v): v;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    final before = currentSnapshot();
    source = candidateSource;
    lockfileSource = nextLockSource;
    previousLockfileSource = nextPreviousLock;
    final after = currentSnapshot();
    final oldPreviewOwned = clearPreviewStateOnly();
    installAuthoredAssembly(built.assembly);
    installCompiled(built, false);
    recordHistoryStep("Blueprint assembly transition", before, after);
    refreshLockfileCache();
    clearLiveJointClashState();
    integrityOverlay.clear();
    lastError = null;
    revision++;
    drawingRevision++;
    parameterPreviewRevision++;
    disposeUnique(oldPreviewOwned);
    notifyIntegrityOverlayChanged();
    notifyChanged();
    return Ok(true);
  }

  function notifyChanged():Void {
    final cb = onChanged;
    if (cb != null) cb();
  }

  function notifyIntegrityOverlayChanged():Void {
    final cb = onIntegrityOverlayChanged;
    if (cb != null) cb();
  }

  function commitCandidate(candidateSource:String):Result<Bool, String> {
    if (candidateSource == source) {
      if (fastPreviewActive || previewSourceText != null) {
        cancelParameterPreview();
        return Ok(true);
      }
      lastError = null;
      return Ok(false);
    }
    final built = switch evaluateAndCompile(candidateSource, registry, assetResolver, sessionOwnedByHash, null,
      blueprintCache, false) {
        case Ok(v): v;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    final before = currentSnapshot();
    source = candidateSource;
    final after = currentSnapshot();
    final oldPreviewOwned = clearPreviewStateOnly();
    installAuthoredAssembly(built.assembly);
    installCompiled(built, false);
    recordHistoryStep("Edit blueprint assembly", before, after);
    refreshLockfileCache();
    clearLiveJointClashState();
    integrityOverlay.clear();
    lastError = null;
    revision++;
    drawingRevision++;
    parameterPreviewRevision++;
    disposeUnique(oldPreviewOwned);
    notifyIntegrityOverlayChanged();
    notifyChanged();
    return Ok(true);
  }

  function installAuthoredAssembly(nextAuthored:EvaluatedAssembly):Void {
    authoredAssembly = nextAuthored;
    applyActiveAssembly(nextAuthored);
  }

  function applyActiveAssembly(base:EvaluatedAssembly):Void {
    final pruned = BlueprintJointPreview.pruneOverrides(base, jointOverrides);
    jointOverrides = pruned.pruned;
    if (pruned.count == 0) {
      assembly = base;
    } else {
      switch base.withJointValues(pruned.pruned, registry) {
        case Ok(previewed): assembly = previewed;
        case Err(_):
          jointOverrides = new Map();
          assembly = base;
      }
    }
  }

  function applyJointOverrides(base:EvaluatedAssembly, nextOverrides:Map<String, Float>):Result<Void, String> {
    final unchanged = sameFloatMap(jointOverrides, nextOverrides);
    var hasAny = false;
    for (_ in nextOverrides.keys()) {
      hasAny = true;
      break;
    }
    final nextAssembly = if (!hasAny) {
      base;
    } else {
      switch base.withJointValues(nextOverrides, registry) {
        case Ok(previewed): previewed;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      }
    };
    jointOverrides = nextOverrides;
    assembly = nextAssembly;
    lastError = null;
    jointPreviewRevision++;
    if (liveJointClashCheck && (!unchanged || !liveJointCheckActive)) {
      runLiveJointClashCheck(nextAssembly);
    }
    notifyChanged();
    return Ok();
  }

  function runLiveJointClashCheck(targetAssembly:EvaluatedAssembly, notify:Bool = true):Void {
    if (closed || fastPreviewActive || !allOccurrencesCompiled(targetAssembly)) return;
    final report = BlueprintIntegrity.checkCompiled(targetAssembly, compiledById, resolveIntegrityOptions(null));
    var maxOverlap = 0.0;
    for (ov in report.overlaps) {
      if (Math.isFinite(ov.volume) && ov.volume > maxOverlap) maxOverlap = ov.volume;
    }
    liveJointClashCount = report.overlaps.length;
    liveJointMaxOverlapMm3 = maxOverlap;
    liveJointCheckActive = true;
    if (report.overlaps.length > 0) integrityOverlay.updateFromReport(this, report, false);
    else integrityOverlay.clear();
    if (notify) {
      integrityRevision++;
      authoringToolRevision++;
      notifyIntegrityOverlayChanged();
    }
  }

  function clearLiveJointClashState():Void {
    liveJointClashCount = 0;
    liveJointMaxOverlapMm3 = 0.0;
    liveJointCheckActive = false;
  }

  static function sameFloatMap(a:Map<String, Float>, b:Map<String, Float>):Bool {
    var countA = 0;
    for (k => v in a) {
      countA++;
      final bv = b.get(k);
      if (bv == null || Math.abs(v - bv) > 1e-9) return false;
    }
    var countB = 0;
    for (_ in b.keys()) countB++;
    return countA == countB;
  }

  function setParamError(targetId:String, paramName:String, message:String):Void {
    parameterErrors.set(paramErrorKey(targetId, paramName), message);
    parameterErrorRevision++;
  }

  static function paramErrorKey(targetId:String, paramName:String):String return '$targetId:$paramName';

  static function isSelfContainedBlueprint(bp:Blueprint):Bool {
    return switch bp.body {
      case FeatureGraph(_), HxonPart(_, _, _): true;
      case PinnedAsset(_, _, _), SubAssembly(_): false;
    };
  }

  static function evaluateAndCompile(candidateSource:String, reg:ComponentRegistry,
      resolver:Null<(String) -> Result<String, String>>, sessionOwned:Null<Map<String, CompiledBlueprint>>,
      previewOwnedByHash:Null<Map<String, CompiledBlueprint>>, cache:CompiledBlueprintCache,
      registryChanged:Bool):Result<CompiledRevision, String> {
    final evaluated = try ComponentAssembly.open(candidateSource, reg);
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      return Err(errors.join("; "));
    }
    final compiledById = new Map<String, CompiledBlueprint>();
    final inRevisionByHash = new Map<String, CompiledBlueprint>();
    final newlyCompiledByHash = new Map<String, CompiledBlueprint>();
    final promotedFromPreview = new Map<String, CompiledBlueprint>();
    final nonSelfContainedHashes = new Map<String, Bool>();
    var newlyCompiledCount = 0;
    var cacheHits = 0;
    for (occ in evaluated.resolved) {
      final bp = occ.blueprint;
      if (bp == null) {
        disposeUnique(newlyCompiledByHash);
        return Err('Occurrence #${occ.id} ("${occ.componentId}") produced no blueprint');
      }
      final key = occ.hash ?? bp.hash();
      final inRevision = inRevisionByHash.get(key);
      if (inRevision != null) {
        compiledById.set(occ.id, inRevision);
        continue;
      }
      final selfContained = isSelfContainedBlueprint(bp);
      if (!registryChanged || selfContained) {
        if (!registryChanged && sessionOwned != null) {
          final owned = sessionOwned.get(key);
          if (owned != null) {
            inRevisionByHash.set(key, owned);
            compiledById.set(occ.id, owned);
            continue;
          }
        }
        final cached = cache.get(key);
        if (cached != null) {
          final borrowed = cached.borrowCompiled();
          inRevisionByHash.set(key, borrowed);
          compiledById.set(occ.id, borrowed);
          cacheHits++;
          continue;
        }
        if (previewOwnedByHash != null) {
          final promoted = previewOwnedByHash.get(key);
          if (promoted != null) {
            inRevisionByHash.set(key, promoted);
            compiledById.set(occ.id, promoted);
            promotedFromPreview.set(key, promoted);
            if (!selfContained) nonSelfContainedHashes.set(key, true);
            continue;
          }
        }
      }
      switch BlueprintCompiler.compileWithRegistry(bp, reg, resolver, MAX_SUBASSEMBLY_DEPTH, cache) {
        case Ok(compiledBp):
          inRevisionByHash.set(key, compiledBp);
          compiledById.set(occ.id, compiledBp);
          newlyCompiledByHash.set(key, compiledBp);
          if (!selfContained) nonSelfContainedHashes.set(key, true);
          newlyCompiledCount++;
        case Err(reason):
          disposeUnique(newlyCompiledByHash);
          return Err('Occurrence #${occ.id} ("${occ.componentId}"): $reason');
      }
    }
    return Ok({
      assembly: evaluated,
      compiledById: compiledById,
      newlyCompiledByHash: newlyCompiledByHash,
      promotedFromPreview: promotedFromPreview,
      nonSelfContainedHashes: nonSelfContainedHashes,
      newlyCompiledCount: newlyCompiledCount,
      cacheHits: cacheHits
    });
  }

  static function disposeList(list:Array<CompiledBlueprint>):Void {
    for (compiled in list) compiled.close();
  }

  static function disposeUnique(byHash:Map<String, CompiledBlueprint>):Void {
    for (compiled in byHash) compiled.close();
  }

  static function disposeUnretained(oldByHash:Map<String, CompiledBlueprint>,
      retainedByHash:Map<String, CompiledBlueprint>):Void {
    for (hash => compiled in oldByHash) {
      if (retainedByHash.get(hash) != compiled) compiled.close();
    }
  }
}
