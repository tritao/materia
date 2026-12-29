package materia.sim.blueprint.ui;

import app.core.editor.viewport.ActiveViewportTool;
import haxeon.ui.hxon.HxonCodeState;
import std.schema.HxonSourceLinks.HxonSourceLocation;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.parametric.AssetStore;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.ExternalFeatureProvider;
import materia.cad.parametric.BlueprintCompiler.FastPreviewMesh;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityReport;
import materia.cad.parametric.BlueprintIntegrity.BlueprintSweepReport;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.ui.HxonDocumentSession;
import materia.cad.ui.MechanicalDrawingSession.DrawingAssemblySource;
import materia.cad.ui.MechanicalDrawingSession.DrawingDetailPartInput;
import materia.cad.ui.MechanicalDrawingSession.DrawingSourceSnapshot;
import materia.cad.ui.SectionPlaneTool;
import materia.cad.ui.SectionPlaneTool.SectionFaceSource;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.component.MassBudget.AssemblyMassSummary;
import materia.component.commands.BuiltinBlueprints;
import materia.component.commands.ExtensionCatalog;
import haxeon.ui.editing.EditHistory;
import materia.extensions.MateriaExtensions;
import materia.project.authoring.BlueprintLockfileController;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.AssemblyParameterState;
import materia.project.authoring.ComponentAssembly.AssemblyPatternOptions;
import materia.project.authoring.ComponentAssembly.AssemblyVariant;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.authoring.ComponentAssembly.UnresolvedOccurrence;
import materia.project.authoring.ComponentLockfile.LockTransition;
import materia.project.authoring.ComponentLockfile.LockVerification;
import materia.project.authoring.ComponentProjectDiscovery;
import materia.project.authoring.ConstrainedAssemblyDrag.ConstrainedAssemblyDragUpdate;
import materia.sim.assembly.AssemblySimModel;
import materia.sim.blueprint.BlueprintSimulationBridge.BlueprintSceneSource;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintBundleExportSummary;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportSummary;
import materia.sim.blueprint.ui.BlueprintCompilationStore.CompiledRevision;
import materia.sim.blueprint.ui.BlueprintDragInterference.DragInterferencePair;
import materia.sim.blueprint.ui.BlueprintKinematicController.FlexibleSubAssemblyJointState;
import materia.sim.blueprint.ui.BlueprintKinematicController.KinematicJointState;
import materia.sim.blueprint.ui.BlueprintPersistenceCoordinator.PendingPartSave;
import materia.sim.blueprint.ui.BlueprintQuantityInput.DisplayUnitSystem;
import materia.sim.blueprint.ui.BlueprintRevisionHistory.CommitRevisionOptions;
import materia.sim.blueprint.ui.BlueprintSessionEdits.AddBomItemOptions;
import materia.sim.blueprint.ui.BlueprintSessionEdits.AddComponentOptions;
import materia.sim.blueprint.ui.BlueprintSessionEdits.AddConnectionOptions;
import materia.sim.blueprint.ui.BlueprintSessionEdits.AssemblyMateEditSpec;
import materia.sim.blueprint.ui.BlueprintSessionEdits.SnapMateOptions;
import std.Observable;
import std.expression.Value;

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
  public private(set) var assembly:Null<EvaluatedAssembly>;
  public private(set) var registry:ComponentRegistry;
  public private(set) var revision:Int = 0;
  public private(set) var drawingRevision:Int = 0;
  public var dragClearanceThresholdMm:Float = BlueprintDragInterference.DEFAULT_CLEARANCE_MM;
  public private(set) var authoringToolRevision:Int = 0;
  public private(set) var snapFromPort:Null<String> = null;
  public private(set) var snapToPort:Null<String> = null;
  public private(set) var lastError:Null<String>;
  public private(set) var closed:Bool = false;

  public var path:Null<String> {
    get return parts.persistence.path;
  }
  public var lockfilePath:Null<String> {
    get return parts.persistence.lockfile.lockfilePath;
  }
  public var lockfileSource:Null<String> {
    get return parts.persistence.lockfile.lockfileSource;
  }
  public var lockfileError:Null<String> {
    get return parts.persistence.lockfile.lockfileError;
  }
  public var integrityRevision:Int {
    get return parts.integrity.integrityRevision;
  }
  public var liveJointClashCheck:Bool {
    get return parts.integrity.liveJointClashCheck;
  }
  public var liveJointClashCount:Int {
    get return parts.integrity.liveJointClashCount;
  }
  public var liveJointMaxOverlapMm3:Float {
    get return parts.integrity.liveJointMaxOverlapMm3;
  }
  public var liveJointCheckActive:Bool {
    get return parts.integrity.liveJointCheckActive;
  }
  public var jointPreviewRevision:Int {
    get return parts.kinematics.jointPreviewRevision;
  }
  public var constrainedDragActive:Bool {
    get return parts.kinematics.constrainedDragActive;
  }
  public var constrainedDragRevision:Int {
    get return parts.kinematics.constrainedDragRevision;
  }
  public var dragInterferencePairs:Array<DragInterferencePair> {
    get return parts.kinematics.dragInterferencePairs;
  }
  public var parameterPreviewRevision:Int {
    get return parts.parameters.parameterPreviewRevision;
  }
  public private(set) var fastPreviewActive:Bool = false;
  public var parameterErrorRevision:Int {
    get return parts.parameters.parameterErrorRevision;
  }
  public var displayUnitSystem:DisplayUnitSystem {
    get return parts.parameters.displayUnitSystem;
  }
  public var explodeFactor:Float {
    get return parts.display.explodeFactor;
  }
  public var explodeRevision:Int {
    get return parts.display.explodeRevision;
  }
  /** Whether the 3D viewport shows the centre-of-gravity reticle. */
  public var massOverlayVisible:Bool {
    get return parts.display.massOverlayVisible;
  }
  public var exportRevision:Int {
    get return parts.exports.exportRevision;
  }
  public var lastExportStatus:Null<String> {
    get return parts.exports.lastExportStatus;
  }
  public var blueprintCache:CompiledBlueprintCache {
    get return compilation.blueprintCache;
  }
  public var compileCount:Int {
    get return compilation.compileCount;
  }
  public var fastPreviewCompileCount:Int {
    get return preview.fastPreviewCompileCount;
  }

  /** Unified interactive 3D click-to-mate controller (named ports + raw B-Rep faces/axes). */
  public var mateTool:BlueprintMateTool {
    get return parts.mateTool;
  }
  /** Interactive 3D kinematic joint-drag gizmo controller for this session. */
  public var jointGizmo:BlueprintJointGizmo {
    get return parts.jointGizmo;
  }
  /** Edits the part behind one occurrence in its place in this assembly. */
  public var inContextEdit:BlueprintInContextEdit {
    get return parts.inContextEdit;
  }
  /** Live 3D clash & floating-mate highlight state derived from `runIntegrityCheck()`. */
  @:unobservable public final integrityOverlay:BlueprintIntegrityOverlay = BlueprintIntegrityOverlay();

  /** Optional listener invoked after every accepted state mutation (edit, undo, redo, retry). */
  @:unobservable public var onChanged:Null<() -> Void> = null;
  /** Optional listener invoked whenever 3D integrity clash/floating highlights change. */
  @:unobservable public var onIntegrityOverlayChanged:Null<() -> Void> = null;

  /** Whoever opened the session closes it: `BlueprintSessionResources` for a document. */
  @:unobservable @:borrowed internal var assetStore:Null<AssetStore>;
  @:unobservable internal var authoredAssembly:Null<EvaluatedAssembly> = null;
  @:unobservable internal final compilation:BlueprintCompilationStore;
  @:unobservable internal final parts:BlueprintSessionParts;
  @:unobservable internal final preview:BlueprintPreviewController = BlueprintPreviewController();
  /** The tools of the scene that shows this session, once one does. */
  @:unobservable var viewportTools:Null<ActiveViewportTool> = null;

  /**
   * Mass, centre of gravity and inertia of the assembly as posed now, or null when none is open. Worked out on first
   * use after a change, from solids measured once per blueprint hash. A part in live preview counts as its box.
   */
  public var massSummary:Null<AssemblyMassSummary> {
    get return parts.display.massSummary();
  }
  /** How many solids this session has measured for its mass properties. */
  public var massMeasurements:Int {
    get return parts.display.massMeasurements();
  }
  public var canUndo:Bool {
    get return parts.revisions.canUndo;
  }
  public var canRedo:Bool {
    get return parts.revisions.canRedo;
  }
  public var undoCount:Int {
    get return parts.revisions.undoCount;
  }
  public var redoCount:Int {
    get return parts.revisions.redoCount;
  }
  public var isLockfileDirty:Bool {
    get return parts.persistence.isLockfileDirty();
  }
  /** Whether the assembly, its lockfile or a part edited in it differs from what was last saved. */
  public var isDirty:Bool {
    get return parts.persistence.isDirty();
  }

  /** `externalFeature` supplies the solids of feature kinds that `BlueprintCompiler` does not know. */
  public function new(?registry:ComponentRegistry, ?assetStore:AssetStore,
      ?history:EditHistory, ?blueprintCache:CompiledBlueprintCache,
      ?externalFeature:ExternalFeatureProvider) {
    this.registry = registry == null ? ComponentRegistry() : registry.fork();
    this.assetStore = assetStore;
    this.compilation = BlueprintCompilationStore(blueprintCache, externalFeature);
    this.parts = BlueprintSessionParts(this, history ?? EditHistory());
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

  public function extractMainDrawingSource():Result<Null<DrawingSourceSnapshot>, String>
    return parts.exports.extractMainDrawingSource();

  public function extractDetailPartSources():Array<DrawingDetailPartInput>
    return parts.exports.extractDetailPartSources();

  public function currentExplodeFactor():Float return explodeFactor;

  public function suggestedDrawingFileName(ext:String):Null<String>
    return parts.exports.suggestedDrawingFileName(ext);

  public function exportComposedDrawing(sheet:materia.drawing.Sheet, path:String, ext:String, fallbackName:String,
      bomLineCount:Int):Null<Result<Void, String>>
    return parts.exports.exportComposedDrawing(sheet, path, ext, fallbackName, bomLineCount);

  public function recordDrawingExportOutcome(outcome:Result<Void, String>, path:String, ext:String,
      fallbackName:String, bomLineCount:Int):Void
    parts.exports.recordDrawingExportOutcome(outcome, path, ext, fallbackName, bomLineCount);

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
    final scoped = registry.fork();
    final store = assetStore ?? this.assetStore;
    final built = try note(compilation.evaluateAndCompile(source, scoped, store, null, true));
    final previousPreviewOwned = parts.parameters.clearPreviewState();
    this.registry = scoped;
    this.assetStore = store;
    this.source = source;
    parts.persistence.resetEdits(source);
    parts.persistence.detach();
    this.snapFromPort = null;
    this.snapToPort = null;
    this.preview.resetCompileCount();
    this.closed = false;
    installFullSessionReset(built, true);
    parts.exports.reset();
    BlueprintCompilationStore.disposeUnique(previousPreviewOwned);
    notifyIntegrityOverlayChanged();
    notifyChanged();
    return Ok(built.assembly);
  }

  /** Conventional sibling lockfile path (`materia.lock.hxon`) beside an assembly or project file. */
  public static function siblingLockfilePath(filePath:String):String
    return BlueprintLockfileController.siblingLockfilePath(filePath);

  /** Associate an opened in-memory assembly with its path on disk without re-reading the assembly file. */
  public function attachPath(filePath:Null<String>,
      ?extraLockSearchPaths:Array<String>):Void parts.persistence.attachPath(filePath, extraLockSearchPaths);

  /** Attach (or clear when `lockSource == null`) an in-memory lockfile string for verification and transitions. */
  public function attachLockfile(lockSource:Null<String>, ?lockPath:String,
      markClean:Bool = true):Void parts.persistence.attachLockfile(lockSource, lockPath, markClean);

  /** Record that the current source has been written to `savedPath` (e.g. via `ProjectPersistence.save`). */
  public function markSaved(savedPath:String):Void parts.persistence.markSaved(savedPath);

  /** Open an ADR-006 `.assembly.hxon` file from disk against a scoped `ComponentRegistry`. */
  public function openFile(filePath:String, registry:ComponentRegistry,
      ?assetStore:AssetStore):Result<EvaluatedAssembly, String>
    return parts.persistence.openFile(filePath, registry, assetStore);

  /** The edited parts that differ from their last saved text, by ID. */
  public function pendingPartSaves():Array<PendingPartSave>
    return parts.persistence.pendingPartSaves();

  /** Write every edited part back to the file it came from, or none of them when a file changed on disk since. */
  public function savePartEdits():Result<Void, String>
    return parts.persistence.savePartEdits();

  /** The text part `componentId` would be saved with, or null when it is neither edited nor read from a file. */
  public function editablePartSource(componentId:String):Null<String>
    return parts.persistence.editablePartSource(componentId);

  /** Write the edited parts, then the accepted assembly source and any dirty lockfile, each atomically. */
  public function save(?targetPath:String):Result<String, String>
    return parts.persistence.save(targetPath);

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
    final current = restAssembly();
    return current == null ? null : BlueprintSessionEdits.sourceLocation(current, path, id);
  }

  /** Reverse lookup: authored HXON block `#id` (without `#`) covering 1-based `line` in this assembly, or null. */
  public function blockIdAtLine(line:Int):Null<String> {
    final current = restAssembly();
    return current == null ? null : BlueprintSessionEdits.blockIdAtLine(current, line);
  }

  /** Focus an authored assembly `#id` in `codeState` against the assembly HXON source without modifying the document. */
  public function focusBlock(id:String, ?codeState:HxonCodeState):Bool {
    final current = restAssembly();
    return current == null ? false : BlueprintSessionEdits.focusBlock(current, path, source, id, codeState);
  }

  /** Set the active display unit system (`Metric` or `Imperial`) for inspector formatting and bare-number input. */
  public function setDisplayUnitSystem(system:DisplayUnitSystem):Void parts.parameters.setDisplayUnitSystem(system);

  /** Toggle between `Metric` and `Imperial` display unit systems and return the newly active system. */
  public function toggleDisplayUnitSystem():DisplayUnitSystem
    return parts.parameters.toggleDisplayUnitSystem();

  /** Inline validation error for `(targetId, paramName)`, or null if valid. */
  public function parameterError(targetId:String, paramName:String):Null<String>
    return parts.parameters.parameterError(targetId, paramName);

  /** Clear any stored inline validation error for `(targetId, paramName)`. */
  public function clearParameterError(targetId:String,
      paramName:String):Void parts.parameters.clearParameterError(targetId, paramName);

  /** Parse and apply a raw text parameter value (with physical unit conversion) as one undo step. */
  public function setParameterFromText(targetId:String, paramName:String, rawText:String):Result<Bool, String>
    return parts.parameters.setParameterFromText(targetId, paramName, rawText);

  /** Parse and apply a raw text host input value (with physical unit conversion and validation) as one undo step. */
  public function setHostParameterFromText(occurrenceId:String, hostName:String,
      rawText:String):Result<Bool, String>
    return parts.parameters.setHostParameterFromText(occurrenceId, hostName, rawText);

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
  public function flexibleSubAssemblyJoints():Array<FlexibleSubAssemblyJointState>
    return parts.kinematics.flexibleSubAssemblyJoints();

  /** Scrub a flexible sub-assembly instance's internal joint live without dirtying `.assembly.hxon`. */
  public function setFlexibleJointPreview(occId:String, jointId:String, value:Float):Result<Float, String>
    return parts.kinematics.setFlexibleJointPreview(occId, jointId, value);

  /** Commit live previewed flexible sub-assembly joint overrides into `.assembly.hxon` as one undo step. */
  public function commitFlexibleJointOverrides(occId:String):Result<Bool, String>
    return parts.kinematics.commitFlexibleJointOverrides(occId);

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

  /** Commit a mate with any synthesized `TopologyAnchor` ports of `nextRegistry` as ONE undoable edit. */
  public function commitMateWithRegistry(spec:AssemblyMateEditSpec, ?nextRegistry:ComponentRegistry,
      ?synthesizedParts:Map<String, String>):Result<String, String>
    return parts.persistence.commitMateWithRegistry(spec, nextRegistry, synthesizedParts);

  /** Open a part's source with this session's assets, for reading its solid and drafting edits. The caller disposes it. */
  public function openPartDocument(partSource:String):Result<HxonDocumentSession, String>
    return parts.persistence.openPartDocument(partSource);

  /** Show every occurrence of part `componentId` as `partSource` builds it, leaving the committed revision alone. */
  public function previewInContextPart(componentId:String, partSource:String):Result<Void, String>
    return parts.persistence.previewInContextPart(componentId, partSource);

  /** Replace the source of part `componentId` as ONE undoable edit. False when it already is `partSource`. */
  public function commitInContextPartEdit(componentId:String, partSource:String, label:String):Result<Bool, String>
    return parts.persistence.commitInContextPartEdit(componentId, partSource, label);

  /** Latest `.part.hxon` source for `componentId` when it was edited in this session, or null. */
  public function synthesizedPartSource(componentId:String):Null<String>
    return parts.persistence.synthesizedPartSource(componentId);

  /** Notify reactive inspector and viewport subscribers that 3D authoring tool state changed. */
  public function notifyAuthoringToolChanged():Void authoringToolRevision++;

  /** Have the scene redraw its highlights after an in-context edit started or ended. */
  public function notifyInContextEditChanged():Void {
    authoringToolRevision++;
    notifyIntegrityOverlayChanged();
  }

  /** Toggle interactive 3D click-to-mate mode and return whether it is now active. */
  public function toggleMateMode(staged:Bool = false):Bool return mateTool.toggle(staged);

  /** The tools of `scene`, which shows this session from now on. Click-to-mate belongs to the session, so it joins here. */
  public function bindViewportTools(scene:SceneSurface):ActiveViewportTool {
    final tools = ActiveViewportTool.of(scene);
    viewportTools = tools;
    final faces:SectionFaceSource = BlueprintSectionFaces(this);
    scene.extensions.set(SectionPlaneTool.FACES_KEY, faces);
    if (mateTool.active && tools.activeId() == null) tools.activate(mateTool);
    return tools;
  }

  /** Put away whichever other tool has the pointer, for click-to-mate to take it. */
  internal function claimViewportForMate():Void viewportTools?.activate(mateTool);

  /** Exit interactive 3D click-to-mate mode cleanly. */
  public function cancelMateMode():Void mateTool.cancel();

  /** Set the interactive assembly explode factor in `[0.0 .. 1.0]`. */
  public function setExplodeFactor(next:Float):Void parts.display.setExplodeFactor(next);

  /** Display pose for `occ`: rest pose at `explodeFactor == 0`, or radially exploded pose. */
  public function displayPose(occ:ResolvedOccurrence):BlueprintPose
    return BlueprintPreviewController.displayPoseFor(evaluated(), occ, explodeFactor);

  /** Committed display pose for `occ` (subscribing only to `drawingRevision` / `explodeFactor`). */
  public function committedDisplayPose(occ:ResolvedOccurrence):BlueprintPose
    return BlueprintPreviewController.displayPoseFor(committedAssembly(), occ, explodeFactor);

  /** Toggle live 3D clash & floating-mate highlights on or off. */
  public function setIntegrityHighlightsEnabled(nextEnabled:Bool):Void parts.integrity
    .setIntegrityHighlightsEnabled(nextEnabled);

  /** Enable or disable live zero-recompile clash checking while scrubbing kinematic joints. */
  public function setLiveJointClashCheck(enabled:Bool):Void parts.integrity.setLiveJointClashCheck(enabled);

  /** Show or hide the centre-of-gravity reticle and principal axes in the 3D viewport. */
  public function setMassOverlayVisible(visible:Bool):Void parts.display.setMassOverlayVisible(visible);

  /** Clear all active 3D clash & floating-mate highlights without discarding the assembly state. */
  public function clearIntegrityHighlights():Void parts.integrity.clearIntegrityHighlights();

  /** Whether occurrence `#occurrenceId` is currently auto-positioned by rigid/kinematic mates rather than pinned. */
  public function isAutoPosed(occurrenceId:String):Bool {
    final current = restAssembly();
    return current != null && BlueprintSessionEdits.isAutoPosed(current, occurrenceId);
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
    parts.parameters.noteInputChanged();
  }

  /** Set the draft target `"occ.port"` selection for the inspector's Snap Fixed Mate control. */
  public function setSnapToPort(portRef:Null<String>):Void {
    snapToPort = portRef;
    parts.parameters.noteInputChanged();
  }

  /** All kinematic mates (`prismatic`, `revolute`, `continuous`) with limits, home, authored, and live preview values. */
  public function kinematicJoints():Array<KinematicJointState>
    return parts.kinematics.kinematicJoints();

  /** Whether any live kinematic joint preview currently differs from its authored `.assembly.hxon` value. */
  public function hasDirtyJointPreview():Bool
    return parts.kinematics.hasDirtyJointPreview();

  /** Scrub a kinematic joint live without modifying or dirtying `.assembly.hxon`. */
  public function setJointPreview(jointKey:String, value:Float):Result<Float, String>
    return parts.kinematics.setJointPreview(jointKey, value);

  /** Reset a single kinematic joint's live preview coordinate to its authored `home` value. */
  public function resetJointToHome(jointKey:String):Result<Float, String>
    return parts.kinematics.resetJointToHome(jointKey);

  /** Reset all kinematic joints' live preview coordinates to their authored `home` values in one update. */
  public function resetJointsToHome():Result<Bool, String>
    return parts.kinematics.resetJointsToHome();

  /** Persist all currently previewed kinematic joint values into `.assembly.hxon` as one undoable edit. */
  public function commitJointValues():Result<Bool, String>
    return parts.kinematics.commitJointValues();

  /** Begin a live constrained drag of `#occurrenceId`, grabbed at a world point in assembly length units. */
  public function beginConstrainedDrag(occurrenceId:String, grabX:Float, grabY:Float,
      grabZ:Float):Result<Bool, String>
    return parts.kinematics.beginConstrainedDrag(occurrenceId, grabX, grabY, grabZ);

  /** Move the active constrained drag toward a world point in assembly length units, without recompiling. */
  public function updateConstrainedDrag(targetX:Float, targetY:Float,
      targetZ:Float):Result<ConstrainedAssemblyDragUpdate, String>
    return parts.kinematics.updateConstrainedDrag(targetX, targetY, targetZ);

  /** End an active constrained drag session while keeping live dragged poses as a non-dirty preview. */
  public function finishConstrainedDragPreview():Void parts.kinematics.finishConstrainedDragPreview();

  /** Commit the active constrained drag (joint values and free poses) as ONE undoable edit. */
  public function commitConstrainedDrag():Result<Bool, String>
    return parts.kinematics.commitConstrainedDrag();

  /** Cancel the active constrained drag and restore pre-drag poses cleanly with zero OCCT leaks. */
  public function cancelConstrainedDrag():Void parts.kinematics.cancelConstrainedDrag();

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
  public function previewSource(candidateSource:String, circularSegments:Int = 0):Result<Bool, String>
    return parts.parameters.previewSource(candidateSource, circularSegments);

  /** Live-preview a parameter change on a component occurrence or shared variant via Manifold fast preview. */
  public function previewParameter(targetId:String, paramName:String, value:Null<Value>,
      circularSegments:Int = 0):Result<Bool, String>
    return parts.parameters.previewParameter(targetId, paramName, value, circularSegments);

  /** Promote the active Manifold parameter preview into one undoable exact OCCT edit. */
  public function commitParameterPreview(label:String = "Edit blueprint parameter"):Result<Bool, String>
    return parts.parameters.commitParameterPreview(label);

  /** Cancel any active Manifold parameter preview, disposing temporary preview resources and restoring `authoredAssembly`. */
  public function cancelParameterPreview():Void parts.parameters.cancelParameterPreview();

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
  public function inspect(targetId:String):Result<Array<AssemblyParameterState>, String>
    return ComponentAssembly.inspect(try openAssembly(), targetId);

  /** Inspect one parameter on a component occurrence or variant. */
  public function inspectParam(targetId:String, paramName:String):Result<AssemblyParameterState, String>
    return ComponentAssembly.inspectParam(try openAssembly(), targetId, paramName);

  /** Current `ComponentLockfile.verify` result against the attached lockfile, or null if none is attached. */
  public function lockfileStatus():Null<LockVerification>
    return parts.persistence.lockfileStatus();

  /** Whether a lockfile rollback action is currently meaningful (either post-upgrade or drifted version). */
  public function canRollbackLockfile():Bool
    return parts.persistence.canRollbackLockfile();

  /** Deterministically capture a canonical `.lock.hxon` for the current evaluated assembly as one undo step. */
  public function captureLockfile():Result<String, String>
    return parts.persistence.captureLockfile();

  /** Explicitly upgrade a component (or all drifted packages/hashes when `componentId == null`) and re-pin lockfile. */
  public function upgradeLockfile(?componentId:String, ?targetVersion:String):Result<LockTransition, String>
    return parts.persistence.upgradeLockfile(componentId, targetVersion);

  /** Explicitly roll back a component (or drifted/upgraded components) to a prior pinned lockfile. */
  public function rollbackLockfile(?componentId:String, ?targetLockSource:String):Result<LockTransition, String>
    return parts.persistence.rollbackLockfile(componentId, targetLockSource);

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
  public function runIntegrityCheck(?options:BlueprintIntegrityOptions):Result<BlueprintIntegrityReport, String>
    return parts.integrity.runIntegrityCheck(options);

  /** Run an on-demand `BlueprintIntegrity` kinematic sweep across all limited kinematic mates. */
  public function runIntegritySweep(?samplesPerJoint:Int = 3,
      ?options:BlueprintIntegrityOptions):Result<BlueprintSweepReport, String>
    return parts.integrity.runIntegritySweep(samplesPerJoint, options);

  /** Last integrity report for the current accepted revision, or null if unchecked or stale after an edit. */
  public function lastIntegrityReport():Null<BlueprintIntegrityReport>
    return parts.integrity.lastIntegrityReport();

  /** Undo the previous accepted edit, restoring exact source, lockfile, blueprint hashes, and compiled solids. */
  public function undo():Result<Bool, String> return parts.revisions.undo();

  /** Redo the most recently undone edit, restoring exact source, lockfile, blueprint hashes, and compiled solids. */
  public function redo():Result<Bool, String> return parts.revisions.redo();

  /** Reload an externally edited `.assembly.hxon` source string from disk against `nextRegistry` in-place. */
  public function reloadExternal(diskSource:String, nextRegistry:ComponentRegistry,
      ?nextAssetStore:AssetStore):Result<EvaluatedAssembly, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final scoped = nextRegistry.fork();
    final store = nextAssetStore ?? assetStore;
    final built = try note(compilation.evaluateAndCompile(diskSource, scoped, store, null, true));
    final oldPreviewOwned = parts.parameters.clearPreviewState();
    registry = scoped;
    assetStore = store;
    source = diskSource;
    parts.persistence.resetEdits(diskSource);
    installFullSessionReset(built, false);
    parts.persistence.refreshLockfileCache();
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
    final scoped = try note(parts.persistence.withPendingParts(nextRegistry.fork()));
    final store = nextAssetStore ?? assetStore;
    final built = try note(compilation.evaluateAndCompile(source, scoped, store, null, true));
    final oldPreviewOwned = parts.parameters.clearPreviewState();
    registry = scoped;
    parts.persistence.adoptPartFiles(nextRegistry);
    parts.revisions.registryReloaded();
    assetStore = store;
    installAuthoredAssembly(built.assembly);
    compilation.installCompiled(built, true);
    parts.persistence.refreshLockfileCache();
    lastError = null;
    revision++;
    drawingRevision++;
    parts.parameters.notePreviewChanged();
    BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
    notifyChanged();
    inContextEdit.assemblyChanged();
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

  /** Export the open assembly to an exact world-space OCCT B-Rep STEP file. */
  public function exportStep(outputPath:String):Result<BlueprintExportSummary, String>
    return parts.exports.exportStep(outputPath);

  /** Export the open assembly to a world-space binary STL triangle mesh file. */
  public function exportStl(outputPath:String, ?linearDeflection:Float):Result<BlueprintExportSummary, String>
    return parts.exports.exportStl(outputPath, linearDeflection);

  /** Export deterministic schema-v1 BOM JSON (`machinekit.bom` v1). */
  public function exportBomJson(outputPath:String):Result<BlueprintExportSummary, String>
    return parts.exports.exportBomJson(outputPath);

  /** Export clean RFC-4180 BOM CSV. */
  public function exportBomCsv(outputPath:String):Result<BlueprintExportSummary, String>
    return parts.exports.exportBomCsv(outputPath);

  /** Export a MuJoCo MJCF `.xml` simulation model compiled with OCCT-measured bounds and resolved ports. */
  public function exportMjcf(outputPath:String,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintExportSummary, String>
    return parts.exports.exportMjcf(outputPath, precompiledSimModel);

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as physical-size SVG. */
  public function exportDrawingSvg(outputPath:String):Result<BlueprintExportSummary, String>
    return parts.exports.exportDrawingSvg(outputPath);

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as vector PDF/A-2b. */
  public function exportDrawingPdf(outputPath:String):Result<BlueprintExportSummary, String>
    return parts.exports.exportDrawingPdf(outputPath);

  /** Export a multi-view 2D engineering drawing sheet (with BOM table) as AutoCAD R12 DXF. */
  public function exportDrawingDxf(outputPath:String):Result<BlueprintExportSummary, String>
    return parts.exports.exportDrawingDxf(outputPath);

  /** Export all 8 production files (`STEP`, `STL`, `BOM JSON`, `BOM CSV`, `MJCF`, `PDF`, `SVG`, `DXF`) into `outputDir`. */
  public function exportProductionBundle(outputDir:String, ?linearDeflection:Float,
      ?precompiledSimModel:AssemblySimModel):Result<BlueprintBundleExportSummary, String>
    return parts.exports.exportProductionBundle(outputDir, linearDeflection, precompiledSimModel);

  /** Record the outcome of an externally driven production drawing export on the UI thread. */
  public function recordExportOutcome(result:Result<BlueprintExportSummary, String>):Void parts.exports
    .recordExportOutcome(result);

  /** Cleanly dispose all compiled OCCT handles and release session state. Safe to call repeatedly. */
  public function close():Void {
    onChanged = null;
    onIntegrityOverlayChanged = null;
    inContextEdit.discard();
    final oldPreviewOwned = parts.parameters.clearPreviewState();
    parts.kinematics.close();
    compilation.close();
    BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
    parts.revisions.reset();
    authoredAssembly = null;
    assembly = null;
    preview.resetJointOverrides();
    snapFromPort = null;
    snapToPort = null;
    parts.persistence.close();
    parts.display.reset();
    parts.integrity.reset();
    integrityOverlay.clearAll();
    mateTool.cancel();
    jointGizmo.reset();
    parts.parameters.reset();
    parts.exports.reset();
    lastError = null;
    closed = true;
    revision++;
    drawingRevision++;
    authoringToolRevision++;
  }

  public function dispose():Void close();

  function installFullSessionReset(built:CompiledRevision, resetCompileCount:Bool):Void {
    parts.revisions.reset();
    parts.kinematics.reset();
    authoredAssembly = built.assembly;
    assembly = built.assembly;
    preview.resetJointOverrides();
    parts.parameters.reset();
    compilation.installCompiled(built, true, resetCompileCount);
    parts.integrity.reset();
    integrityOverlay.clearAll();
    integrityOverlay.updateAssemblyOverlays(this, built.assembly);
    mateTool.cancel();
    jointGizmo.reset();
    inContextEdit.discard();
    lastError = null;
    revision++;
    drawingRevision++;
  }

  /** The assembly without its joint previews, or null when none is open. */
  function restAssembly():Null<EvaluatedAssembly> return closed ? null : authoredAssembly ?? assembly;

  function openAssembly():Result<EvaluatedAssembly, String>
    return closed || assembly == null ? Err("No open blueprint assembly") : Ok(assembly);

  /** Record why an action was refused. */
  internal function reject<T>(reason:String):Result<T, String> {
    lastError = reason;
    return Err(reason);
  }

  /** Record the reason when `result` is a refusal, and pass it on. */
  internal function note<T>(result:Result<T, String>):Result<T, String> {
    if (result is Err(reason)) lastError = reason;
    return result;
  }

  /** Set or clear the reported problem of an action that went through. */
  internal function setLastError(reason:Null<String>):Void lastError = reason;

  /** Count a change that leaves the accepted source as it is. */
  internal function touch():Void revision++;

  /** Count a change of where everything is shown, drawings included. */
  internal function displayMoved():Void {
    authoringToolRevision++;
    revision++;
    drawingRevision++;
    notifyChanged();
  }

  /** Follow whether a fast preview is up. */
  internal function syncFastPreview():Void
    if (fastPreviewActive != preview.fastPreviewActive) fastPreviewActive = preview.fastPreviewActive;

  /** Show `next`, a pose-only variation of the accepted assembly. */
  internal function showAssembly(next:EvaluatedAssembly):Void assembly = next;

  function applyEdit(produce:() -> Result<String, String>):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = try note(produce());
    return commitCandidate(candidate);
  }

  function applyIdEdit<T:{id:String, source:String}>(produce:() -> Result<T, String>):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final edited = try note(produce());
    _ = try commitCandidate(edited.source);
    return Ok(edited.id);
  }

  internal function commitBuiltRevision(candidateSource:String, built:CompiledRevision,
      ?options:CommitRevisionOptions):Void {
    final historyLabel = options?.historyLabel;
    final replaceLockfile = options?.replaceLockfile ?? false;
    final clearClashAndOverlay = options?.clearClashAndOverlay ?? true;
    final promotedPreview = options?.promotedPreview;
    final nextReg = options?.nextRegistry;
    final nextSynth = options?.nextSynthesizedParts;
    final hasRegMutation = nextReg != null;
    final before = historyLabel == null ? null : parts.revisions.snapshot(hasRegMutation);
    source = candidateSource;
    if (nextSynth != null) parts.persistence.trackPartFiles(nextSynth);
    if (nextReg != null) {
      registry = nextReg;
      if (historyLabel != null) parts.revisions.registryEdited();
    }
    if (nextSynth != null) parts.persistence.setEditedParts(nextSynth);
    parts.kinematics.clearConstrainedDragState();
    final oldPreviewOwned = parts.parameters.clearPreviewState();
    installAuthoredAssembly(built.assembly);
    compilation.installCompiled(built, hasRegMutation);
    if (replaceLockfile) {
      parts.persistence.lockfile.restore(options?.nextLockSource, options?.nextPreviousLock,
        authoredAssembly ?? assembly);
    } else {
      parts.persistence.refreshLockfileCache();
    }
    if (before != null && historyLabel != null) {
      parts.revisions.record(historyLabel, before, parts.revisions.snapshot(hasRegMutation));
    }
    if (clearClashAndOverlay) {
      parts.integrity.clearLiveJointClashState();
      integrityOverlay.clear();
    }
    integrityOverlay.updateAssemblyOverlays(this);
    lastError = null;
    revision++;
    drawingRevision++;
    parts.parameters.notePreviewChanged();
    if (promotedPreview != null) BlueprintCompilationStore.disposeUnretained(oldPreviewOwned, promotedPreview);
    else BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
    if (clearClashAndOverlay) notifyIntegrityOverlayChanged();
    notifyChanged();
    inContextEdit.assemblyChanged();
  }

  internal function commitCandidate(candidateSource:String,
      historyLabel:String = "Edit blueprint assembly"):Result<Bool, String> {
    if (candidateSource == source) {
      if (fastPreviewActive || preview.previewSourceText != null) {
        cancelParameterPreview();
        return Ok(true);
      }
      lastError = null;
      return Ok(false);
    }
    final built = try note(compilation.evaluateAndCompile(candidateSource, registry, assetStore, null, false));
    commitBuiltRevision(candidateSource, built, {
      historyLabel: historyLabel,
      clearClashAndOverlay: true
    });
    return Ok(true);
  }

  internal function notifyChanged():Void {
    parts.display.followAssembly();
    final cb = onChanged;
    if (cb != null) cb();
  }

  internal function notifyIntegrityOverlayChanged():Void {
    final cb = onIntegrityOverlayChanged;
    if (cb != null) cb();
  }

  function installAuthoredAssembly(nextAuthored:EvaluatedAssembly):Void {
    authoredAssembly = nextAuthored;
    applyActiveAssembly(nextAuthored);
  }

  internal function applyActiveAssembly(base:EvaluatedAssembly):Void {
    assembly = preview.applyActiveAssembly(base, registry);
  }
}
