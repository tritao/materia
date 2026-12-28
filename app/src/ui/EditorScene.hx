package app.ui;

import app.core.ui.SceneCollisionPair;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.editor.ScenePropertyProvider;
import app.editor.SelectionReference.PickedFace;
import app.editor.viewport.ScenePresentation;
import app.model.SceneModel;
import app.model.SceneObjectMutations;
import app.model.ScenePickingAndSketch;
import app.model.SceneReconciler;
import app.model.SceneRuntimeGeometry;
import app.model.SelectionModel;
import app.project.SceneAssemblyDrag;
import simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import app.ui.EditorSceneRenderBridge.EditorSceneRuntimeObject;
import app.ui.EditorSceneRenderBridge.RuntimeGeometryParts;
import app.ui.EditorSceneRenderBridge.SceneBridge;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.parametric.Feature;
import cadkit.parametric.TopologyFingerprint;
import cadkit.scene.CadEdgeMode;
import cadkit.scene.CadGeometryData;
import cadkit.ui.CadDocumentSession;
import cadkit.ui.CadFeatureEditing;
import cadkit.ui.CadReferenceRepair.PendingReferenceChoice;
import cadkit.ui.CadSketchEditSession;
import cadkit.ui.CadSketchPicking;
import cadkit.ui.CadSketchPicking.CadSketchPickingSurface;
import cadkit.ui.HxonPartProject;
import cadkit.ui.SketchEditController;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyDescriptor;
import humankit.sim.WorkerVisual;
import humankit.ui.HumanWorkerKind;
import humankit.ui.HumanWorkerKind.WorkerSceneSurface;
import humankit.ui.HumanWorkerKind.WorkerVisualStore;
import machinekit.process.cnc.StockSimulationSession;
import machinekit.process.foam.WireCutProjectSource.WireCutSceneObjectFlags;
import machinekit.recipe.ui.InsertionPresentation;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSceneSurface;
import machinekit.ui.ExtrusionEditing;
import machinekit.ui.ExtrusionEditing.ExtrusionEditingSurface;
import machinekit.ui.ExtrusionPlacement;
import machinekit.ui.ExtrusionPlacement.ExtrusionPoseUpdate;
import machinekit.ui.ExtrusionPlacement.ExtrusionTarget;
import machinekit.ui.StockSimulationKind.StockSimulationSceneSurface;
import materia.project.Appearance;
import nativekit.scene.ChangeSet;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.PerspectiveCamera.PerspectiveRay;
import nativekit.scene.PickResult;
import nativekit.scene.Scene;
import nativekit.scene.SceneNode;
import nativekit.scene.SceneSnapshot;
import nativekit.scene.SceneView;
import nativekit.scene.SpatialIndex;
import nativekit.scene.Transform;
import processkit.session.PrintedPatternTextures.PatternTexture;
import projectkit.scene.SceneObjectData;
import projectkit.scene.WorkerObjectData;
import simkit.runtime.SimulationHostSurface.SimulationSceneHost;
import spatialkit.ConvexHullVertices.CollisionHullResult;
import std.Observable;
import std.collections.ReadonlyArray;
import std.json.JsonValue;

/** One scene and one document shared by the hierarchy, inspector and viewport. */
class EditorScene implements CadSketchPickingSurface implements ExtrusionEditingSurface implements StockSimulationSceneSurface implements WorkerSceneSurface implements RecipeSceneSurface implements Observable implements SimulationSceneHost implements std.Disposable {
  // ---- Capability surface adapters ----
  public function attachPart(value:HxonPartProject):Void extensions.set(HxonPartProject.SCENE_KEY, value);
  public function activePart():Null<HxonPartProject> return part;
  public function activeSketchEditFor(id:String):Null<CadSketchEditSession>
    return activeSketchObjectId == id ? activeSketchEdit : null;
  public function hasActiveCadSketchDraft():Bool return activeSketchEdit != null;
  @:borrowed public function selectedCadFaceShape():Null<Shape> return selectedCadFace;
  public function selectedCadFaceFingerprintValue():Null<TopologyFingerprint> return selectedCadFaceFingerprint;
  public function selectCadFeatureKey(key:String):Void selection.selectedFeatureKey = key;
  public function selectedFeatureKeyValue():Null<String> return selectedFeatureKey;
  public function setSelectedFeatureKeyState(key:Null<String>):Void selection.selectedFeatureKey = key;
  public function activeSketchEditState():Null<CadSketchEditSession> return activeSketchEdit;
  public function activeSketchObjectIdState():Null<String> return activeSketchObjectId;
  public function setActiveSketchEditState(session:Null<CadSketchEditSession>, objectId:Null<String>):Void {
    activeSketchEdit = session;
    activeSketchObjectId = objectId;
  }
  public function sketchPointDragState():Null<String> return sketchPointDrag;
  public function setSketchPointDragState(pointId:Null<String>):Void sketchPointDrag = pointId;
  public function setSelectedIdValue(id:String):Void selection.selectedId = id;
  public function markSketchDraftSaved(present:Bool, revision:Int):Void {
    savedSketchDraftPresent = present;
    savedSketchDraftRevision = revision;
  }
  public function clearPartEdgeAndFaceState():Void {
    final previousFace = selectedCadFace;
    previousFace?.close();
    selection.selectedCadFace = null;
    selection.selectedCadFaceIndex = -1;
    selection.selectedCadFaceFingerprint = null;
    selection.selectedCadFaceX = 0.0;
    selection.selectedCadFaceY = 0.0;
  }
  public function setSelectedCadFaceState(face:Shape, index:Int, x:Float, y:Float,
      fingerprint:TopologyFingerprint):Void {
    final previousFace = selectedCadFace;
    previousFace?.close();
    selection.selectedCadFace = face;
    selection.selectedCadFaceIndex = index;
    selection.selectedCadFaceFingerprint = fingerprint;
    selection.selectedCadFaceX = x;
    selection.selectedCadFaceY = y;
  }
  public function clearPickedFaceState():Void selection.pickedFace = null;
  public function setSelectedCadEdgeIndexValue(index:Int):Void selection.selectedCadEdgeIndex = index;
  public function setPartEdgeState(indices:Array<Int>, segments:Null<Array<Array<Float>>>):Void
    setPartEdgeSelection(indices, segments);
  public function publishCadSessionGeometry(id:String, data:GeometryData,
      dimensions:cadkit.scene.CadModelDimensions):Void {
    final item = requiredObject(id);
    setGeometryData(runtimeFor(id).geometry, data);
    item.width = Math.max(Math.abs(dimensions.width), 0.000001);
    item.height = Math.max(Math.abs(dimensions.height), 0.000001);
    item.depth = Math.max(Math.abs(dimensions.depth), 0.000001);
    publish();
  }
  public function publishCadHistoryGeometry(id:String, data:GeometryData):Void {
    setGeometryData(runtimeFor(id).geometry, data);
    publish();
  }
  public function forEachCadSession(visitor:(String, CadDocumentSession) -> Void):Void {
    for (id => session in cadSessions) {
      if (session != null) visitor(id, session);
    }
  }
  public function partHistoriesRef():cadkit.ui.PartHistories return histories;
  public function sourceMapRef():Null<materia.project.SceneSourceMap> return sourceMap;
  public function notifySelectionChanged():Void selection.changed(this);
  public function clearFaceHover(id:String):Void presentation.faceHoverIndexes.remove(id);
  public function allocateSceneId(prefix:String):String return model.allocateId(this, prefix);
  public function addSceneRecord(label:String, record:SceneObjectData):Bool {
    final data = records();
    data.push(record);
    return model.changeObjects(this, label, data, record.id);
  }
  public function notifyExtrusionSelection(id:String):Void {
    if (id == selectedId) selection.changed(this);
  }
  internal function isStockSimulationKind(kind:String):Bool return kind == StockSimulationSession.KIND;
  public function pendingChoiceState():Null<PendingReferenceChoice> return pendingChoice;
  public function setPendingChoiceState(choice:Null<PendingReferenceChoice>):Void pendingChoice = choice;
  public function selectionRevisionValue():Int return selectionRevision;
  public function visualRevisionValue():Int return visualRevision;
  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}> {
    final face = selection.pickedFace;
    return face == null ? null : {index: face.index, pointMm: face.pointMm};
  }
  public function partEdgeSelection():Array<Int> return partEdgeIndices;
  public function sketchControllerRef():SketchEditController return sketchController;
  public function workerData(id:String):Null<WorkerObjectData> {
    final item = object(id);
    return item != null && item.kind == HumanWorkerKind.KIND ? item.worker : null;
  }
  public function workerRotation(id:String):Null<Array<Float>> return object(id)?.rotation;
  public function workerVisual(id:String):Null<WorkerVisual>
    return extensions.get(WorkerVisualStore.SCENE_KEY)?.visuals?.get(id);
  public function commonProperties(id:String, prefix:String,
      kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor>
    return ScenePropertyProvider.common(this, id, prefix, kindProperties);

  public function objectNode(id:String):Null<NodeId> return bridge.runtime(id)?.node;
  public function collidingMaterial():Material return presentation.collidingMaterial;
  public function publishDisplayNodes():Void publish(null, false, null, true);

  // ---- Core document, model, presentation, and runtime state ----
  /** Opt-in constructor phase timings used by the headless architecture profile. */
  internal var loadProfilePhases:Null<Map<String, Float>>;
  /** Test-only synchronous fault injection for scene edit publication boundaries. */
  internal var failureInjection:Null<(String) -> Void> = null;
  // Retained UI caches survive document replacement, so revisions must too.
  @:processWide("counts across every scene, all made and edited on the editor's thread")
  static var nextRevision:Int = 0;
  @:processWide("counts across every scene, on the editor's thread")
  static var nextVisualRevision:Int = 0;
  @:processWide("counts across every scene, on the editor's thread")
  static var nextEnvironmentRevision:Int = 0;
  public final extensions = ExtensionMap();
  public final document:EditorDocument;
  /** A projected view keeps placements in its source and visibility local to this view. */
  public final viewOnly:Bool;
  internal var pendingChoice:Null<PendingReferenceChoice> = null;
  public final insertionPreview = InsertionPresentation();
  internal final presentation:ScenePresentation;
  internal var bridge:SceneBridge {
    get return presentation.bridge;
    set(value) return presentation.bridge = value;
  }
  internal var scene:Scene {
    get return bridge.scene;
  }
  internal final model:SceneModel;
  internal var objects:Array<EditorSceneObject> {
    get return model.objects;
    set(value) {
      objectIndex.clear();
      for (item in value) objectIndex.set(item.id, item);
      objectMembershipRevision++;
      return model.objects = value;
    }
  }
  // Membership is tracked separately from per-object fields, so lookup does not subscribe to every object's ID.
  final objectIndex:Map<String, EditorSceneObject> = Map();
  var objectMembershipRevision:Int = 0;
  internal function appendObject(item:EditorSceneObject):Void {
    model.objects.push(item);
    objectIndex.set(item.id, item);
    objectMembershipRevision++;
  }
  internal var cadSessions:Map<String, CadDocumentSession>;
  /** Geometry given to objects by setRuntimeGeometry, which the scene owns. */
  internal final ownedRuntimeGeometry:Map<String, Geometry> = Map();
  /** Each object's own geometry while runtime geometry stands in for it. */
  internal final runtimeOriginalGeometry:Map<String, Geometry> = Map();
  /** Child nodes showing parts of objects' runtime geometry, by object then part. */
  internal final runtimeParts:Map<String, RuntimeGeometryParts> = Map();
  public var part:Null<HxonPartProject> {
    get return extensions.get(HxonPartProject.SCENE_KEY);
  }
  /** Independently transformed runtime visuals, indexed on the UI for picking/highlights. */
  internal final runtimeSources:Map<String, {node:NodeId, source:String}> = Map();
  internal final generatedGeometry:Map<String, GeometryData>;
  /** Printed-pattern textures by geometry key, and the scene textures made from them. */
  internal final generatedTextures:Map<String, PatternTexture>;
  internal final sceneTextures:Map<String, nativekit.scene.Texture> = Map();
  public private(set) var cadEdgeMode:CadEdgeMode = Feature;
  internal final cadDisplayGeometry:Map<String, {geometry:Geometry, data:CadGeometryData}> = [];
  internal final kinematicOccurrences:Map<String, Bool> = Map();
  internal final componentFinishes:Map<String, SceneObjectData> = Map();
  /** Generated source identity; rebuilt from the artifact rather than persisted as a label override. */
  public var partNumbers:Map<String, String> = Map();
  internal var assemblyPropertyProvider:Null<(String) -> Array<PropertyDescriptor>> = null;
  internal var assemblyDragProvider:Null<(String, Array<Float>) -> Null<SceneAssemblyDrag>> = null;
  /** Optional editor-owned semantic action sink. */
  public var onSemanticAction:Null<(String, Any) -> Void> = null;
  internal var snapshot:SceneSnapshot {
    get return presentation.snapshot;
    set(value) return presentation.snapshot = value;
  }
  internal var spatial:SpatialIndex {
    get return presentation.spatial;
    set(value) return presentation.spatial = value;
  }
  internal var fullReconciliationCount:Int {
    get return presentation.fullReconciliationCount;
    set(value) return presentation.fullReconciliationCount = value;
  }
  internal var spatialFullRebuildCount:Int {
    get return presentation.spatialFullRebuildCount;
    set(value) return presentation.spatialFullRebuildCount = value;
  }
  internal var faceHoverNodes:Map<String, NodeId> {
    get return presentation.faceHoverNodes;
  }
  internal final selection = SelectionModel();
  public var selectedId:String {
    get return selection.selectedId;
  }
  public var selectedCadFaceIndex:Int {
    get return selection.selectedCadFaceIndex;
  }
  public private(set) var partEdgeIndices:Array<Int> = [];
  public private(set) var partEdgeSegments:Null<Array<Array<Float>>>;
  public var selectedCadEdgeIndex:Int {
    get return selection.selectedCadEdgeIndex;
  }
  public var selectedCadFaceX:Float {
    get return selection.selectedCadFaceX;
  }
  public var selectedCadFaceY:Float {
    get return selection.selectedCadFaceY;
  }
  internal var selectedCadFaceFingerprint:Null<TopologyFingerprint> {
    get return selection.selectedCadFaceFingerprint;
  }
  @:borrowed internal var selectedCadFace:Null<Shape> {
    get return selection.selectedCadFace;
  }
  internal var selectedFeatureKey:Null<String> {
    get return selection.selectedFeatureKey;
  }
  internal final sketchController:SketchEditController;
  internal var activeSketchEdit:Null<CadSketchEditSession>;
  internal var activeSketchObjectId:Null<String>;
  internal var sketchPointDrag:Null<String>;
  internal var savedSketchDraftRevision:Int = 0;
  internal var savedSketchDraftPresent:Bool = false;

  /** Changes to hierarchy, geometry or appearance; pose-only previews keep this stable. */
  public private(set) var contentRevision:Int = 0;
  public private(set) var revision:Int;
  public private(set) var visualRevision:Int = 0;
  /** Changes only when simulation-consumed scene content changes, not selection. */
  public private(set) var environmentRevision:Int;
  public var selectionRevision:Int {
    get return selection.revision;
  }
  public var onSelectionChanged:Null<() -> Void> = null;
  /** Told why a part refused to apply its sketch draft. */
  public var onSketchRefused:Null<(String) -> Void> = null;
  /** Optional hierarchy selection, including members of a selected assembly group. */
  public var sourceMap:Null<materia.project.SceneSourceMap> = null;
  /** Recorded histories of generated parts; rolling one back swaps that part's geometry and step rows. */
  public final histories:cadkit.ui.PartHistories = cadkit.ui.PartHistories();
  public var sourceSelection:Null<() -> Array<materia.project.SceneSourceMap.SceneSourceFeature>> = null;
  public var selectionObjects:Null<() -> Array<String>> = null;
  /** Temporary viewport emphasis without changing the editable selection. */
  public private(set) var highlightedObjects:Null<Array<String>>;
  /** Diagnostic tint categories per scene object ID (`"clash"` red, `"floating"` amber), without mutating document materials. */
  public private(set) var diagnosticHighlights:Null<Map<String, String>> = null;
  internal var disposed:Bool = false;
  internal var liveDisplayClock:Float = -1;
  public var extrusionPlacement:ExtrusionPlacement {
    get return extensions.getOrCreate(ExtrusionPlacement.SCENE_KEY, () -> ExtrusionPlacement(this));
  }
  public var extrusionTargetProvider:Null<(String) -> Null<ExtrusionTarget>> = null;
  /** A sheet base uses an explicitly chosen stock and development rule. */
  public final sheetAuthoring = cadkit.ui.SheetMetalAuthoring();
  /** The face recorded by the last click on the selected part, or null. */
  public var pickedFace:Null<PickedFace> {
    get return selection.pickedFace;
  }

  public function new(?data:Array<SceneObjectData>,
      ?sharedDocument:EditorDocument,
      ?loadProfilePhases:Map<String, Float>,
      ?generatedGeometry:Map<String, GeometryData>,
      ?generatedTextures:Map<String, PatternTexture>,
      viewOnly:Bool = false) {
    app.workbench.BuiltinWorkbenches.ensureFactoriesInstalled();
    this.viewOnly = viewOnly;
    this.loadProfilePhases = loadProfilePhases;
    this.generatedGeometry = generatedGeometry ?? Map();
    this.generatedTextures = generatedTextures ?? Map();
    nextRevision++;
    revision = nextRevision;
    nextVisualRevision++;
    visualRevision = nextVisualRevision;
    nextEnvironmentRevision++;
    environmentRevision = nextEnvironmentRevision;
    document = sharedDocument ?? EditorDocument("scene");
    model = SceneModel();
    presentation = ScenePresentation();
    sketchController = SketchEditController(() -> refreshSelectionRevision());
    cadSessions = Map();
    objects = [];
    EditorSceneRenderBridge.initialize(this, data);
  }

  // ---- Highlights, CAD display edge mode, and render bridge ----
  internal function setCadEdgeModeValue(mode:CadEdgeMode):Void cadEdgeMode = mode;
  internal function setGeometryData(geometry:Geometry, data:GeometryData):Void
    EditorSceneCadSupport.setGeometryData(this, geometry, data);
  public function setCadEdgeMode(mode:CadEdgeMode):Void EditorSceneCadSupport.setCadEdgeMode(this, mode);

  public function objectDetail(id:String):String {
    final number = partNumbers.get(id);
    return number == null ? id : number + " · " + app.editor.viewport.ViewportPresentation.occurrenceId(id);
  }

  public function presentationHighlightMaterial():Material return presentation.selectionMaterial;

  internal function setPartEdgeSelection(indices:Array<Int>, segments:Null<Array<Array<Float>>>):Void {
    partEdgeIndices = indices;
    partEdgeSegments = segments;
  }

  public function highlightObjects(ids:Null<Array<String>>):Void {
    highlightedObjects = ids;
    markVisualChanged();
  }

  public function setDiagnosticHighlights(highlights:Null<Map<String, String>>):Void {
    diagnosticHighlights = highlights;
    markVisualChanged();
  }

  public function diagnosticHighlightOf(id:String):Null<String> return diagnosticHighlights?.get(id);

  internal function loadProfileSummary():JsonValue
    return EditorSceneRenderBridge.loadProfileSummary(loadProfilePhases);

  /**
   * A record's material: its colour and finish, or, for a part that carries printed patterns, its printed texture
   * on a white base, since the texture holds the print's own black and white.
   */
  public function recordMaterial(red:Float,
      green:Float,
      blue:Float,
      appearance:Null<Appearance>,
      kind:String,
      meshSnapshot:Null<String>):MaterialData
    return EditorSceneRenderBridge.recordMaterial(this, {
      red: red,
      green: green,
      blue: blue,
      appearance: appearance,
      kind: kind,
      meshSnapshot: meshSnapshot
    });

  internal function previewGeometry(snapshot:String):GeometryData
    return EditorSceneRenderBridge.previewGeometry(this, snapshot);

  /** Builds loaded resources in bulk, then publishes all loaded nodes in one transaction. */
  internal function addObjects(data:Array<SceneObjectData>):Void SceneObjectMutations.addObjects(this, data);

  public function extrusionPlacementRef():ExtrusionPlacement return extrusionPlacement;
  public function cadModelFor(id:String):Null<cadkit.scene.CadSessionModel> return cadSessions.get(id)?.model;
  public function externalExtrusionTarget(id:String):Null<ExtrusionTarget> {
    final provider = extrusionTargetProvider;
    return provider == null ? null : provider(id);
  }
  public function applyExtrusionPoses(updates:Array<ExtrusionPoseUpdate>):Void
    EditorSceneRenderBridge.applyExtrusionPoses(this, updates);

  // ---- Object creation and worker edits ----
  public function canCreate():Bool return part == null && objects.length < 10000;
  public function createRectangle():Bool return model.createDefault(this, "rectangle", "rectangle", "Create rectangle");
  public function createMountingPlate():Bool
    return model.createDefault(this, "cad-plate", "plate", "Create mounting plate");
  public function createBracket():Bool return model.createDefault(this, "cad-bracket", "bracket", "Create L bracket");
  public function createStockSimulation():Bool
    return model.createDefault(this, StockSimulationSession.KIND, "stock", "Create stock simulation");
  public function createWorker():Bool return model.createDefault(this, "human-worker", "worker", "Create worker");
  public function createCadPart():Bool return model.createDefault(this, "cad-part", "part", "Create CAD part");

  /** Replaces the authored worker payload in one undoable scene edit. */
  public function setWorkerData(id:String, worker:WorkerObjectData):Bool {
    final item = requiredObject(id);
    if (item.kind != HumanWorkerKind.KIND) throw 'Scene object "$id" is not a worker';
    final before = records();
    final after = records();
    final cost = HumanWorkerKind.applyWorkerData(after, id, worker, item.worker?.asset);
    return document.apply(EditOperation("Edit worker", () -> replaceObjects(after, id),
      () -> replaceObjects(before, id), null, null, null, cost));
  }
  /** Sets an authored worker's only editable rotation, about the floor normal. */
  public function setWorkerYaw(id:String, yaw:Float):Bool {
    final item = requiredObject(id);
    if (item.kind != HumanWorkerKind.KIND) throw 'Scene object "$id" is not a worker';
    final before = records();
    final after = records();
    HumanWorkerKind.applyWorkerYaw(after, id, yaw);
    return document.apply(EditOperation("Rotate worker", () -> replaceObjects(after, id),
      () -> replaceObjects(before, id), null, null, null, 256));
  }

  // ---- Sketch tools (the headless editor of cadkit.sketch.edit behind the viewport) ----
  /** Start a blank sketch draft without adding an unevaluated feature to the document. */
  public function createSketch():Bool return CadSketchPicking.createSketch(this);
  public function beginSketchDraftPointDrag(pointId:String):Bool
    return CadSketchPicking.beginSketchDraftPointDrag(this, pointId);
  /** Pulls the dragged sketch point towards (x, y) on the sketch plane, as far as the draft's constraints allow. */
  public function dragSketchDraftPoint(x:Float, y:Float):Bool
    return CadSketchPicking.dragSketchDraftPoint(this, x, y);
  /** Ends a sketch point drag: `keep` makes the dragged shape the draft's, otherwise the draft is restored. */
  public function endSketchDraftPointDrag(keep:Bool):Void CadSketchPicking.endSketchDraftPointDrag(this, keep);
  /** The draft point nearest (x, y) on the sketch plane within `radius`, from the current solution; null if none. */
  public function sketchDraftPointNear(x:Float, y:Float, radius:Float):Null<String>
    return CadSketchPicking.sketchDraftPointNear(this, x, y, radius);

  // ---- CAD features, imports, extrusions, and CAD edit lifecycle ----
  @:borrowed public function selectedCadFeature(id:String):Null<Feature>
    return EditorSceneCadSupport.selectedCadFeature(this, id);
  public function importStep(path:String, ?supplierId:String):Bool
    return ExtrusionEditing.importStep(this, path, supplierId);
  /** Insert a library part through the same membership edit used by authored CAD. */
  public function insertExtrusion(partId:String,
      length:Float,
      ?slotMate:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate):Bool
    return ExtrusionEditing.insertExtrusion(this, partId, length, slotMate);
  public function importSupplierHardware(path:String, productId:String):Bool
    return ExtrusionEditing.importSupplierHardware(this, path, productId);
  public function mountExtrusion(id:String, after:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate):Bool
    return ExtrusionEditing.mountExtrusion(this, id, after);
  public function setExtrusionLength(id:String, value:Float):Void
    ExtrusionEditing.setExtrusionLength(this, id, value);
  public function duplicateSelected():Bool return part == null && model.duplicateSelected(this);
  public function deleteSelected():Bool return EditorSceneCadSupport.deleteSelected(this);
  public function refreshExtrusionMates():Void {
    if (extrusionPlacement.refresh()) publish();
  }
  public function setExtrusionSlotDistance(id:String, distance:Float):Void
    ExtrusionEditing.setExtrusionSlotDistance(this, id, distance);
  public function detachExtrusion(id:String):Bool return ExtrusionEditing.detachExtrusion(this, id);
  public function applyCadEdit(id:String,
      label:String,
      redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool
    return EditorSceneCadSupport.applyCadEdit(this, id, label, redo, undo);
  public function syncCadSession(id:String):Void CadSketchPicking.syncCadSession(this, id);
  /** Refine preview meshes after they have had one frame to reach the viewport. */
  public function advanceCadMeshRefinement():Bool return CadSketchPicking.advanceCadMeshRefinement(this);
  /** Timeline focus is not a face pick. Discard any previous sketch attachment target. */
  public function partFocusChanged():Void EditorSceneCadSupport.partFocusChanged(this);
  public function clearSelectedCadFace():Void CadSketchPicking.clearSelectedCadFace(this);
  public function refreshSelectionRevision():Void selection.changed(this);
  internal function markContentChanged():Void contentRevision++;
  internal function bumpRevision():Void {
    nextRevision++;
    revision = nextRevision;
  }
  internal function markVisualChanged():Void {
    nextVisualRevision++;
    visualRevision = nextVisualRevision;
  }
  internal function bumpEnvironmentRevision():Void {
    nextEnvironmentRevision++;
    environmentRevision = nextEnvironmentRevision;
  }

  // ---- Generated geometry, assembly occurrences, and object queries ----
  /**
   * Replaces a building's records and meshes, preserving stable nodes. A selected element that is gone leaves nothing
   * selected: the plan follows the selection, so any other element could bring another level to it.
   */
  public function replaceGeneratedGeometry(data:Array<SceneObjectData>, geometry:Map<String, GeometryData>):Void
    SceneObjectMutations.replaceGeneratedGeometry(this, data, geometry);
  public function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void
    SceneObjectMutations.replacePartGeometry(this, item, meshes);
  public function refreshGenerated(data:Array<SceneObjectData>,
      geometry:Map<String, GeometryData>,
      ?textures:Map<String, PatternTexture>,
      selectFirst:Bool = true):Void
    SceneObjectMutations.refreshGenerated(this, data, geometry, textures, selectFirst);
  /** Replaces the records. If the selected one is gone, `selectFirst` selects the first record, otherwise the scene. */
  public function reconcileRecords(data:Array<SceneObjectData>, selectFirst:Bool = true):Void
    SceneObjectMutations.reconcileRecords(this, data, selectFirst);
  internal function replaceObjects(data:Array<SceneObjectData>, selection:String):Void
    SceneReconciler.replace(this, data, selection);
  internal function remapSelectedCadFace(session:CadDocumentSession,
      priorFace:Null<Shape>,
      fingerprint:TopologyFingerprint):Int
    return CadSketchPicking.remapSelectedCadFace(this, session, priorFace, fingerprint);
  public function setName(id:String, label:String):Void SceneObjectMutations.setName(this, id, label);
  /** The scene's objects in document order: a view, which later edits change. */
  public function items():ReadonlyArray<EditorSceneObject> return objects;
  public function sceneItems():Array<SceneItemView> return [for (o in objects) o];
  /** Marks generated occurrences as pose-driven and supplies their joint properties. */
  public function configureAssemblyOccurrences(occurrenceIds:Array<String>,
      propertyProvider:Null<(String) -> Array<PropertyDescriptor>>,
      ?dragProvider:(String, Array<Float>) -> Null<SceneAssemblyDrag>):Void
    EditorSceneCadSupport.configureAssemblyOccurrences(this, occurrenceIds, propertyProvider, dragProvider);
  /**
   * Starts an IK drag of a joint-driven occurrence from `worldPoint` (metres), or null when the
   * occurrence cannot be dragged (not joint-driven, or no movable joint above it).
   */
  public function beginAssemblyDrag(id:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag>
    return EditorSceneCadSupport.beginAssemblyDrag(this, id, worldPoint);
  /** A joint owns a generated occurrence's pose; direct object moves are unavailable. */
  public function canMoveObject(id:String):Bool
    return !viewOnly && !id.startsWith("hxon:") && part == null && object(id) != null
      && !kinematicOccurrences.exists(id) && !extrusionPlacement.isMounted(id);
  /** Rebuilds selected-object descriptors after project-owned assembly settings change. */
  public function refreshAssemblyProperties():Void {
    if (assemblyPropertyProvider == null) return;
    selection.changed(this);
  }
  /** Apply a full FK result as one native scene transaction. Positions are geometry-centre poses. */
  public function setAssemblyOccurrenceTransforms(transforms:Array<{
    id:String,
    x:Float,
    y:Float,
    z:Float,
    rotation:Array<Float>
  }>):Void SceneObjectMutations.setAssemblyOccurrenceTransforms(this, transforms);
  public function object(id:String):Null<EditorSceneObject> {
    if (id == null) return null;
    // Subscribe callers to membership revisions without tracking per-object fields.
    _ = objectMembershipRevision;
    return objectIndex.get(id);
  }
  public function sceneObject(id:String):Null<SceneItemView> return object(id);
  internal function runtimeFor(id:String):EditorSceneRuntimeObject
    return EditorSceneRenderBridge.runtimeFor(this, id);
  public function info(id:String):SceneNode return EditorSceneRenderBridge.info(this, id);

  // ---- Presentation, render views, and live displays ----
  /** Creating thread and detail nodes publishes a new snapshot. Do this before
      the first tracked viewport paint for generated CAD scenes. */
  public function prepareCadDetails():Void presentation.ensureCadDetails(this);
  public function hasLiveDisplays():Bool return presentation.threads.hasLiveDisplays();
  /** Lets the displays on the scene's models draw their next picture; true when any changed and the view needs a frame. */
  public function advanceLiveDisplays(controls:simkit.ui.LiveControls):Bool
    return EditorSceneRenderBridge.advanceLiveDisplays(this, controls);
  /** Problems with the live displays (a missing driver, one that throws) since they were last taken; each is told once. */
  public function takeLiveDisplayNotices():Array<String> return presentation.threads.takeNotices();
  /** The moves the live displays' devices asked of the model since they were last taken (see `LiveDisplaySource.takeJogs`). */
  public function takeLiveJogs():Array<materia.project.LiveDisplay.LiveJog> return presentation.threads.takeJogs();
  public function renderSnapshot():SceneSnapshot {
    presentation.refreshIfStale(this);
    return presentation.snapshot;
  }
  /**
   * Builds the derived nodes that the scene's current content and source selection need: cosmetic threads, surface details
   * and source face overlays. This publishes the scene, so an owner calls it before a UI frame builds; render views and
   * snapshots only read, because a paint may not write.
   */
  public function prepareFrame(cosmeticThreads:Bool = true):Void presentation.prepareFrame(this, cosmeticThreads);
  public function translucentViewMaterial():Material return presentation.translucentViewMaterial;
  public function configureRenderView(view:SceneView,
      viewProjection:Transform,
      ?poses:Array<SimulationPoseVisual>,
      ?hoveredId:String,
      hoveredFaceIndex:Int = -1,
      ?collisions:Array<SceneCollisionPair>,
      cosmeticThreads:Bool = true):SceneView
    return presentation.configureRenderView(this, view, viewProjection, {
      poses: poses,
      hoveredId: hoveredId,
      hoveredFaceIndex: hoveredFaceIndex,
      collisions: collisions,
      cosmeticThreads: cosmeticThreads
    });
  /** A sensor's view: the presentation's live poses, without any editor highlight. */
  public function configurePosedView(view:SceneView, viewProjection:Transform,
      poses:Array<SimulationPoseVisual>):SceneView return configureRenderView(view, viewProjection, poses);
  public function configureSensorView(view:SceneView, poses:Array<SimulationPoseVisual>):SceneView
    return presentation.configureSensorView(view, poses);
  internal static function poseTransform(position:Array<Float>, rotation:Array<Float>, ?target:Transform):Transform
    return EditorSceneRenderBridge.poseTransform(position, rotation, target);

  // ---- Selection, CAD history, sketch edit lifecycle, and picking ----
  public function select(id:String):Bool return selection.select(this, id);
  public function treeSelectionKey():String return selectedFeatureKey ?? selectedId;
  public function selectTreeKey(key:String):Bool return EditorSceneCadSupport.selectTreeKey(this, key);
  public function cadFeatureNames(id:String):Array<String> return CadSketchPicking.cadFeatureNames(this, id);
  public function cadFeatureCount(id:String):Int return CadSketchPicking.cadFeatureCount(this, id);
  /** A tree row's text: the feature's label (or its type), led by its group; suppressed and rolled-back steps say so. */
  public function cadFeatureNameAt(id:String, index:Int):String
    return CadSketchPicking.cadFeatureNameAt(this, id, index);
  /** Whether the generated part owning step `sourceId` can be shown as it stood after that step. */
  public function canRollBackToStep(sourceId:String):Bool
    return CadSketchPicking.canRollBackToStep(this, sourceId);
  /** Show the part as it stood after step `sourceId`. View state: no undo entry, nothing saved. */
  public function rollBackToStep(sourceId:String):Bool return CadSketchPicking.rollBackToStep(this, sourceId);
  /** Whether the generated part behind scene object `objectId` is rolled back. */
  public function isHistoryRolledBack(objectId:String):Bool
    return histories.has(objectId) && histories.session(objectId).document.rollbackIndex >= 0;
  public function rollHistoryForward(objectId:String):Bool
    return CadSketchPicking.rollHistoryForward(this, objectId);
  /** A history row other than the one the view already ends at is selected. */
  public function canRollBackToSelectedFeature():Bool
    return CadSketchPicking.canRollBackToSelectedFeature(this);
  /** Show the part as it stood after the selected feature. View state: it adds nothing to undo history and is not saved. */
  public function rollBackToSelectedFeature():Bool return CadSketchPicking.rollBackToSelectedFeature(this);
  public function canRollForward():Bool return CadSketchPicking.canRollForward(this);
  public function rollForward():Bool return CadSketchPicking.rollForward(this);
  public function canBeginSelectedSketchEdit():Bool return CadSketchPicking.canBeginSelectedSketchEdit(this);
  public function beginSelectedSketchEdit():Bool return CadSketchPicking.beginSelectedSketchEdit(this);
  public function openCadSketch(id:String, session:CadSketchEditSession, plane:Plane):Void
    CadSketchPicking.openCadSketch(this, id, session, plane);
  public function cancelSelectedSketchEdit():Bool return CadSketchPicking.cancelSelectedSketchEdit(this);
  public function applySelectedSketchEdit():Bool return CadSketchPicking.applySelectedSketchEdit(this);
  public function surfaceHitRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):Null<Array<Float>>
    return ScenePickingAndSketch.surfaceHitRayWithView(this, view,
      PerspectiveRay(originX, originY, originZ, directionX, directionY, directionZ));
  /** As `pickRayWithView`, with the world point that was hit (metres). */
  public function pickHitRayWithView(view:SceneView,
      ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0):{
        edge:Bool,
        face:Int,
        id:String,
        x:Float,
        y:Float,
        z:Float
      } return ScenePickingAndSketch.pickHitRayWithView(this, view, ray, edgeAngularTolerance);
  public function selectRayWithView(view:SceneView,
      ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0,
      toggle:Bool = false):String
    return ScenePickingAndSketch.selectRayWithView(this, view, ray, edgeAngularTolerance, toggle);
  /** `pickRayWithView` that also selects what it hit and records the picked face (the read-only viewport's click). */
  public function selectPickedRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0.0):String
    return ScenePickingAndSketch.selectPickedRayWithView(this, view, ray, edgeAngularTolerance);
  public function pickRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0.0):String
    return ScenePickingAndSketch.pickRayWithView(this, view, ray, edgeAngularTolerance);
  public function selectAtXY(x:Float, y:Float):String return ScenePickingAndSketch.selectAtXY(this, x, y);
  public function selectAtRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):String
    return ScenePickingAndSketch.selectAtRay(this, originX, originY, originZ, directionX, directionY, directionZ);
  public function showPartEdges(id:String, indices:Array<Int>):Void
    ScenePickingAndSketch.showPartEdges(this, id, indices);
  internal function selectHit(hit:PickResult, toggle:Bool = false):String
    return ScenePickingAndSketch.selectHit(this, hit, toggle);
  public function context():CommandContext
    return CommandContext(document, selectedId == "scene" ? [] : [selectedId], "scene-viewport", null, "scene-editor");
  /** Orthographic world-space picking against the same published geometry. */
  public function pick(x:Float, y:Float):String return ScenePickingAndSketch.pick(this, x, y);
  /** Pick the object and CAD face used by the viewport hover presentation. */
  public function hoverHit(x:Float, y:Float):{id:String, faceIndex:Int} return ScenePickingAndSketch.hoverHit(this, x,
    y);
  /** Perspective variant of hoverHit, using the same presented geometry. */
  public function hoverHitRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):{
        id:String,
        faceIndex:Int
      } return ScenePickingAndSketch.hoverHitRay(this, originX, originY, originZ, directionX, directionY, directionZ);
  /**
   * Hover hit against a presentation view. Use this while a simulation poses the scene: the plain
   * variant tests the authored placement, so the cursor would meet geometry that is no longer there.
   */
  public function hoverHitRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):{
        id:String,
        faceIndex:Int
      } return ScenePickingAndSketch.hoverHitRayWithView(this, view,
    PerspectiveRay(originX, originY, originZ, directionX, directionY, directionZ));
  internal function ensureFaceHoverPresentation(id:String, faceIndex:Int):Void
    presentation.ensureFaceHover(this, id, faceIndex);
  public function pickRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):String
    return ScenePickingAndSketch.pickRay(this, originX, originY, originZ, directionX, directionY, directionZ);

  // ---- Object mutations, publication, worker visuals, and runtime nodes ----
  public function setPosition(id:String, axis:Int, value:Float):Void
    SceneObjectMutations.setPosition(this, id, axis, value);
  /** Updates both planar coordinates atomically; used for live viewport previews. */
  public function setPositionXY(id:String, x:Float, y:Float):Void SceneObjectMutations.setPositionXY(this, id, x, y);
  /** Records a move whose final position has already been applied as a drag preview. */
  public function recordMove(id:String, fromX:Float, fromY:Float, toX:Float, toY:Float):Bool
    return SceneObjectMutations.recordMove(this, id, fromX, fromY, toX, toY);
  public function noteSemanticAction(action:String, data:Any):Void {
    final observer = onSemanticAction;
    if (observer != null) observer(action, data);
  }
  public function nudgeSelected(deltaX:Float, deltaY:Float):Bool
    return SceneObjectMutations.nudgeSelected(this, deltaX, deltaY);
  public function isVisible(id:String):Bool {
    final item = object(id);
    return item != null && app.editor.viewport.SceneVisibility.shown(item.visible, item.hiddenBy);
  }
  public function setVisible(id:String, visible:Bool):Void SceneObjectMutations.setVisible(this, id, visible);
  public function setDimensions(id:String, width:Float, height:Float, ?depth:Float):Void
    SceneObjectMutations.setDimensions(this, id, width, height, depth);
  public function setCadParameter(id:String, name:String, value:Float):Void
    CadFeatureEditing.setCadPlateParameter(this, id, name, value);
  public function setColour(id:String, red:Float, green:Float, blue:Float):Void
    SceneObjectMutations.setColour(this, id, red, green, blue);
  public function setFinish(id:String, finish:Appearance):Void SceneObjectMutations.setFinish(this, id, finish);
  /** Generated source appearance for a project occurrence; remains stable across authored edits. */
  public function configureComponentFinishes(baseline:Array<SceneObjectData>):Void {
    componentFinishes.clear();
    for (item in baseline) componentFinishes.set(item.id, item);
    selection.changed(this);
  }
  public function resetComponentFinish(id:String):Void SceneObjectMutations.resetComponentFinish(this, id);
  internal function publish(?updatedNodes:Array<NodeId>,
      physicsChanged:Bool = true,
      ?changes:ChangeSet,
      poseOnly:Bool = false):Void
    EditorSceneRenderBridge.publish(this, updatedNodes, physicsChanged, changes, poseOnly);
  public function hasWorkerVisual(id:String):Bool
    return extensions.get(WorkerVisualStore.SCENE_KEY)?.visuals?.exists(id) == true;
  /** The character nodes under worker `id`, which go with it when it is removed. */
  public function workerVisualNodes(id:String):Array<NodeId> return workerVisual(id)?.nodes() ?? [];
  public function setWorkerVisualsVisible(visible:Bool):Void
    EditorSceneRenderBridge.setWorkerVisualsVisible(this, visible);
  /** Keeps each worker's idle mesh attached to its authored scene node. */
  public function syncWorkerVisuals():Void EditorSceneRenderBridge.syncWorkerVisuals(this);
  /** The SceneKit scene, for runtime-only content that is not part of the document. */
  @:borrowed public function runtimeContentScene():Scene return scene;
  /**
   * UI-side picking identity for independently transformed runtime nodes.
   * Their creator owns the native nodes and removes these mappings on retire.
   */
  public function setRuntimeNodeSource(node:NodeId, source:Null<String>):Void
    EditorSceneRenderBridge.setRuntimeNodeSource(this, node, source);
  public function runtimeNodesForSource(source:String):Array<NodeId>
    return EditorSceneRenderBridge.runtimeNodesForSource(this, source);
  /**
   * Publishes per-frame changes to runtime-only nodes, such as an animated
   * character. Document and environment revisions stay unchanged, so UI caches
   * and simulation remain valid while the viewport re-renders.
   */
  public function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:ChangeSet):Void
    EditorSceneRenderBridge.publishRuntimeNodes(this, nodes, changes);
  public function takeRenderChanges():Null<ChangeSet> return presentation.takeRenderChanges();
  internal function refreshPresentationIfStale():Void presentation.refreshIfStale(this);
  internal function failIfInjected(point:String):Void {
    final injector = failureInjection;
    if (injector != null) injector(point);
  }
  public function properties():Array<PropertyDescriptor> return ScenePropertyProvider.build(this);
  internal function requiredObject(id:String):EditorSceneObject {
    final item = object(id);
    if (item == null) throw "Unknown scene object: " + id;
    return item;
  }

  // ---- Runtime geometry and stock simulations ----
  /** The simulation of stock-simulation object `id`. */
  @:borrowed public function stockSimulation(id:String):StockSimulationSession
    return SceneRuntimeGeometry.stockSimulation(this, id);
  /** Shows the stock after the first `position` moves of its program. View state: not undoable. */
  public function setStockSimulationPosition(id:String, position:Int):Void
    SceneRuntimeGeometry.setStockSimulationPosition(this, id, position);
  public function setStockSimulationColouring(id:String, mode:String):Void
    SceneRuntimeGeometry.setStockSimulationColouring(this, id, mode);
  /**
   * Shows `data` as object `id`'s geometry, such as stock a simulated machine is cutting. View
   * state: not undoable and not saved. The first call gives the object a geometry of its own, since
   * generated parts can share theirs; later calls update it in place.
   */
  public function setRuntimeGeometry(id:String, data:GeometryData):Void
    SceneRuntimeGeometry.setRuntimeGeometry(this, id, data);
  /** Publishes related display geometry updates with one snapshot and spatial-index refresh. */
  public function setRuntimeGeometries(changed:Map<String, GeometryData>):Void
    SceneRuntimeGeometry.setRuntimeGeometries(this, changed);
  /** Gives object `id` its own geometry back, ending `setRuntimeGeometry` and `setRuntimeGeometryParts`. */
  public function clearRuntimeGeometry(id:String):Void SceneRuntimeGeometry.clearRuntimeGeometry(this, id);
  /** The part nodes of object `id`'s runtime geometry, which go with it when it is removed. */
  public function runtimePartNodes(id:String):Array<NodeId> return SceneRuntimeGeometry.runtimePartNodes(this, id);
  /**
   * Forgets runtime geometry of objects the reconciler removed or gave new geometry: their part
   * nodes and owned geometry went with that change; what is left unused is released.
   */
  public function pruneRuntimeGeometry():Void SceneRuntimeGeometry.pruneRuntimeGeometry(this);
  /**
   * Shows object `id` as `count` parts, such as the chunks of stock a simulated machine is cutting:
   * the parts in `changed` (part index to geometry) are replaced and the rest kept, so only what
   * changed is uploaded. Each part is a child node in the object's frame that picks as the object,
   * whose own geometry is hidden meanwhile. View state, like `setRuntimeGeometry`.
   */
  public function setRuntimeGeometryParts(id:String, count:Int, changed:Map<Int, GeometryData>):Void
    SceneRuntimeGeometry.setRuntimeGeometryParts(this, id, count, changed);
  /** Move/scale cached display geometry without replacing its mesh or authored/physics pose. */
  public function setRuntimeGeometryPartTransform(id:String, index:Int, transform:Transform):Void
    SceneRuntimeGeometry.setRuntimeGeometryPartTransform(this, id, index, transform);
  /** Moves parts of several objects, by object id and part index, with one snapshot and spatial-index refresh. */
  public function setRuntimeGeometryPartTransforms(changed:Map<String, Map<Int, Transform>>):Void
    SceneRuntimeGeometry.setRuntimeGeometryPartTransforms(this, changed);

  // ---- Persistence, diagnostics, CAD session access, and disposal ----
  public function records():Array<SceneObjectData> return model.records();
  /** Save boundary: serialize each live authored CAD document only when requested. */
  public function recordsForSave():Array<SceneObjectData> return EditorSceneCadSupport.recordsForSave(this);
  public function hasUnsavedSketchDraftChanges():Bool return EditorSceneCadSupport.hasUnsavedSketchDraftChanges(this);
  public function markSaved():Void {
    savedSketchDraftPresent = activeSketchEdit != null;
    savedSketchDraftRevision = sketchController.sketchDraftRevision;
  }
  public function cadSession(id:String):CadDocumentSession return requireCadSession(id);
  public function cadCollisionHull(id:String):CollisionHullResult return requireCadSession(id).collisionHull();
  public function objectFlags(id:String):Null<WireCutSceneObjectFlags> {
    final item = object(id);
    return item == null ? null : {dynamicBody: item.dynamicBody, collisionEnabled: item.collisionEnabled};
  }
  public function diagnosticState():JsonValue return EditorSceneRenderBridge.diagnosticState(this);
  public function dispose():Void EditorSceneRenderBridge.dispose(this);
  internal static function isCadKind(kind:String):Bool return EditorSceneCadSupport.isCadKind(kind);
  internal function requireCadSession(id:String):CadDocumentSession
    return EditorSceneCadSupport.requireCadSession(this, id);
}

class EditorSceneObject implements SceneItemView implements Observable {
  public final id:String;
  public var label:String;
  public var kind:String;
  public var width:Float;
  public var height:Float;
  public var depth:Float;
  public var collisionEnabled:Bool;
  public var dynamicBody:Bool;
  public var mass:Float;
  public var red:Float;
  public var green:Float;
  public var blue:Float;
  public var x:Float;
  public var y:Float;
  public var z:Float;
  public var visible:Bool;
  public var appearance:Null<Appearance>;
  public var materialId:Null<String>;
  public var cadGraph:Null<String>;
  public var meshSnapshot:Null<String>;
  public var worker:Null<WorkerObjectData>;
  public var rotation:Null<Array<Float>>;
  public var hiddenBy:Array<String>;

  public function new(data:SceneObjectData, ?cadGraphOverride:String) {
    id = data.id;
    label = data.label;
    kind = data.type;
    width = data.width;
    height = data.height;
    depth = data.depth;
    collisionEnabled = data.collisionEnabled;
    dynamicBody = data.dynamicBody;
    mass = data.mass;
    red = data.red;
    green = data.green;
    blue = data.blue;
    cadGraph = cadGraphOverride ?? data.cadGraph;
    x = data.x;
    y = data.y;
    z = data.z;
    visible = data.visible;
    meshSnapshot = data.meshSnapshot;
    rotation = data.rotation;
    appearance = data.appearance;
    materialId = data.materialId;
    hiddenBy = app.editor.viewport.SceneVisibility.masks(data.hiddenBy);
    worker = data.worker;
  }
}
