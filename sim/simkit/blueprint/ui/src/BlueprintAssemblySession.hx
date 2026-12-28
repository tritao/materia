package simkit.blueprint.ui;

import app.core.hxon.HxonCodeState;
import app.core.hxon.HxonSourceLinks.HxonSourceLocation;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import cadkit.parametric.AssetStore;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.BlueprintCompiler.FastPreviewMesh;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityReport;
import cadkit.parametric.BlueprintIntegrity.BlueprintSweepReport;
import cadkit.parametric.CompiledBlueprintCache;
import cadkit.parametric.DocumentHxon;
import cadkit.ui.HxonDocumentSession;
import cadkit.ui.MechanicalDrawingSession.DrawingAssemblySource;
import cadkit.ui.MechanicalDrawingSession.DrawingDetailPartInput;
import cadkit.ui.MechanicalDrawingSession.DrawingSourceSnapshot;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import componentkit.MassBudget.AssemblyMassSummary;
import componentkit.commands.BuiltinBlueprints;
import componentkit.commands.ExtensionCatalog;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditHistory.EditOperation;
import materia.extensions.MateriaExtensions;
import projectkit.authoring.AssemblyMassEvaluator;
import projectkit.authoring.BlueprintLockfileController;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.AssemblyPatternOptions;
import projectkit.authoring.ComponentAssembly.AssemblyVariant;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.InsertComponentOptions;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import projectkit.authoring.ComponentAssembly.UnresolvedOccurrence;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ComponentLockfile.LockTransition;
import projectkit.authoring.ComponentLockfile.LockVerification;
import projectkit.authoring.ComponentProjectDiscovery;
import projectkit.authoring.ConstrainedAssemblyDrag;
import projectkit.authoring.ConstrainedAssemblyDrag.ConstrainedAssemblyDragUpdate;
import projectkit.authoring.PurePartComponent;
import simkit.assembly.AssemblySimModel;
import simkit.blueprint.BlueprintSimulationBridge.BlueprintSceneSource;
import simkit.blueprint.BlueprintSolidMass;
import simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintBundleExportSummary;
import simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportSummary;
import simkit.blueprint.ui.BlueprintCompilationStore.CompiledRevision;
import simkit.blueprint.ui.BlueprintDragInterference.DragInterferencePair;
import simkit.blueprint.ui.BlueprintDragInterference.LocalBoundsMm;
import simkit.blueprint.ui.BlueprintQuantityInput.DisplayUnitSystem;
import simkit.blueprint.ui.BlueprintSessionEdits.AssemblyMateEditSpec;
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

/** Live inspector descriptor for one kinematic joint inside a flexible sub-assembly instance. */
typedef FlexibleSubAssemblyJointState = {
  final key:String;
  final occurrenceId:String;
  final jointId:String;
  final label:String;
  final kind:String;
  final axis:String;
  final axisVec:Array<Float>;
  final toOccurrence:String;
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

private typedef SessionSnapshot = {
  final source:String;
  final lockfileSource:Null<String>;
  final previousLockfileSource:Null<String>;
  final registryEpoch:Int;
  final registrySnapshot:Null<ComponentRegistry>;
  final synthesizedPartSources:Map<String, String>;
}

/** What is known on disk of a part that was edited in this session. */
private class EditedPartFile {
  /** `original` is the part before its first edit, and `path` the file it came from, if any. */
  public function new(public final original:String, public var saved:String, public final path:Null<String>) {}
}

/** An edited part that is not saved yet; `path` is null when it came from no file. */
typedef PendingPartSave = {
  final componentId:String;
  final path:Null<String>;
  final source:String;
}

/** Optional variant, parameter overrides, label, pose, and host inputs when adding a component occurrence. */
typedef AddComponentOptions = {
  ?variantName:String,
  ?inputs:Map<String, Value>,
  ?label:String,
  ?x:Float,
  ?y:Float,
  ?z:Float,
  ?yaw:Float,
  ?pitch:Float,
  ?roll:Float,
  ?host:Map<String, Value>
}

/** Optional metadata and alignment settings when snapping a fixed mate between two occurrence ports. */
typedef SnapMateOptions = {
  ?label:String,
  ?id:String,
  ?autoClearPose:Bool,
  ?align:String,
  ?roll:Float,
  ?offset:Array<Float>
}

/** Optional length, specification, and label metadata for an assembly service connection. */
typedef AddConnectionOptions = {
  ?length:String,
  ?spec:String,
  ?label:String
}

/** Optional unit, description, category, manufacturer, and target occurrence for a BOM item. */
typedef AddBomItemOptions = {
  ?unit:String,
  ?description:String,
  ?category:String,
  ?manufacturer:String,
  ?forOccurrence:String
}

private typedef CommitRevisionOptions = {
  ?historyLabel:String,
  ?replaceLockfile:Bool,
  ?nextLockSource:String,
  ?nextPreviousLock:String,
  ?clearClashAndOverlay:Bool,
  ?promotedPreview:Map<String, CompiledBlueprint>,
  ?nextRegistry:ComponentRegistry,
  ?nextSynthesizedParts:Map<String, String>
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
class BlueprintAssemblySession implements BlueprintSceneSource implements DrawingAssemblySource implements Observable implements std.Disposable {
  /** Document session extension slot key storing the active ADR-006 blueprint assembly session. */
  public static final DOC_KEY = ExtensionKey<BlueprintAssemblySession>("sim.blueprint-assembly-session",
    raw -> raw as? BlueprintAssemblySession);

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
  public private(set) var constrainedDragActive:Bool = false;
  public private(set) var constrainedDragRevision:Int = 0;
  public private(set) var dragInterferencePairs:Array<DragInterferencePair> = [];
  public var dragClearanceThresholdMm:Float = BlueprintDragInterference.DEFAULT_CLEARANCE_MM;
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
  /** Whether the 3D viewport shows the centre-of-gravity reticle. */
  public private(set) var massOverlayVisible:Bool = false;
  public private(set) var displayUnitSystem:DisplayUnitSystem = Metric;
  public private(set) var snapFromPort:Null<String> = null;
  public private(set) var snapToPort:Null<String> = null;
  public private(set) var lastExportStatus:Null<String> = null;
  public private(set) var lastError:Null<String>;
  public private(set) var closed:Bool = false;

  @:unobservable var mateToolBacking:Null<BlueprintMateTool> = null;
  @:unobservable var jointGizmoBacking:Null<BlueprintJointGizmo> = null;
  @:unobservable var inContextEditBacking:Null<BlueprintInContextEdit> = null;
  /** `registry` with the part that is previewed in context, while there is one. */
  @:unobservable var inContextRegistry:Null<ComponentRegistry> = null;
  /** Unified interactive 3D click-to-mate controller (named ports + raw B-Rep faces/axes). */
  public var mateTool:BlueprintMateTool {
    get {
      var tool = mateToolBacking;
      if (tool == null) {
        tool = BlueprintMateTool(this);
        mateToolBacking = tool;
      }
      return tool;
    }
  }
  /** Interactive 3D kinematic joint-drag gizmo controller for this session. */
  public var jointGizmo:BlueprintJointGizmo {
    get {
      var gizmo = jointGizmoBacking;
      if (gizmo == null) {
        gizmo = BlueprintJointGizmo(this);
        jointGizmoBacking = gizmo;
      }
      return gizmo;
    }
  }
  /** Edits the part behind one occurrence in its place in this assembly. */
  public var inContextEdit:BlueprintInContextEdit {
    get {
      var edit = inContextEditBacking;
      if (edit == null) {
        edit = BlueprintInContextEdit(this);
        inContextEditBacking = edit;
      }
      return edit;
    }
  }
  /** Live 3D clash & floating-mate highlight state derived from `runIntegrityCheck()`. */
  @:unobservable public final integrityOverlay:BlueprintIntegrityOverlay = BlueprintIntegrityOverlay();

  /** Optional listener invoked after every accepted state mutation (edit, undo, redo, retry). */
  @:unobservable public var onChanged:Null<() -> Void> = null;
  /** Optional listener invoked whenever 3D integrity clash/floating highlights change. */
  @:unobservable public var onIntegrityOverlayChanged:Null<() -> Void> = null;

  @:unobservable var assetStore:Null<AssetStore>;
  @:unobservable var authoredAssembly:Null<EvaluatedAssembly> = null;
  @:unobservable var activeConstrainedDrag:Null<ConstrainedAssemblyDrag> = null;
  @:unobservable var preConstrainedDragAssembly:Null<EvaluatedAssembly> = null;
  @:unobservable var dragBoundsCache:Map<String, LocalBoundsMm> = Map();
  @:unobservable var flexJointPreviews:Map<String, Map<String, Float>> = Map();
  @:unobservable var synthesizedPartSourcesById:Map<String, String> = Map();
  /** Every part edited since the assembly was opened, including those an undo has put back. */
  @:unobservable var editedPartFiles:Map<String, EditedPartFile> = Map();
  @:unobservable var synthesizedRegistryEpoch:Int = 0;
  /** The last epoch given out: a snapshot's epoch must never come to mean another registry. */
  @:unobservable var lastRegistryEpoch:Int = 0;
  @:unobservable var parameterErrors:Map<String, String> = Map();
  @:unobservable final compilation:BlueprintCompilationStore;
  @:unobservable final preview:BlueprintPreviewController = BlueprintPreviewController();
  @:unobservable final lockfile:BlueprintLockfileSession = BlueprintLockfileSession();
  @:unobservable public private(set) var blueprintCache:CompiledBlueprintCache;
  @:unobservable public private(set) var compileCount:Int = 0;
  @:unobservable public private(set) var fastPreviewCompileCount:Int = 0;
  @:unobservable var history:EditHistory;
  @:unobservable var savedSource:Null<String>;
  @:unobservable var integrityState:Null<{revision:Int, report:BlueprintIntegrityReport}> = null;

  @:unobservable final solidMass:BlueprintSolidMass = BlueprintSolidMass();
  @:unobservable var massState:Null<{assembly:EvaluatedAssembly, summary:AssemblyMassSummary}> = null;

  /**
   * Mass, centre of gravity and inertia of the assembly as posed now, or null when none is open. Worked out on first
   * use after a change, from solids measured once per blueprint hash. A part in live preview counts as its box.
   */
  public var massSummary:Null<AssemblyMassSummary> {
    get {
      _ = revision;
      final current = assembly;
      if (closed || current == null) return null;
      final held = massState;
      if (held != null && held.assembly == current) return held.summary;
      final exact = solidMass.collect(current, id -> previewMesh(id) == null ? compiled(id) : null);
      final summary = AssemblyMassEvaluator.evaluate(current, registry, {exact: exact});
      massState = {assembly: current, summary: summary};
      return summary;
    }
  }

  /** How many solids this session has measured for its mass properties. */
  public var massMeasurements:Int {
    get return solidMass.measurements;
  }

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
      return assembly != null && lockfile.isDirty();
    }
  }
  /** Whether the assembly, its lockfile or a part edited in it differs from what was last saved. */
  public var isDirty:Bool {
    get {
      _ = revision;
      return assembly != null
        && ((savedSource != null && source != savedSource) || isLockfileDirty || pendingPartSaves().length > 0);
    }
  }

  public function new(?registry:ComponentRegistry, ?assetStore:AssetStore,
      ?history:EditHistory, ?blueprintCache:CompiledBlueprintCache) {
    this.registry = registry == null ? ComponentRegistry() : registry.fork();
    this.assetStore = assetStore;
    this.history = history ?? EditHistory();
    this.compilation = BlueprintCompilationStore(blueprintCache);
    this.blueprintCache = compilation.blueprintCache;
    this.mateToolBacking = BlueprintMateTool(this);
    this.jointGizmoBacking = BlueprintJointGizmo(this);
  }

  /** Detect whether `source` is a fixed-grammar `.assembly.hxon` blueprint document. */
  public static function isBlueprintAssembly(source:String):Bool
    return ComponentProjectDiscovery.isBlueprintAssembly(source);

  /** Document-level variant of `isBlueprintAssembly` for callers that have already parsed the HXON tree. */
  public static function isBlueprintAssemblyDocument(doc:std.document.Document):Bool
    return ComponentProjectDiscovery.isBlueprintAssemblyDocument(doc);

  /** Register all built-in blueprint descriptors from `catalog` (defaulting to `MateriaExtensions.createBuiltin()`). */
  public static function registerBuiltinBlueprints(registry:ComponentRegistry,
      ?catalog:ExtensionCatalog):Result<Array<String>, String>
    return BuiltinBlueprints.registerAll(registry, catalog ?? MateriaExtensions.createBuiltin());

  /** Default host context values for inserting a blueprint that declares required host inputs (e.g. `wallDepth`). */
  public static function defaultHostInputs(descriptor:ComponentDescriptor):Null<Map<String, Value>>
    return BlueprintSessionEdits.defaultHostInputs(descriptor);

  /** All component descriptors currently registered in this session's scoped `ComponentRegistry`. */
  public function availableComponents():Array<ComponentDescriptor> {
    _ = revision;
    return registry.list();
  }

  public function drawingAssemblyKey():Null<String> {
    final eval = committedAssembly();
    return eval != null && eval.resolved.length > 0 ? "bp:" + drawingRevision + ":" + eval.name : null;
  }

  public function extractMainDrawingSource():Result<Null<DrawingSourceSnapshot>, String> {
    final eval = committedAssembly();
    if (eval == null || eval.resolved.length == 0) return Ok(null);
    final extracted = try BlueprintAssemblyExporter.extractDrawingSource(this, eval, true);
    return Ok({
      key: "bp:" + drawingRevision + ":" + extracted.title,
      part: extracted.part,
      analyticalCircles: extracted.analyticalCircles,
      metresPerUnit: extracted.metresPerUnit,
      boundsCenter: extracted.boundsCenter,
      title: extracted.title,
      bomRows: extracted.bomRows,
      blueprintDrawingRevision: drawingRevision
    });
  }

  public function extractDetailPartSources():Array<DrawingDetailPartInput> {
    final eval = committedAssembly();
    if (eval == null || eval.resolved.length == 0) return [];
    final seenComponents = Map<String, Bool>();
    final out:Array<DrawingDetailPartInput> = [];
    for (occ in eval.resolved) {
      if (seenComponents.exists(occ.componentId)) continue;
      final compiled = committedCompiled(occ.id);
      if (compiled == null) continue;
      seenComponents.set(occ.componentId, true);
      out.push({
        projectName: eval.name,
        componentId: occ.componentId,
        label: occ.label,
        shape: compiled.part.shape
      });
    }
    return out;
  }

  static function drawingExportKind(ext:String):Null<simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind>
    return switch ext {
      case "pdf": simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind.DrawingPdf;
      case "svg": simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind.DrawingSvg;
      case "dxf": simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind.DrawingDxf;
      default: null;
    };

  public function currentExplodeFactor():Float return explodeFactor;

  public function suggestedDrawingFileName(ext:String):Null<String> {
    final kind = drawingExportKind(ext);
    return kind == null ? null
      : BlueprintAssemblyExporter.suggestedFileName(this, BlueprintAssemblyExporter.defaultSuffix(kind));
  }

  public function exportComposedDrawing(sheet:drawingkit.Sheet, path:String, ext:String, fallbackName:String,
      bomLineCount:Int):Null<Result<Void, String>> {
    final kind = drawingExportKind(ext);
    if (kind == null) return null;
    final committed = committedAssembly();
    final assemblyName = committed?.name ?? fallbackName;
    final occurrenceCount = committed?.resolved?.length ?? 0;
    return switch BlueprintAssemblyExporter.writeComposedDrawing(sheet, path, kind, assemblyName, occurrenceCount,
      bomLineCount) {
        case Ok(_): Ok();
        case Err(reason): Err(reason);
      };
  }

  public function recordDrawingExportOutcome(outcome:Result<Void, String>, path:String, ext:String,
      fallbackName:String, bomLineCount:Int):Void {
    final kind = drawingExportKind(ext);
    if (kind == null) return;
    final committed = committedAssembly();
    final assemblyName = committed?.name ?? fallbackName;
    final occurrenceCount = committed?.resolved?.length ?? 0;
    switch outcome {
      case Ok():
        recordExportOutcome(Ok(BlueprintAssemblyExporter.summarizeWrittenDrawing(path, kind, assemblyName,
          occurrenceCount, bomLineCount)));
      case Err(reason):
        recordExportOutcome(Err(reason));
    }
  }

  /** Build a fresh scoped `ComponentRegistry` combining explicit descriptors with auto-discovered `.part.hxon` files. */
  public static function discoverRegistry(?descriptors:Array<ComponentDescriptor>, ?partsDirectory:String,
      ?partSources:Map<String, String>, ?idPrefix:String):Result<ComponentRegistry, String>
    return ComponentProjectDiscovery.createRegistry(descriptors, partsDirectory, partSources, idPrefix);

  /** Recursively discover `.part.hxon` files beneath `partsDirectory` and register them into `registry`. */
  public static function registerProjectParts(registry:ComponentRegistry, partsDirectory:String,
      ?idPrefix:String):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectParts(registry, partsDirectory, idPrefix);

  /** Recursively discover ADR-006 `.assembly.hxon` files beneath `assembliesDirectory` and register them into `registry`. */
  public static function registerProjectAssemblies(registry:ComponentRegistry, assembliesDirectory:String,
      ?idPrefix:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectAssemblies(registry, assembliesDirectory, idPrefix, version);

  /** Discover and register local `.part.hxon` files and ADR-006 `.assembly.hxon` sub-assemblies beneath `directory`. */
  public static function registerProjectTree(registry:ComponentRegistry, directory:String,
      ?excludeAssemblyPath:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectTree(registry, directory, excludeAssemblyPath, version);

  /** Discover and register a complete project context beneath `rootDir` (local parts, siblings, and sub-assemblies). */
  public static function registerProjectContext(registry:ComponentRegistry, rootDir:String,
      ?assemblySource:String, ?excludeAssemblyPath:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectContext(registry, rootDir, assemblySource, excludeAssemblyPath,
      version);

  /** Auto-register unresolved cross-machine sibling projects referenced by `use` declarations in `assemblySource`. */
  public static function registerReferencedSiblings(registry:ComponentRegistry, rootDir:String,
      assemblySource:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerReferencedSiblings(registry, rootDir, assemblySource, version);

  /** Directories of any existing cross-machine sibling projects referenced by `use` declarations. */
  public static function referencedSiblingDirs(rootDir:String, assemblySource:String):Array<String>
    return ComponentProjectDiscovery.referencedSiblingDirs(rootDir, assemblySource);

  /** Open an ADR-006 `.assembly.hxon` source string against a scoped `ComponentRegistry`. */
  public function open(source:String, registry:ComponentRegistry,
      ?assetStore:AssetStore):Result<EvaluatedAssembly, String> {
    if (compilation.ensureCacheOpen() is Err(reason)) {
      lastError = reason;
      return Err(reason);
    }
    blueprintCache = compilation.blueprintCache;
    final scoped = registry.fork();
    final store = assetStore ?? this.assetStore;
    final built = switch compilation.evaluateAndCompile(source, scoped, store, null, true) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final previousPreviewOwned = clearPreviewState();
    this.registry = scoped;
    this.synthesizedPartSourcesById = Map();
    this.editedPartFiles = Map();
    this.synthesizedRegistryEpoch = 0;
    this.assetStore = store;
    this.source = source;
    this.path = null;
    this.savedSource = source;
    this.lockfile.reset();
    syncLockfileFields();
    this.snapFromPort = null;
    this.snapToPort = null;
    this.lastExportStatus = null;
    this.preview.resetCompileCount();
    this.closed = false;
    installFullSessionReset(built, true);
    this.exportRevision++;
    BlueprintCompilationStore.disposeUnique(previousPreviewOwned);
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
    lockfile.attachPath(filePath, extraLockSearchPaths, authoredAssembly ?? assembly);
    syncLockfileFields();
    this.revision++;
  }

  /** Auto-detect a sibling `materia.lock.hxon` beside the assembly or fallback search paths. */
  public function detectSiblingLockfile(?searchPaths:Array<String>):Bool {
    final basePaths = searchPaths ?? (if (path == null) [] else [path]);
    final found = lockfile.detectSibling(basePaths, authoredAssembly ?? assembly);
    syncLockfileFields();
    return found;
  }

  /** Attach (or clear when `lockSource == null`) an in-memory lockfile string for verification and transitions. */
  public function attachLockfile(lockSource:Null<String>, ?lockPath:String, markClean:Bool = true):Void {
    lockfile.attach(lockSource, lockPath, markClean, authoredAssembly ?? assembly);
    syncLockfileFields();
    this.revision++;
    notifyChanged();
  }

  /** Record that the current source has been written to `savedPath` (e.g. via `ProjectPersistence.save`). */
  public function markSaved(savedPath:String):Void {
    this.path = savedPath;
    this.savedSource = source;
    this.lastError = switch lockfile.writeDirty(savedPath) {
      case Ok(): partsWithoutFile();
      case Err(reason): reason;
    };
    syncLockfileFields();
    this.revision++;
  }

  /** Open an ADR-006 `.assembly.hxon` file from disk against a scoped `ComponentRegistry`. */
  public function openFile(filePath:String, registry:ComponentRegistry,
      ?assetStore:AssetStore):Result<EvaluatedAssembly, String> {
    final text = switch Files.readText(filePath) {
      case Ok(content): content;
      case Err(error):
        final reason = 'Could not read "$filePath": ${error.describe()}';
        lastError = reason;
        return Err(reason);
    };
    final opened = try open(text, registry, assetStore);
    this.path = filePath;
    this.savedSource = text;
    _ = detectSiblingLockfile([filePath]);
    this.revision++;
    return Ok(opened);
  }

  /** The edited parts that differ from their last saved text, by ID. */
  public function pendingPartSaves():Array<PendingPartSave> {
    _ = revision;
    final pending:Array<PendingPartSave> = [];
    for (id => file in editedPartFiles) {
      final now = synthesizedPartSourcesById.get(id) ?? file.original;
      if (now != file.saved) pending.push({componentId: id, path: file.path, source: now});
    }
    pending.sort((a, b) -> std.Comparison.compare(a.componentId, b.componentId));
    return pending;
  }

  /**
   * Write every edited part back to the file it came from. A part without a file stays pending. Nothing is written when
   * one of the files was changed on disk since it was read, or when two edits claim the same file.
   */
  public function savePartEdits():Result<Void, String> {
    final writes:Array<{file:EditedPartFile, path:String, source:String}> = [];
    for (item in pendingPartSaves()) {
      final file = editedPartFiles.get(item.componentId);
      final target = item.path;
      if (file == null || target == null) continue;
      if (writes.exists(other -> other.path == target && other.source != item.source))
        return failSave('"$target" was edited under two component IDs. Undo one of the edits before saving');
      switch Files.readText(target) {
        case Ok(text) if (text == file.saved || text == item.source):
        case Ok(_): return failSave('"$target" was changed on disk since it was read. Reopen the assembly to load it');
        case Err(error): return failSave('Could not read "$target": ${error.describe()}');
      }
      writes.push({file: file, path: target, source: item.source});
    }
    for (write in writes) {
      if (Files.writeAtomicText(write.path, write.source) is Err(error))
        return failSave('Could not save "${write.path}": ${error.describe()}');
      write.file.saved = write.source;
      revision++;
    }
    return Ok();
  }

  function failSave<T>(reason:String):Result<T, String> {
    lastError = reason;
    return Err(reason);
  }

  /** Why a saved session is still dirty, or null when every edited part has a file. */
  function partsWithoutFile():Null<String> {
    final ids = [for (item in pendingPartSaves()) if (item.path == null) '"${item.componentId}"'];
    return ids.length == 0 ? null : 'Not saved, because the part has no .part.hxon file: ${ids.join(", ")}';
  }

  /** The version of part `id` that the assembly uses, or null when no occurrence is built from it. */
  function usedVersion(id:String):Null<String>
    return authoredAssembly?.resolved?.find(occ -> occ.componentId == id
      || occ.blueprint?.hxonSource()?.documentId == id)?.version;

  /** The text of part `id` as `from` has it, and the file it came from; null when it is not a part there. */
  function partIn(from:ComponentRegistry, id:String):Null<{source:String, path:Null<String>}> {
    if (PurePartComponent.resolveReference(from, id, usedVersion(id)) is Ok(descriptor)) {
      final source = sharedSource(descriptor);
      if (source != null) return {source: source, path: descriptor.sourcePath};
    }
    return null;
  }

  /** The text of a part component, without the inputs any one occurrence gives it. */
  static function sharedSource(descriptor:ComponentDescriptor):Null<String> return switch descriptor.build(Map()) {
    case Ok(blueprint): blueprint.hxonSource()?.source;
    case Err(_): null;
  };

  /**
   * The text part `componentId` would be saved with: as edited here, or else as read from its file. Null when it has
   * neither. An occurrence's own blueprint cannot stand in for it, since that has the occurrence's inputs written in.
   */
  public function editablePartSource(componentId:String):Null<String> {
    final edited = synthesizedPartSource(componentId);
    if (edited != null) return edited;
    final part = partIn(registry, componentId);
    return part == null || part.path == null ? null : part.source;
  }

  /** Remember what the parts in `sources` were before their first edit. Call while `registry` still has that. */
  function trackPartFiles(sources:Map<String, String>):Void {
    for (id in sources.keys()) {
      if (editedPartFiles.exists(id)) continue;
      final part = partIn(registry, id);
      final original = part?.source ?? "";
      editedPartFiles.set(id, EditedPartFile(original, original, part?.path));
    }
  }

  /** `next` with the unsaved part edits put back over what it read from disk. */
  function withPendingParts(next:ComponentRegistry):Result<ComponentRegistry, String> {
    var result = next;
    for (item in pendingPartSaves()) {
      final id = item.componentId;
      final descriptor = try PurePartComponent.describe(id, item.source, usedVersion(id) ?? "1.0.0", item.path);
      result = try BlueprintSessionEdits.replaceComponentInRegistry(result, descriptor);
    }
    return Ok(result);
  }

  /** Follow part files that were read again: a part without unsaved edits now is what `next` has. */
  function adoptPartFiles(next:ComponentRegistry):Void {
    final unsaved = [for (item in pendingPartSaves()) item.componentId => item.source];
    final sources = copyStringMap(synthesizedPartSourcesById);
    for (id => file in editedPartFiles) {
      final read = partIn(next, id)?.source;
      if (read == null || (unsaved.exists(id) && unsaved.get(id) != read)) continue;
      file.saved = read;
      if (read == file.original) _ = sources.remove(id);
      else sources.set(id, read);
    }
    synthesizedPartSourcesById = sources;
  }

  /**
   * Write the edited parts, the accepted assembly source and any dirty lockfile to disk, each atomically. The parts go
   * first, since the assembly can refer to ports that were added to them.
   */
  public function save(?targetPath:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final destination = targetPath ?? path;
    if (destination == null || destination.trim() == "") return Err("No file path specified for save");
    try savePartEdits();
    return switch Files.writeAtomicText(destination, source) {
      case Ok(_):
        this.path = destination;
        this.savedSource = source;
        final lockRes = lockfile.writeDirty(destination);
        syncLockfileFields();
        if (lockRes is Err(reason)) {
          lastError = reason;
          return Err(reason);
        }
        this.lastError = partsWithoutFile();
        this.revision++;
        Ok(destination);
      case Err(error):
        final reason = 'Could not save "$destination": ${error.describe()}';
        lastError = reason;
        Err(reason);
    };
  }

  /** Explicitly save the current lockfile to `targetPath` (or the sibling `materia.lock.hxon`) atomically. */
  public function saveLockfile(?targetPath:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    return switch lockfile.save(targetPath, path) {
      case Ok(destination):
        syncLockfileFields();
        lastError = null;
        revision++;
        Ok(destination);
      case Err(reason):
        lastError = reason;
        Err(reason);
    };
  }

  /** Current evaluated ADR-006 assembly (including any live kinematic joint, constrained drag, or Manifold preview), or null when closed. */
  public function evaluated():Null<EvaluatedAssembly> {
    _ = revision;
    _ = jointPreviewRevision;
    _ = constrainedDragRevision;
    _ = parameterPreviewRevision;
    return assembly;
  }

  /** Current committed ADR-006 assembly (ignoring transient previews), or null when closed. Subscribes only to `drawingRevision`. */
  public function committedAssembly():Null<EvaluatedAssembly> {
    _ = drawingRevision;
    return closed ? null : authoredAssembly;
  }

  /** Resolve exact HXON source location for any assembly block `#id`, scene key, or parameter name. */
  public function sourceLocation(id:String):Null<HxonSourceLocation> {
    final current = authoredAssembly ?? assembly;
    return (closed || current == null) ? null : BlueprintSessionEdits.sourceLocation(current, path, id);
  }

  /** Reverse lookup: authored HXON block `#id` (without `#`) covering 1-based `line` in this assembly, or null. */
  public function blockIdAtLine(line:Int):Null<String> {
    final current = authoredAssembly ?? assembly;
    return (closed || current == null) ? null : BlueprintSessionEdits.blockIdAtLine(current, line);
  }

  /** Focus an authored assembly `#id` in `codeState` against the assembly HXON source without modifying the document. */
  public function focusBlock(id:String, ?codeState:HxonCodeState):Bool {
    final current = authoredAssembly ?? assembly;
    return (closed || current == null) ? false : BlueprintSessionEdits.focusBlock(current, path, source, id, codeState);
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
    return parameterErrors.get(BlueprintSessionEdits.paramErrorKey(targetId, paramName));
  }

  /** Clear any stored inline validation error for `(targetId, paramName)`. */
  public function clearParameterError(targetId:String, paramName:String):Void {
    final key = BlueprintSessionEdits.paramErrorKey(targetId, paramName);
    if (!parameterErrors.exists(key)) return;
    parameterErrors.remove(key);
    parameterErrorRevision++;
  }

  /** Clear all inline parameter validation errors. */
  public function clearAllParameterErrors():Void {
    if (!BlueprintSessionEdits.hasAnyParameterErrors(parameterErrors)) return;
    parameterErrors = Map();
    parameterErrorRevision++;
  }

  /** Parse and apply a raw text parameter value (with physical unit conversion) as one undo step. */
  public function setParameterFromText(targetId:String, paramName:String, rawText:String):Result<Bool, String> {
    return applyTextParameterEdit(targetId, paramName, true,
      current -> BlueprintSessionEdits.parseParameterText(current, targetId, paramName, rawText, displayUnitSystem),
      parsed -> setInput(targetId, paramName, parsed));
  }

  /** Parse and apply a raw text host input value (with physical unit conversion and validation) as one undo step. */
  public function setHostParameterFromText(occurrenceId:String, hostName:String,
      rawText:String):Result<Bool, String> {
    final hasOccurrence = assembly?.occurrence(occurrenceId) != null;
    return applyTextParameterEdit(occurrenceId, "host:" + hostName, hasOccurrence,
      current -> BlueprintSessionEdits.parseHostParameterText(current, occurrenceId, hostName, rawText,
      displayUnitSystem),
      parsed -> setHostInput(occurrenceId, hostName, parsed));
  }

  /** Insert any component kind (`HxonPart`, `PinnedAsset`, `Code`, `Assembly`) as one undo step. */
  public function insertComponent(componentId:String, label:String,
      ?options:InsertComponentOptions):Result<String, String>
    return applyIdEdit(() -> ComponentAssembly.insertComponent(source, registry, componentId, label, options));

  /** Add a `component` occurrence referencing an existing `use` alias as one undo step. */
  public function addComponent(id:String, alias:String, ?options:AddComponentOptions):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.addComponent(source, id, alias, options));

  /** Add a declarative `pattern` block (`"linear"`, `"circular"`, or `"mirror"`) as one undo step. */
  public function addPattern(kind:String, sourceOccId:String,
      ?options:AssemblyPatternOptions):Result<String, String>
    return applyIdEdit(() -> ComponentAssembly.addPattern(source, kind, sourceOccId, options));

  /** Remove a declarative `pattern` block by `#id` as one undo step. */
  public function removePattern(patternId:String):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.removePattern(source, patternId));

  /** Toggle `flexible = true|false` on a sub-assembly occurrence as one undo step. */
  public function setFlexible(occurrenceId:String, flexible:Bool):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.setFlexible(source, occurrenceId, flexible));

  /** Persist per-instance `joint_overrides` on a flexible sub-assembly occurrence as one undo step. */
  public function setJointOverrides(occurrenceId:String, overrides:Map<String, Float>):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.setJointOverrides(source, occurrenceId, overrides));

  /** All kinematic joints exposed by `flexible = true` sub-assembly instances in this assembly. */
  public function flexibleSubAssemblyJoints():Array<FlexibleSubAssemblyJointState> {
    _ = revision;
    _ = jointPreviewRevision;
    final current = assembly;
    if (closed || current == null) return [];
    final out:Array<FlexibleSubAssemblyJointState> = [];
    for (occ in current.resolved) {
      if (!occ.flexible || occ.isPatternInstance) continue;
      final bp = occ.blueprint;
      if (bp == null) continue;
      final previews = flexJointPreviews.get(occ.id);
      for (facet in bp.facets) {
        if (facet.kind != "assembly.joint") continue;
        final jId = facetStringValue(facet, "id");
        if (jId == null || jId == "") continue;
        final kind = facetStringValue(facet, "kind") ?? "revolute";
        final unit = kind == "prismatic" ? "mm" : "deg";
        final labelRaw = facetStringValue(facet, "label") ?? "";
        final label = labelRaw != "" ? '${occ.label}: $labelRaw' : '${occ.label}: $jId';
        final minVal = facetFloatValue(facet, "min");
        final maxVal = facetFloatValue(facet, "max");
        final homeVal = facetFloatValue(facet, "home") ?? 0.0;
        final authoredVal = occ.jointOverrides.get(jId) ?? (facetFloatValue(facet, "value") ?? homeVal);
        final previewVal = previews?.get(jId) ?? authoredVal;
        final defaultMin = kind == "prismatic" ? -100.0 : -180.0;
        final defaultMax = kind == "prismatic" ? 100.0 : 180.0;
        final sliderMin = minVal ?? defaultMin;
        final sliderMax = maxVal ?? defaultMax;
        out.push({
          key: '${occ.id}::$jId',
          occurrenceId: occ.id,
          jointId: jId,
          label: label,
          kind: kind,
          axis: facetStringValue(facet, "axis") ?? "z",
          axisVec: [
            facetFloatValue(facet, "axisX") ?? 0.0,
            facetFloatValue(facet, "axisY") ?? 0.0,
            facetFloatValue(facet, "axisZ") ?? 1.0
          ],
          toOccurrence: facetStringValue(facet, "toOccurrence") ?? "",
          unit: unit,
          min: minVal,
          max: maxVal,
          sliderMin: sliderMin,
          sliderMax: sliderMax,
          home: homeVal,
          value: authoredVal,
          previewValue: previewVal,
          isPreviewDirty: Math.abs(previewVal - authoredVal) > 1e-6
        });
      }
    }
    return out;
  }

  /** Scrub a flexible sub-assembly instance's internal joint live without dirtying `.assembly.hxon`. */
  public function setFlexibleJointPreview(occId:String, jointId:String, value:Float):Result<Float, String> {
    final base = authoredAssembly ?? assembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    if (!Math.isFinite(value)) return Err('Joint value for "$occId::$jointId" must be finite');
    var occMap = flexJointPreviews.get(occId);
    if (occMap == null) {
      occMap = Map<String, Float>();
      flexJointPreviews.set(occId, occMap);
    }
    occMap.set(jointId, value);
    final currentTarget = assembly ?? base;
    final next = switch currentTarget.withSubAssemblyJointValues(occId, occMap, registry) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    assembly = next;
    lastError = null;
    jointPreviewRevision++;
    notifyChanged();
    return Ok(value);
  }

  /** Commit live previewed flexible sub-assembly joint overrides into `.assembly.hxon` as one undo step. */
  public function commitFlexibleJointOverrides(occId:String):Result<Bool, String> {
    final base = authoredAssembly ?? assembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final occ = base.occurrence(occId);
    if (occ == null) return Err('Unknown component #$occId');
    final merged = Map<String, Float>();
    for (k => v in occ.jointOverrides) merged.set(k, v);
    final previewMap = flexJointPreviews.get(occId);
    if (previewMap == null) return Ok(false);
    for (k => v in previewMap) merged.set(k, v);
    flexJointPreviews.remove(occId);
    return switch setJointOverrides(occId, merged) {
      case Ok(changed):
        jointPreviewRevision++;
        Ok(changed);
      case Err(reason):
        flexJointPreviews.set(occId, previewMap);
        Err(reason);
    };
  }

  static function facetStringValue(facet:componentkit.Blueprint.BlueprintFacet, key:String):Null<String> {
    return switch facet.fields.get(key) {
      case Text(s): s;
      default: null;
    };
  }

  static function facetFloatValue(facet:componentkit.Blueprint.BlueprintFacet, key:String):Null<Float> {
    return switch facet.fields.get(key) {
      case Number(n, _) if (Math.isFinite(n)): n;
      default: null;
    };
  }

  /** Remove component `#id` (and optionally its dangling mates/connections/ports/bomItems) as one undo step. */
  public function removeComponent(id:String, pruneReferences:Bool = true):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.removeComponent(source, id, pruneReferences));

  /** Update an occurrence's pose (`x`, `y`, `z`, optional rotation) as one undo step. */
  public function setPose(occurrenceId:String, x:Float, y:Float, z:Float, ?yaw:Float, ?pitch:Float,
      ?roll:Float):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.setPose(source, occurrenceId, x, y, z, {
      yaw: yaw,
      pitch: pitch,
      roll: roll
    }));

  /** Losslessly remove authored pose fields on `#occurrenceId` as one undo step so rigid mates own its placement. */
  public function clearPose(occurrenceId:String):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.clearPose(source, occurrenceId));

  /** Pin `#occurrenceId` at its current solved 3D `BlueprintPose` into `.assembly.hxon` as one undo step. */
  public function pinPose(occurrenceId:String):Result<Bool, String> {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    return applyEdit(() -> BlueprintSessionEdits.pinPoseCandidate(source, current, occurrenceId));
  }

  /** Atomically add a `fixed` mate and optionally clear manual pose fields on `#toInstance` as one undo step. */
  public function snapMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      ?options:SnapMateOptions):Result<String, String>
    return applyIdEdit(() -> ComponentAssembly.snapMate(source, fromInstance, fromPort, toInstance, toPort, options));

  /**
   * Atomically add any geometric or kinematic `mate` (`fixed`, `coaxial`, `planar`, `parallel`,
   * `perpendicular`, `distance`, `angle`, `revolute`, `prismatic`) as one undo step.
   */
  public function addAssemblyMate(spec:AssemblyMateEditSpec):Result<String, String>
    return commitMateWithRegistry(spec, null, null);

  /**
   * Atomically commit a new assembly `mate` alongside any synthesized `TopologyAnchor` port
   * updates in `nextRegistry` as ONE undoable edit.
   */
  public function commitMateWithRegistry(spec:AssemblyMateEditSpec, ?nextRegistry:ComponentRegistry,
      ?synthesizedParts:Map<String, String>):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final edited = switch BlueprintSessionEdits.addAssemblyMate(source, spec) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final effectiveRegistry = nextRegistry ?? registry;
    final registryChanged = nextRegistry != null;
    final built = switch compilation.evaluateAndCompile(edited.source, effectiveRegistry, assetStore, null,
      registryChanged) {
        case Ok(v): v;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    final mergedSynth = copyStringMap(synthesizedPartSourcesById);
    if (synthesizedParts != null) {
      for (k => v in synthesizedParts) mergedSynth.set(k, v);
    }
    commitBuiltRevision(edited.source, built, {
      historyLabel: 'Add ${spec.kind} mate',
      clearClashAndOverlay: true,
      nextRegistry: registryChanged ? effectiveRegistry.fork() : null,
      nextSynthesizedParts: registryChanged ? mergedSynth : null
    });
    return Ok(edited.id);
  }

  /** Open a part's source with this session's assets, for reading its solid and drafting edits. The caller disposes it. */
  public function openPartDocument(partSource:String):Result<HxonDocumentSession, String> {
    final document = try DocumentHxon.parse(partSource, assetStore:);
    return Ok(HxonDocumentSession.adoptPart(document));
  }

  /** A copy of `registry` in which part `componentId` (without a `#body`) is built from `partSource`. */
  function registryWithPart(componentId:String, partSource:String):Result<ComponentRegistry, String> {
    final user = authoredAssembly?.resolved?.find(occ -> occ.blueprint?.hxonSource()?.documentId == componentId);
    if (user == null) return Err('No occurrence is built from the part "$componentId"');
    final descriptor = try PurePartComponent.describe(componentId, partSource, user.version);
    return BlueprintSessionEdits.replaceComponentInRegistry(registry, descriptor);
  }

  /**
   * Show every occurrence of part `componentId` as `partSource` builds it, without changing the committed revision. An
   * invalid part is refused and leaves the current preview alone.
   */
  public function previewInContextPart(componentId:String, partSource:String):Result<Void, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final next = try registryWithPart(componentId, partSource);
    try installSourcePreview(preview.previewSourceText ?? source, next, 0);
    inContextRegistry = next;
    return Ok();
  }

  /**
   * Replace the source of part `componentId` as ONE undoable edit, rebuilding every shared and patterned occurrence of
   * it. False when `partSource` is what the part already is.
   */
  public function commitInContextPartEdit(componentId:String, partSource:String, label:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    if (synthesizedPartSourcesById.get(componentId) == partSource) return Ok(false);
    final built = switch registryWithPart(componentId, partSource) {
      case Ok(next):
        compilation.evaluateAndCompile(source, next, assetStore, null, true)
          .map(compiled -> {registry: next, revision: compiled});
      case Err(reason): Err(reason);
    };
    switch built {
      case Ok(next):
        final sources = copyStringMap(synthesizedPartSourcesById);
        sources.set(componentId, partSource);
        commitBuiltRevision(source, next.revision, {
          historyLabel: label,
          clearClashAndOverlay: true,
          nextRegistry: next.registry,
          nextSynthesizedParts: sources
        });
        return Ok(true);
      case Err(reason):
        lastError = reason;
        return Err(reason);
    }
  }

  /** Latest `.part.hxon` source for `componentId` when it was edited in this session, or null. */
  public function synthesizedPartSource(componentId:String):Null<String> {
    _ = revision;
    return synthesizedPartSourcesById.get(componentId);
  }

  /** Notify reactive inspector and viewport subscribers that 3D authoring tool state changed. */
  public function notifyAuthoringToolChanged():Void authoringToolRevision++;

  /** Have the scene redraw its highlights after an in-context edit started or ended. */
  public function notifyInContextEditChanged():Void {
    authoringToolRevision++;
    notifyIntegrityOverlayChanged();
  }

  /** Toggle interactive 3D click-to-mate mode and return whether it is now active. */
  public function toggleMateMode(staged:Bool = false):Bool return mateTool.toggle(staged);

  /** Exit interactive 3D click-to-mate mode cleanly. */
  public function cancelMateMode():Void mateTool.cancel();

  /** Set the interactive assembly explode factor in `[0.0 .. 1.0]`. */
  public function setExplodeFactor(next:Float):Void {
    final clamped = !Math.isFinite(next) ? 0.0 : Math.max(0.0, Math.min(1.0, next));
    if (Math.abs(explodeFactor - clamped) < 1e-4) return;
    explodeFactor = clamped;
    explodeRevision++;
    authoringToolRevision++;
    revision++;
    drawingRevision++;
    notifyChanged();
  }

  /** Display pose for `occ`: rest pose at `explodeFactor == 0`, or radially exploded pose. */
  public function displayPose(occ:ResolvedOccurrence):BlueprintPose
    return BlueprintPreviewController.displayPoseFor(evaluated(), occ, explodeFactor);

  /** Committed display pose for `occ` (subscribing only to `drawingRevision` / `explodeFactor`). */
  public function committedDisplayPose(occ:ResolvedOccurrence):BlueprintPose
    return BlueprintPreviewController.displayPoseFor(committedAssembly(), occ, explodeFactor);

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

  /** Show or hide the centre-of-gravity reticle and principal axes in the 3D viewport. */
  public function setMassOverlayVisible(visible:Bool):Void {
    if (closed || massOverlayVisible == visible) return;
    massOverlayVisible = visible;
    integrityOverlay.setMassSummary(visible ? massSummary : null);
    authoringToolRevision++;
    notifyIntegrityOverlayChanged();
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
    return (closed || current == null) ? false : BlueprintSessionEdits.isAutoPosed(current, occurrenceId);
  }

  /** All sorted `"occurrenceId.portName"` port references available on currently resolved occurrences. */
  public function availablePortRefs():Array<String> {
    _ = revision;
    final current = assembly;
    return (closed || current == null) ? [] : BlueprintSessionEdits.availablePortRefs(current);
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

  /** All kinematic mates (`prismatic`, `revolute`, `continuous`) with limits, home, authored, and live preview values. */
  public function kinematicJoints():Array<KinematicJointState> {
    _ = revision;
    _ = jointPreviewRevision;
    final base = authoredAssembly;
    return (closed || base == null) ? [] : BlueprintJointPreview.kinematicJoints(base, preview.jointOverrides);
  }

  /** Whether any live kinematic joint preview currently differs from its authored `.assembly.hxon` value. */
  public function hasDirtyJointPreview():Bool {
    _ = revision;
    _ = jointPreviewRevision;
    final base = authoredAssembly;
    return (closed || base == null) ? false : BlueprintJointPreview.hasDirtyPreview(base, preview.jointOverrides);
  }

  /** Scrub a kinematic joint live without modifying or dirtying `.assembly.hxon`. */
  public function setJointPreview(jointKey:String, value:Float):Result<Float, String> {
    final base = preview.previewAuthoredAssembly ?? authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final next = switch BlueprintJointPreview.withJointValue(base, preview.jointOverrides, jointKey, value) {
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
    final base = preview.previewAuthoredAssembly ?? authoredAssembly;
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
    final base = preview.previewAuthoredAssembly ?? authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final reset = BlueprintJointPreview.resetAllOverrides(base);
    if (!reset.hasKinematic) return Ok(false);
    _ = try applyJointOverrides(base, reset.nextOverrides);
    return Ok(true);
  }

  /** Persist all currently previewed kinematic joint values into `.assembly.hxon` as one undoable edit. */
  public function commitJointValues():Result<Bool, String> {
    final base = authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final dirty = BlueprintJointPreview.dirtyValuesForCommit(base, preview.jointOverrides);
    if (dirty.count == 0) return Ok(false);
    final candidate = switch ComponentAssembly.setMateValues(source, dirty.values) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final savedOverrides = BlueprintJointPreview.copyFloatMap(preview.jointOverrides);
    preview.resetJointOverrides();
    return switch commitCandidate(candidate) {
      case Ok(changed):
        jointPreviewRevision++;
        Ok(changed);
      case Err(reason):
        preview.jointOverrides = savedOverrides;
        Err(reason);
    };
  }

  /**
   * Begin a live 60fps constrained viewport drag on `#occurrenceId` grabbed at world-space
   * `(grabX, grabY, grabZ)` (assembly length units), updating occurrence poses without OCCT recompilation.
   */
  public function beginConstrainedDrag(occurrenceId:String, grabX:Float, grabY:Float,
      grabZ:Float):Result<Bool, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    if (activeConstrainedDrag != null || constrainedDragActive) cancelConstrainedDrag();
    final started = switch current.beginConstrainedDragAt(occurrenceId, grabX, grabY, grabZ) {
      case Ok(drag): drag;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    preConstrainedDragAssembly = current;
    activeConstrainedDrag = started;
    dragBoundsCache = BlueprintDragInterference.captureBoundsCache(this);
    dragInterferencePairs = [];
    constrainedDragActive = true;
    lastError = null;
    constrainedDragRevision++;
    return Ok(true);
  }

  /**
   * Update the active constrained drag toward world-space `(targetX, targetY, targetZ)` (assembly length units),
   * updating occurrence poses in place at 60fps with zero OCCT recompilation.
   */
  public function updateConstrainedDrag(targetX:Float, targetY:Float,
      targetZ:Float):Result<ConstrainedAssemblyDragUpdate, String> {
    final drag = activeConstrainedDrag;
    if (closed || drag == null) return Err("No active constrained drag");
    final update = drag.moveTo(targetX, targetY, targetZ);
    var nextAssembly = update.assembly;
    if (nextAssembly.couples.length > 0) {
      final drivenSet = Map<String, Bool>();
      for (c in nextAssembly.couples) drivenSet.set(c.driven, true);
      final driverOverrides = Map<String, Float>();
      var hasDrivers = false;
      for (k => v in update.jointValues) {
        if (!drivenSet.exists(k)) {
          driverOverrides.set(k, v);
          hasDrivers = true;
        }
      }
      if (hasDrivers) {
        if (nextAssembly.withJointValues(driverOverrides, registry) is Ok(coupledAsm)) {
          nextAssembly = coupledAsm;
        }
      }
    }
    assembly = nextAssembly;
    dragInterferencePairs = BlueprintDragInterference.evaluate(nextAssembly, dragBoundsCache,
      dragClearanceThresholdMm, drag.occurrenceId);
    integrityOverlay.updateFromDragInterference(dragInterferencePairs);
    lastError = null;
    constrainedDragRevision++;
    jointPreviewRevision++;
    integrityRevision++;
    integrityOverlay.updateAssemblyOverlays(this, nextAssembly);
    notifyIntegrityOverlayChanged();
    notifyChanged();
    return Ok(update);
  }

  /** End an active constrained drag session while keeping live dragged poses as a non-dirty preview. */
  public function finishConstrainedDragPreview():Void {
    if (!constrainedDragActive && activeConstrainedDrag == null) return;
    clearConstrainedDragState();
    constrainedDragRevision++;
    jointPreviewRevision++;
    integrityRevision++;
    integrityOverlay.updateAssemblyOverlays(this);
    notifyIntegrityOverlayChanged();
    notifyChanged();
  }

  /**
   * Commit the active constrained drag as ONE undoable AST edit into `.assembly.hxon`
   * (persisting updated kinematic joint values and/or ungrounded free occurrence poses).
   */
  public function commitConstrainedDrag():Result<Bool, String> {
    final drag = activeConstrainedDrag;
    if (closed || drag == null) return Err("No active constrained drag");
    final candidate = switch drag.buildCommitSource(source) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    clearConstrainedDragState();
    if (candidate == source) {
      final base = authoredAssembly;
      if (base != null) applyActiveAssembly(base);
      constrainedDragRevision++;
      jointPreviewRevision++;
      notifyChanged();
      return Ok(false);
    }
    return switch commitCandidate(candidate, "Constrained drag") {
      case Ok(changed):
        constrainedDragRevision++;
        jointPreviewRevision++;
        Ok(changed);
      case Err(reason):
        final base = authoredAssembly;
        if (base != null) applyActiveAssembly(base);
        constrainedDragRevision++;
        jointPreviewRevision++;
        notifyChanged();
        Err(reason);
    };
  }

  /** Cancel the active constrained drag and restore pre-drag poses cleanly with zero OCCT leaks. */
  public function cancelConstrainedDrag():Void {
    if (!constrainedDragActive && activeConstrainedDrag == null) return;
    final restore = preConstrainedDragAssembly ?? authoredAssembly;
    clearConstrainedDragState();
    if (restore != null) assembly = restore;
    lastError = null;
    constrainedDragRevision++;
    jointPreviewRevision++;
    integrityOverlay.updateAssemblyOverlays(this);
    notifyChanged();
  }

  /** Add a `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort` as one undo step. */
  public function addMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      kind:String = "fixed", ?label:String, ?id:String):Result<String, String>
    return applyIdEdit(() -> ComponentAssembly.addMate(source, fromInstance, fromPort, toInstance, toPort, {
      kind: kind,
      label: label,
      id: id
    }));

  /** Remove the `mate` block at 0-based `index` as one undo step. */
  public function removeMate(index:Int):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.removeMate(source, index));

  /** Remove the `mate` block with `#id` as one undo step. */
  public function removeMateById(id:String):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.removeMateById(source, id));

  /** Remove the first `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort` as one undo step. */
  public function removeMateByEndpoints(fromInstance:String, fromPort:String, toInstance:String,
      toPort:String):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.removeMateByEndpoints(source, fromInstance, fromPort, toInstance, toPort));

  /** Add a `connection` block routing a service between two occurrence ports as one undo step. */
  public function addConnection(id:String, fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      kind:String, ?options:AddConnectionOptions):Result<String, String>
    return applyIdEdit(() -> ComponentAssembly.addConnectionBetween(source, id, {
      fromInstance: fromInstance,
      fromPort: fromPort,
      toInstance: toInstance,
      toPort: toPort
    }, kind, {
      length: options?.length,
      spec: options?.spec,
      label: options?.label
    }));

  /** Remove the `connection` block with `#id` as one undo step. */
  public function removeConnection(id:String):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.removeConnection(source, id));

  /** Add a parts-list-only `bomItem` block (`sku` stored as `partNumber`) as one undo step. */
  public function addBomItem(id:String, sku:String, qty:Float, ?options:AddBomItemOptions):Result<String, String>
    return applyIdEdit(() -> ComponentAssembly.addBomItem(source, options?.description ?? sku, sku, qty, {
      unit: options?.unit,
      category: options?.category,
      manufacturer: options?.manufacturer,
      forOccurrence: options?.forOccurrence,
      id: id
    }));

  /** Remove the `bomItem` block with `#id` as one undo step. */
  public function removeBomItem(id:String):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.removeBomItem(source, id));

  /** Live-preview a candidate `.assembly.hxon` source string via Manifold fast preview without dirtying the file. */
  public function previewSource(candidateSource:String, circularSegments:Int = 0):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    if (candidateSource == source) {
      if (!fastPreviewActive && preview.previewSourceText == null) {
        lastError = null;
        return Ok(false);
      }
      cancelParameterPreview();
      return Ok(true);
    }
    if (fastPreviewActive && preview.previewSourceText == candidateSource) {
      lastError = null;
      return Ok(false);
    }
    try installSourcePreview(candidateSource, inContextRegistry ?? registry, circularSegments);
    return Ok(true);
  }

  function installSourcePreview(candidateSource:String, reg:ComponentRegistry,
      circularSegments:Int):Result<Void, String> {
    final staged = switch preview.stageSourcePreview(candidateSource, reg, assetStore, compilation, circularSegments) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    compilation.addCompileCount(staged.newlyCompiledOcctCount);
    compileCount = compilation.compileCount;
    syncPreviewFields();
    applyActiveAssembly(staged.assembly);
    lastError = null;
    parameterPreviewRevision++;
    BlueprintCompilationStore.disposeUnretained(staged.oldPreviewOwned, staged.retainedPreviewOwned);
    notifyChanged();
    return Ok();
  }

  /** Live-preview a parameter change on a component occurrence or shared variant via Manifold fast preview. */
  public function previewParameter(targetId:String, paramName:String, value:Null<Value>,
      circularSegments:Int = 0):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final baseSource = preview.previewSourceText ?? source;
    final candidate = switch ComponentAssembly.setInput(baseSource, targetId, paramName, value) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return previewSource(candidate, circularSegments);
  }

  /** Parse raw text (with physical unit conversion) and live-preview a parameter change via Manifold fast preview. */
  public function previewParameterFromText(targetId:String, paramName:String, rawText:String,
      circularSegments:Int = 0):Result<Bool, String> {
    return applyTextParameterEdit(targetId, paramName, true,
      current -> BlueprintSessionEdits.parseParameterText(current, targetId, paramName, rawText, displayUnitSystem),
      parsed -> previewParameter(targetId, paramName, parsed, circularSegments));
  }

  /** Promote the active Manifold parameter preview into one undoable exact OCCT edit. */
  public function commitParameterPreview(label:String = "Edit blueprint parameter"):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = preview.previewSourceText;
    if (!fastPreviewActive || candidate == null) return Ok(false);
    if (candidate == source) {
      cancelParameterPreview();
      return Ok(false);
    }
    final built = switch compilation.evaluateAndCompile(candidate, registry, assetStore,
      preview.previewOwnedCompiledByHash, false) {
        case Ok(v): v;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    commitBuiltRevision(candidate, built, {
      historyLabel: label,
      clearClashAndOverlay: true,
      promotedPreview: built.promotedFromPreview
    });
    return Ok(true);
  }

  /** Cancel any active Manifold parameter preview, disposing temporary preview resources and restoring `authoredAssembly`. */
  public function cancelParameterPreview():Void {
    if (!fastPreviewActive && preview.previewSourceText == null) return;
    final oldPreviewOwned = clearPreviewState();
    BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
    final base = authoredAssembly;
    if (base != null) applyActiveAssembly(base);
    lastError = null;
    parameterPreviewRevision++;
    notifyChanged();
    inContextEditBacking?.assemblyChanged();
  }

  /** Edit or reset (`value == null`) a parameter on any component occurrence or shared variant as one undo step. */
  public function setInput(targetId:String, paramName:String, value:Null<Value>):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.setInput(source, targetId, paramName, value));

  /** Edit or reset (`value == null`) a host context binding on an occurrence as one undo step. */
  public function setHostInput(occurrenceId:String, hostName:String, value:Null<Value>):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.setHostInput(source, occurrenceId, hostName, value));

  /** Fork a shared variant referenced by `occurrenceId` into `#newVariantId` as one undo step. */
  public function makeUnique(occurrenceId:String, newVariantId:String, label:String):Result<Bool, String>
    return applyEdit(() -> ComponentAssembly.makeUnique(source, occurrenceId, newVariantId, label));

  /** Uniform inspector view across all resolved component kinds, unresolved occurrences, and variants. */
  public function inspect(targetId:String):Result<Array<AssemblyParameterState>, String> {
    final current = assembly;
    return (closed || current == null)
      ? Err("No open blueprint assembly") : ComponentAssembly.inspect(current, targetId);
  }

  /** Inspect one parameter on a component occurrence or variant. */
  public function inspectParam(targetId:String, paramName:String):Result<AssemblyParameterState, String> {
    final current = assembly;
    return (closed || current == null)
      ? Err("No open blueprint assembly")
      : ComponentAssembly.inspectParam(current, targetId, paramName);
  }

  /** Current `ComponentLockfile.verify` result against the attached lockfile, or null if none is attached. */
  public function lockfileStatus():Null<LockfileVerification> {
    _ = revision;
    return closed || assembly == null ? null : lockfile.cachedLockVerification;
  }

  /** Whether a lockfile rollback action is currently meaningful (either post-upgrade or drifted version). */
  public function canRollbackLockfile():Bool {
    _ = revision;
    return !closed && assembly != null && lockfile.canRollback();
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
    lockfile.applyCapture(captured, current);
    syncLockfileFields();
    recordHistoryStep("Capture lockfile", before, currentSnapshot());
    lastError = null;
    revision++;
    notifyChanged();
    return Ok(captured);
  }

  /** Explicitly upgrade a component (or all drifted packages/hashes when `componentId == null`) and re-pin lockfile. */
  public function upgradeLockfile(?componentId:String, ?targetVersion:String):Result<LockTransition, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    if (componentId != null && componentId.trim() != "") {
      final planned = switch lockfile.singleComponentUpgrade(source, registry, componentId, targetVersion) {
        case Ok(v): v;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
      _ = try commitTransition(planned.transition.assemblySource, planned.transition.lockSource, planned.previousLock);
      return Ok(planned.transition);
    }
    final outcome = switch lockfile.executeBulkUpgrade(source, current, registry, assetStore, compilation) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return switch outcome {
      case AlreadyClean(tr): Ok(tr);
      case Upgraded(built, tr, capturedLock, currentLock):
        commitBuiltRevision(tr.assemblySource, built, {
          historyLabel: "Upgrade lockfile",
          replaceLockfile: true,
          nextLockSource: capturedLock,
          nextPreviousLock: currentLock,
          clearClashAndOverlay: false
        });
        Ok(tr);
    };
  }

  /** Explicitly roll back a component (or drifted/upgraded components) to a prior pinned lockfile. */
  public function rollbackLockfile(?componentId:String, ?targetLockSource:String):Result<LockTransition, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final planned = switch lockfile.planRollback(source, current, registry, componentId, targetLockSource) {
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
  public function resolvePortLocalPose(occ:ResolvedOccurrence, portName:String):Null<BlueprintPose>
    return BlueprintSessionEdits.resolvePortLocalPose(occ, portName, compiled(occ.id));

  /** Resolve an occurrence's world-space port pose (`occ.pose * localPose`), or null if unresolved. */
  public function resolvePortWorldPose(occ:ResolvedOccurrence, portName:String):Null<BlueprintPose>
    return BlueprintSessionEdits.resolvePortWorldPose(occ, portName, compiled(occ.id));

  /** Collect all resolved local port poses for `occ` (compiled `TopologyAnchor` ports overlaid with live `DatumFrame` ports). */
  public function resolvePortPosesForOccurrence(occ:ResolvedOccurrence):Map<String, BlueprintPose>
    return BlueprintSessionEdits.resolvePortPosesForOccurrence(occ, compiled(occ.id));

  /** Run on-demand `BlueprintIntegrity` checks (rest overlaps + fixed-mate contacts) for the active revision. */
  public function runIntegrityCheck(?options:BlueprintIntegrityOptions):Result<BlueprintIntegrityReport, String> {
    if (fastPreviewActive || preview.previewSourceText != null) cancelParameterPreview();
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final report = compilation.runIntegrityCheck(current, registry, assetStore, options);
    integrityState = {revision: revision, report: report};
    clearLiveJointClashState();
    if (report.isOk()) integrityOverlay.clear();
    else integrityOverlay.updateFromReport(this, report);
    integrityRevision++;
    authoringToolRevision++;
    notifyIntegrityOverlayChanged();
    return Ok(report);
  }

  /** Run an on-demand `BlueprintIntegrity` kinematic sweep across all limited kinematic mates. */
  public function runIntegritySweep(?samplesPerJoint:Int = 3,
      ?options:BlueprintIntegrityOptions):Result<BlueprintSweepReport, String> {
    if (fastPreviewActive || preview.previewSourceText != null) cancelParameterPreview();
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    return compilation.runIntegritySweep(current, registry, assetStore, samplesPerJoint, options);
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

  /** Reload an externally edited `.assembly.hxon` source string from disk against `nextRegistry` in-place. */
  public function reloadExternal(diskSource:String, nextRegistry:ComponentRegistry,
      ?nextAssetStore:AssetStore):Result<EvaluatedAssembly, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final scoped = nextRegistry.fork();
    final store = nextAssetStore ?? assetStore;
    final built = switch compilation.evaluateAndCompile(diskSource, scoped, store, null, true) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldPreviewOwned = clearPreviewState();
    registry = scoped;
    synthesizedPartSourcesById = Map();
    editedPartFiles = Map();
    synthesizedRegistryEpoch = 0;
    assetStore = store;
    source = diskSource;
    savedSource = diskSource;
    installFullSessionReset(built, false);
    refreshLockfileCache();
    BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
    notifyIntegrityOverlayChanged();
    notifyChanged();
    return Ok(built.assembly);
  }

  /**
   * Re-evaluate and recompile the current accepted source against `nextRegistry`, preserving edits and history. Unsaved
   * part edits stay on top of what `nextRegistry` has.
   */
  public function retryWithRegistry(nextRegistry:ComponentRegistry,
      ?nextAssetStore:AssetStore):Result<EvaluatedAssembly, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final scoped = switch withPendingParts(nextRegistry.fork()) {
      case Ok(found): found;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final store = nextAssetStore ?? assetStore;
    final built = switch compilation.evaluateAndCompile(source, scoped, store, null, true) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldPreviewOwned = clearPreviewState();
    registry = scoped;
    adoptPartFiles(nextRegistry);
    if (synthesizedRegistryEpoch > 0) {
      lastRegistryEpoch++;
      synthesizedRegistryEpoch = lastRegistryEpoch;
    }
    assetStore = store;
    installAuthoredAssembly(built.assembly);
    compilation.installCompiled(built, true);
    compileCount = compilation.compileCount;
    refreshLockfileCache();
    lastError = null;
    revision++;
    drawingRevision++;
    parameterPreviewRevision++;
    BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
    notifyChanged();
    inContextEditBacking?.assemblyChanged();
    return Ok(built.assembly);
  }

  /** Active Manifold fast-preview mesh for `occurrenceId` during live parameter drag, or null. */
  public function previewMesh(occurrenceId:String):Null<FastPreviewMesh> {
    _ = revision;
    _ = parameterPreviewRevision;
    return preview.previewMesh(occurrenceId);
  }

  /** Materialized CadKit solid and resolved 3D `ResolvedPort` frames for `occurrenceId`, or null. */
  @:borrowed public function compiled(occurrenceId:String):Null<CompiledBlueprint> {
    _ = revision;
    _ = parameterPreviewRevision;
    final inPreview = preview.compiledInPreview(occurrenceId);
    return inPreview ?? compilation.compiled(occurrenceId);
  }

  /** Committed exact OCCT solid and resolved 3D `ResolvedPort` frames for `occurrenceId`, or null. */
  @:borrowed public function committedCompiled(occurrenceId:String):Null<CompiledBlueprint> {
    _ = drawingRevision;
    return closed ? null : compilation.compiled(occurrenceId);
  }

  /** Sorted occurrence IDs currently materialized in this session. */
  public function compiledIds():Array<String> {
    _ = revision;
    return compilation.compiledIds();
  }

  /** Sorted unique `Blueprint.hash()` content hashes currently referenced by materialized occurrences in this session. */
  public function activeBlueprintHashes():Array<String> {
    _ = revision;
    return compilation.activeBlueprintHashes();
  }

  public function occurrence(occurrenceId:String):Null<ResolvedOccurrence> return assembly?.occurrence(occurrenceId);
  public function unresolvedOccurrence(occurrenceId:String):Null<UnresolvedOccurrence>
    return assembly?.unresolvedOccurrence(occurrenceId);
  public function variant(variantId:String):Null<AssemblyVariant> return assembly?.variant(variantId);
  public function clearError():Void lastError = null;

  /** Clear the last production export status banner. */
  public function clearExportStatus():Void {
    if (lastExportStatus == null) return;
    lastExportStatus = null;
    exportRevision++;
  }

  /** Export the open assembly to an exact world-space OCCT B-Rep STEP file. */
  public function exportStep(outputPath:String):Result<BlueprintExportSummary, String>
    return runExport(() -> BlueprintAssemblyExporter.exportStep(this, outputPath),
      s -> 'Exported STEP (${s.occurrenceCount} parts, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export the open assembly to a world-space binary STL triangle mesh file. */
  public function exportStl(outputPath:String, ?linearDeflection:Float):Result<BlueprintExportSummary, String>
    return runExport(() -> BlueprintAssemblyExporter.exportStl(this, outputPath, linearDeflection),
      s -> 'Exported STL (${s.triangleCount} triangles, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export deterministic schema-v1 BOM JSON (`machinekit.bom` v1). */
  public function exportBomJson(outputPath:String):Result<BlueprintExportSummary, String>
    return runExport(() -> BlueprintAssemblyExporter.exportBomJson(this, outputPath),
      s -> 'Exported BOM JSON (${s.bomLineCount} lines) -> ${s.outputPath}');

  /** Export clean RFC-4180 BOM CSV. */
  public function exportBomCsv(outputPath:String):Result<BlueprintExportSummary, String>
    return runExport(() -> BlueprintAssemblyExporter.exportBomCsv(this, outputPath),
      s -> 'Exported BOM CSV (${s.bomLineCount} lines) -> ${s.outputPath}');

  /** Export a MuJoCo MJCF `.xml` simulation model compiled with OCCT-measured bounds and resolved ports. */
  public function exportMjcf(outputPath:String,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintExportSummary, String>
    return runExport(() -> BlueprintAssemblyExporter.exportMjcf(this, outputPath, precompiledSimModel),
      s -> 'Exported MJCF (${s.bodyCount} bodies, ${s.jointCount} joints) -> ${s.outputPath}');

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as physical-size SVG. */
  public function exportDrawingSvg(outputPath:String):Result<BlueprintExportSummary, String>
    return runExport(() -> BlueprintAssemblyExporter.exportDrawingSvg(this, outputPath),
      s -> 'Exported Drawing SVG (${s.bomLineCount} BOM lines, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as vector PDF/A-2b. */
  public function exportDrawingPdf(outputPath:String):Result<BlueprintExportSummary, String>
    return runExport(() -> BlueprintAssemblyExporter.exportDrawingPdf(this, outputPath),
      s -> 'Exported Drawing PDF (${s.bomLineCount} BOM lines, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as AutoCAD R12 DXF. */
  public function exportDrawingDxf(outputPath:String):Result<BlueprintExportSummary, String>
    return runExport(() -> BlueprintAssemblyExporter.exportDrawingDxf(this, outputPath),
      s -> 'Exported Drawing DXF (${s.bomLineCount} BOM lines, ${s.byteSize} B) -> ${s.outputPath}');

  /** Export all 8 production files (`STEP`, `STL`, `BOM JSON`, `BOM CSV`, `MJCF`, `PDF`, `SVG`, `DXF`) into `outputDir`. */
  public function exportProductionBundle(outputDir:String, ?linearDeflection:Float,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintBundleExportSummary, String> {
    if (closed || assembly == null) return failBundleExport("No open blueprint assembly");
    if (fastPreviewActive || preview.previewSourceText != null) cancelParameterPreview();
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
        lastExportStatus = BlueprintSessionEdits.formatExportOutcome(summary);
        exportRevision++;
      case Err(reason):
        lastError = reason;
        lastExportStatus = 'Export failed: $reason';
        exportRevision++;
    }
  }

  /** Cleanly dispose all compiled OCCT handles and release session state. Safe to call repeatedly. */
  public function close():Void {
    onChanged = null;
    onIntegrityOverlayChanged = null;
    inContextEditBacking?.discard();
    final oldPreviewOwned = clearPreviewState();
    clearConstrainedDragState();
    compilation.close();
    BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
    history.clear();
    authoredAssembly = null;
    assembly = null;
    preview.resetJointOverrides();
    flexJointPreviews = Map();
    parameterErrors = Map();
    snapFromPort = null;
    snapToPort = null;
    lockfile.close();
    syncLockfileFields();
    integrityState = null;
    massState = null;
    clearLiveJointClashState();
    integrityOverlay.clearAll();
    mateTool.cancel();
    jointGizmo.reset();
    synthesizedPartSourcesById = Map();
    editedPartFiles = Map();
    synthesizedRegistryEpoch = 0;
    lastExportStatus = null;
    lastError = null;
    closed = true;
    revision++;
    drawingRevision++;
    integrityRevision++;
    jointPreviewRevision++;
    constrainedDragRevision++;
    parameterPreviewRevision++;
    parameterErrorRevision++;
    authoringToolRevision++;
    exportRevision++;
  }

  public function dispose():Void close();

  function installFullSessionReset(built:CompiledRevision, resetCompileCount:Bool):Void {
    history.clear();
    clearConstrainedDragState();
    authoredAssembly = built.assembly;
    assembly = built.assembly;
    preview.resetJointOverrides();
    syncPreviewFields();
    parameterErrors = Map();
    compilation.installCompiled(built, true, resetCompileCount);
    compileCount = compilation.compileCount;
    integrityState = null;
    clearLiveJointClashState();
    integrityOverlay.clearAll();
    integrityOverlay.updateAssemblyOverlays(this, built.assembly);
    mateTool.cancel();
    jointGizmo.reset();
    inContextEditBacking?.discard();
    lastError = null;
    revision++;
    drawingRevision++;
    integrityRevision++;
    jointPreviewRevision++;
    constrainedDragRevision++;
    parameterPreviewRevision++;
    parameterErrorRevision++;
  }

  function applyTextParameterEdit(targetId:String, errorParamName:String, recordParseError:Bool,
      parse:(EvaluatedAssembly) -> Result<Value, String>,
      apply:(Value) -> Result<Bool, String>):Result<Bool, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final parsed = switch parse(current) {
      case Ok(val): val;
      case Err(reason):
        if (recordParseError) setParamError(targetId, errorParamName, reason);
        lastError = reason;
        return Err(reason);
    };
    return switch apply(parsed) {
      case Ok(changed):
        clearParameterError(targetId, errorParamName);
        Ok(changed);
      case Err(reason):
        setParamError(targetId, errorParamName, reason);
        Err(reason);
    };
  }

  function applyEdit(produce:() -> Result<String, String>):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch produce() {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  function applyIdEdit<T:{id:String, source:String}>(produce:() -> Result<T, String>):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final edited = switch produce() {
      case Ok(result): result;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    _ = try commitCandidate(edited.source);
    return Ok(edited.id);
  }

  function runExport(action:() -> Result<BlueprintExportSummary, String>,
      describe:(BlueprintExportSummary) -> String):Result<BlueprintExportSummary, String> {
    if (closed || assembly == null) return failExport("No open blueprint assembly");
    if (fastPreviewActive || preview.previewSourceText != null) cancelParameterPreview();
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

  function currentSnapshot(captureRegistry:Bool = false):SessionSnapshot
    return {
      source: source,
      lockfileSource: lockfile.lockfileSource,
      previousLockfileSource: lockfile.previousLockfileSource,
      registryEpoch: synthesizedRegistryEpoch,
      registrySnapshot: captureRegistry || synthesizedRegistryEpoch > 0 ? registry.fork() : null,
      synthesizedPartSources: copyStringMap(synthesizedPartSourcesById)
    };

  static function copyStringMap(src:Map<String, String>):Map<String, String> {
    final out = Map<String, String>();
    for (k => v in src) out.set(k, v);
    return out;
  }

  function syncLockfileFields():Void {
    if (lockfilePath != lockfile.lockfilePath) lockfilePath = lockfile.lockfilePath;
    if (lockfileSource != lockfile.lockfileSource) lockfileSource = lockfile.lockfileSource;
    if (lockfileError != lockfile.lockfileError) lockfileError = lockfile.lockfileError;
  }

  function syncPreviewFields():Void {
    if (fastPreviewActive != preview.fastPreviewActive) fastPreviewActive = preview.fastPreviewActive;
    fastPreviewCompileCount = preview.fastPreviewCompileCount;
  }

  function clearPreviewState():Map<String, CompiledBlueprint> {
    final owned = preview.clearPreviewStateOnly();
    inContextRegistry = null;
    syncPreviewFields();
    return owned;
  }

  function clearConstrainedDragState():Void {
    activeConstrainedDrag = null;
    preConstrainedDragAssembly = null;
    dragBoundsCache = Map();
    dragInterferencePairs = [];
    integrityOverlay.clearDragInterference();
    if (constrainedDragActive) constrainedDragActive = false;
  }

  function refreshLockfileCache():Void {
    lockfile.refreshCache(authoredAssembly ?? assembly);
    syncLockfileFields();
  }

  function commitBuiltRevision(candidateSource:String, built:CompiledRevision,
      ?options:CommitRevisionOptions):Void {
    final historyLabel = options?.historyLabel;
    final replaceLockfile = options?.replaceLockfile ?? false;
    final clearClashAndOverlay = options?.clearClashAndOverlay ?? true;
    final promotedPreview = options?.promotedPreview;
    final nextReg = options?.nextRegistry;
    final nextSynth = options?.nextSynthesizedParts;
    final hasRegMutation = nextReg != null;
    final before = historyLabel == null ? null : currentSnapshot(hasRegMutation);
    source = candidateSource;
    if (nextSynth != null) trackPartFiles(nextSynth);
    if (nextReg != null) {
      registry = nextReg;
      if (historyLabel != null) {
        lastRegistryEpoch++;
        synthesizedRegistryEpoch = lastRegistryEpoch;
      }
    }
    if (nextSynth != null) synthesizedPartSourcesById = nextSynth;
    clearConstrainedDragState();
    final oldPreviewOwned = clearPreviewState();
    installAuthoredAssembly(built.assembly);
    compilation.installCompiled(built, hasRegMutation);
    compileCount = compilation.compileCount;
    if (replaceLockfile) {
      lockfile.restore(options?.nextLockSource, options?.nextPreviousLock, authoredAssembly ?? assembly);
      syncLockfileFields();
    } else {
      refreshLockfileCache();
    }
    if (before != null && historyLabel != null) {
      recordHistoryStep(historyLabel, before, currentSnapshot(hasRegMutation));
    }
    if (clearClashAndOverlay) {
      clearLiveJointClashState();
      integrityOverlay.clear();
    }
    integrityOverlay.updateAssemblyOverlays(this);
    lastError = null;
    revision++;
    drawingRevision++;
    parameterPreviewRevision++;
    if (promotedPreview != null) BlueprintCompilationStore.disposeUnretained(oldPreviewOwned, promotedPreview);
    else BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
    if (clearClashAndOverlay) notifyIntegrityOverlayChanged();
    notifyChanged();
    inContextEditBacking?.assemblyChanged();
  }

  function restoreSnapshot(target:SessionSnapshot):Void {
    clearConstrainedDragState();
    final regChanged = target.registryEpoch != synthesizedRegistryEpoch && target.registrySnapshot != null;
    if (target.source == source && !regChanged) {
      final oldPreviewOwned = clearPreviewState();
      BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
      if (authoredAssembly != null) applyActiveAssembly(authoredAssembly);
      lockfile.restore(target.lockfileSource, target.previousLockfileSource, authoredAssembly ?? assembly);
      syncLockfileFields();
      clearAllParameterErrors();
      integrityOverlay.updateAssemblyOverlays(this);
      lastError = null;
      revision++;
      parameterPreviewRevision++;
      notifyChanged();
      inContextEditBacking?.assemblyChanged();
      return;
    }
    final nextReg = regChanged && target.registrySnapshot != null ? target.registrySnapshot.fork() : null;
    final evalReg = nextReg ?? registry;
    final built = switch compilation.evaluateAndCompile(target.source, evalReg, assetStore, null, regChanged) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        throw Exception(reason);
    };
    if (regChanged) synthesizedRegistryEpoch = target.registryEpoch;
    clearAllParameterErrors();
    commitBuiltRevision(target.source, built, {
      replaceLockfile: true,
      nextLockSource: target.lockfileSource,
      nextPreviousLock: target.previousLockfileSource,
      clearClashAndOverlay: true,
      nextRegistry: nextReg,
      nextSynthesizedParts: regChanged ? copyStringMap(target.synthesizedPartSources) : null
    });
  }

  function recordHistoryStep(label:String, before:SessionSnapshot, after:SessionSnapshot):Void {
    final bytes = before.source.byteLength() + after.source.byteLength()
      + (before.lockfileSource == null ? 0 : before.lockfileSource.byteLength())
      + (after.lockfileSource == null ? 0 : after.lockfileSource.byteLength());
    history.record(EditOperation(label, () -> restoreSnapshot(after), () -> restoreSnapshot(before),
      estimatedRetainedBytes: bytes));
  }

  function commitTransition(candidateSource:String, nextLockSource:Null<String>,
      nextPreviousLock:Null<String>):Result<Bool, String> {
    final built = switch compilation.evaluateAndCompile(candidateSource, registry, assetStore, null, false) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    commitBuiltRevision(candidateSource, built, {
      historyLabel: "Blueprint assembly transition",
      replaceLockfile: true,
      nextLockSource: nextLockSource,
      nextPreviousLock: nextPreviousLock,
      clearClashAndOverlay: true
    });
    return Ok(true);
  }

  function commitCandidate(candidateSource:String,
      historyLabel:String = "Edit blueprint assembly"):Result<Bool, String> {
    if (candidateSource == source) {
      if (fastPreviewActive || preview.previewSourceText != null) {
        cancelParameterPreview();
        return Ok(true);
      }
      lastError = null;
      return Ok(false);
    }
    final built = switch compilation.evaluateAndCompile(candidateSource, registry, assetStore, null, false) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    commitBuiltRevision(candidateSource, built, {
      historyLabel: historyLabel,
      clearClashAndOverlay: true
    });
    return Ok(true);
  }

  function notifyChanged():Void {
    // The reticle follows every edit, undo and joint move while it is shown.
    if (massOverlayVisible) integrityOverlay.setMassSummary(massSummary);
    final cb = onChanged;
    if (cb != null) cb();
  }

  function notifyIntegrityOverlayChanged():Void {
    final cb = onIntegrityOverlayChanged;
    if (cb != null) cb();
  }

  function installAuthoredAssembly(nextAuthored:EvaluatedAssembly):Void {
    authoredAssembly = nextAuthored;
    applyActiveAssembly(nextAuthored);
  }

  function applyActiveAssembly(base:EvaluatedAssembly):Void {
    assembly = preview.applyActiveAssembly(base, registry);
  }

  function applyJointOverrides(base:EvaluatedAssembly, nextOverrides:Map<String, Float>):Result<Void, String> {
    final applied = switch preview.applyJointOverrides(base, nextOverrides, registry) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    assembly = applied.assembly;
    lastError = null;
    jointPreviewRevision++;
    integrityOverlay.updateAssemblyOverlays(this, applied.assembly);
    if (liveJointClashCheck && (!applied.unchanged || !liveJointCheckActive)) {
      runLiveJointClashCheck(applied.assembly);
    }
    notifyChanged();
    return Ok();
  }

  function runLiveJointClashCheck(targetAssembly:EvaluatedAssembly, notify:Bool = true):Void {
    if (closed || fastPreviewActive || !compilation.allOccurrencesCompiled(targetAssembly)) return;
    final opts = BlueprintSessionEdits.resolveIntegrityOptions(null, assetStore, blueprintCache);
    final check = BlueprintPreviewController.checkLiveJointClash(targetAssembly, compilation.compiledById, opts);
    liveJointClashCount = check.clashCount;
    liveJointMaxOverlapMm3 = check.maxOverlapMm3;
    liveJointCheckActive = true;
    if (check.clashCount > 0) integrityOverlay.updateFromReport(this, check.report, false);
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

  function setParamError(targetId:String, paramName:String, message:String):Void {
    parameterErrors.set(BlueprintSessionEdits.paramErrorKey(targetId, paramName), message);
    parameterErrorRevision++;
  }
}
