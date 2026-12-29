package app.scene;

import app.core.editor.ObjectKindRegistry;
import app.core.ui.SceneCollisionPair;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneObjectPoseUpdate;
import app.core.ui.SceneRenderContributor.SceneRenderContributors;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.project.SceneAssemblyDrag;
import app.scene.EditorSceneRenderBridge.EditorSceneRuntimeObject;
import app.scene.EditorSceneRenderBridge.RuntimeGeometryParts;
import app.scene.EditorSceneRenderBridge.SceneBridge;
import app.scene.SelectionReference.PickedFace;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.parametric.Feature;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.ui.CadDocumentSession;
import materia.cad.ui.CadFeatureEditing;
import materia.cad.ui.CadReferenceRepair.PendingReferenceChoice;
import materia.cad.ui.CadRenderContributor;
import materia.cad.ui.CadRenderContributor.CadSessionModelRef;
import materia.cad.ui.CadSketchEditSession;
import materia.cad.ui.CadSketchPicking;
import materia.cad.ui.CadSketchPicking.CadSketchPickingSurface;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.SketchEditController;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyDescriptor;
import materia.human.ui.HumanWorkerKind;
import materia.human.ui.HumanWorkerKind.WorkerSceneSurface;
import materia.human.ui.HumanWorkerRenderContributor;
import materia.machine.ui.ExtrusionEditing;
import materia.machine.ui.ExtrusionEditing.ExtrusionEditingSurface;
import materia.machine.ui.ExtrusionPlacement;
import materia.machine.ui.ExtrusionPlacement.ExtrusionPoseUpdate;
import materia.machine.ui.ExtrusionPlacement.ExtrusionTarget;
import materia.machine.ui.StockSimulationKind;
import materia.machine.ui.StockSimulationKind.StockSimulationSceneSurface;
import materia.machine.ui.StockSimulationRenderContributor;
import materia.project.Appearance;
import materia.project.PatternTexture;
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
import nativekit.scene.Transform;
import materia.project.scene.SceneObjectData;
import materia.project.scene.WorkerObjectData;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import materia.sim.runtime.SceneCollision.SceneCollisionSource;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.spatial.ConvexHullVertices.CollisionHullResult;
import std.Observable;
import std.collections.ReadonlyArray;
import std.json.JsonValue;

/** One scene and one document shared by the hierarchy, inspector and viewport. */
class EditorScene implements SceneRenderHost implements CadSketchPickingSurface implements ExtrusionEditingSurface implements StockSimulationSceneSurface implements WorkerSceneSurface implements Observable implements SimulationSceneHost implements SceneCollisionSource implements std.Disposable {
  // ---- SceneRenderHost & domain capability surface adapters ----
  @:borrowed public function nativeScene():Scene return scene;
  public function objectNode(id:String):Null<NodeId> return bridge.runtime(id)?.node;
  public function setObjectGeometryData(id:String, data:GeometryData):Void
    setGeometryData(runtimeFor(id).geometry, data);
  public function mapRuntimeNode(node:NodeId, objectId:String):Void bridge.mapNode(node, objectId);
  public function unmapRuntimeNode(node:NodeId):Void bridge.unmapNode(node);
  public function publishRender(updatedNodes:Null<Array<NodeId>>, physicsChanged:Bool = false):Void
    publish(updatedNodes, physicsChanged);
  public function applyObjectPoses(updates:Array<SceneObjectPoseUpdate>):Void
    EditorSceneRenderBridge.applyObjectPoses(this, updates);

  public function registerRenderContributor(contributor:SceneRenderContributor):Void
    renderContributors.register(contributor);
  public function unregisterRenderContributor(id:String):Bool return renderContributors.unregister(id);
  public function syncRenderContributors():Void renderContributors.syncAll(this);

  public function attachPart(value:HxonPartProject):Void extensions.set(HxonPartProject.SCENE_KEY, value);
  public function activePart():Null<HxonPartProject> return part;
  public function activeSketchEditFor(id:String):Null<CadSketchEditSession>
    return activeSketchObjectId == id ? activeSketchEdit : null;
  public function hasActiveCadSketchDraft():Bool return activeSketchEdit != null;
  @:borrowed public function selectedCadFaceShape():Null<Shape> return selection.selectedCadFace;
  public function selectedCadFaceFingerprintValue():Null<TopologyFingerprint>
    return selection.selectedCadFaceFingerprint;
  public function selectCadFeatureKey(key:String):Void selection.selectedFeatureKey = key;
  public function selectedFeatureKeyValue():Null<String> return selection.selectedFeatureKey;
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
  public function clearPartEdgeAndFaceState():Void selection.clearPartEdgeAndFace();
  public function setSelectedCadFaceState(face:Shape, index:Int, x:Float, y:Float,
      fingerprint:TopologyFingerprint):Void selection.setSelectedCadFace(face, index, x, y, fingerprint);
  public function clearPickedFaceState():Void selection.pickedFace = null;
  public function setSelectedCadEdgeIndexValue(index:Int):Void selection.selectedCadEdgeIndex = index;
  public function setPartEdgeState(indices:Array<Int>, segments:Null<Array<Array<Float>>>):Void
    setPartEdgeSelection(indices, segments);
  public function publishCadSessionGeometry(id:String, data:GeometryData, width:Float, height:Float,
      depth:Float):Void {
    final item = requiredObject(id);
    setGeometryData(runtimeFor(id).geometry, data);
    item.width = Math.max(Math.abs(width), 0.000001);
    item.height = Math.max(Math.abs(height), 0.000001);
    item.depth = Math.max(Math.abs(depth), 0.000001);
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
  public function partHistoriesRef():materia.cad.ui.PartHistories return histories;
  public function sourceMapRef():Null<materia.project.SceneSourceMap> return sourceMap;
  public function notifySelectionChanged():Void selection.changed(this);
  public function clearFaceHover(id:String):Void presentation.faceHoverIndexes.remove(id);
  public function allocateSceneId(prefix:String):String return model.allocateId(this, prefix);
  public function addSceneRecord(label:String, record:SceneObjectData):Bool
    return SceneObjectMutations.addSceneRecord(this, label, record);
  public function notifyExtrusionSelection(id:String):Void if (id == selectedId) selection.changed(this);
  public function pendingChoiceState():Null<PendingReferenceChoice> return pendingChoice;
  public function setPendingChoiceState(choice:Null<PendingReferenceChoice>):Void pendingChoice = choice;
  public function selectionRevisionValue():Int return selectionRevision;
  public function visualRevisionValue():Int return visualRevision;
  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}> return selection.pickedFaceInfo();
  public function partEdgeSelection():Array<Int> return partEdgeIndices;
  public function sketchControllerRef():SketchEditController return sketchController;
  public function workerData(id:String):Null<WorkerObjectData> {
    final item = object(id);
    return item != null && item.kind == HumanWorkerKind.KIND ? item.worker : null;
  }
  public function workerRotation(id:String):Null<Array<Float>> return object(id)?.rotation;
  public function commonProperties(id:String, prefix:String,
      kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor>
    return ScenePropertyProvider.common(this, id, prefix, kindProperties);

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
  public final renderContributors:SceneRenderContributors;
  public final document:EditorDocument;
  /** A projected view keeps placements in its source and visibility local to this view. */
  public final viewOnly:Bool;
  internal var pendingChoice:Null<PendingReferenceChoice> = null;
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
  /** Each object's own geometry while runtime geometry stands in for it. The native scene keeps it until it goes. */
  @:borrowed internal final runtimeOriginalGeometry:Map<String, Geometry> = Map();
  /** Child nodes showing parts of objects' runtime geometry, by object then part. */
  internal final runtimeParts:Map<String, RuntimeGeometryParts> = Map();
  public var part:Null<HxonPartProject> {
    get return extensions.get(HxonPartProject.SCENE_KEY);
  }
  /** Independently transformed runtime visuals, indexed on the UI for picking/highlights. */
  internal final runtimeSources:Map<String, {node:NodeId, source:String}> = Map();
  internal final generatedGeometry:Map<String, GeometryData>;
  /** Printed-pattern textures by geometry key, and the textures made from them, which the native scene disposes of. */
  internal final generatedTextures:Map<String, PatternTexture>;
  @:borrowed internal final sceneTextures:Map<String, nativekit.scene.Texture> = Map();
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
  public final histories:materia.cad.ui.PartHistories = materia.cad.ui.PartHistories();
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
  public final sheetAuthoring = materia.cad.ui.SheetMetalAuthoring();
  /** The face recorded by the last click on the selected part, or null. */
  public var pickedFace:Null<PickedFace> {
    get return selection.pickedFace;
  }

  public final objectKinds:ObjectKindRegistry;

  public function new(?data:Array<SceneObjectData>, ?sharedDocument:EditorDocument,
      ?loadProfilePhases:Map<String, Float>, ?generated:GeneratedMeshes, viewOnly:Bool = false,
      ?plugins:EditorPluginBundle, ?objectKinds:ObjectKindRegistry) {
    final resolvedPlugins = plugins ?? app.workbench.BuiltinWorkbenches.defaultBundle();
    renderContributors = resolvedPlugins.createRenderContributors();
    this.objectKinds = objectKinds ?? resolvedPlugins.createObjectKinds();
    this.viewOnly = viewOnly;
    this.loadProfilePhases = loadProfilePhases;
    this.generatedGeometry = generated?.geometry ?? Map();
    this.generatedTextures = generated?.textures ?? Map();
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

  // ---- Highlights and render bridge ----
  internal function setGeometryData(geometry:Geometry, data:GeometryData):Void
    EditorSceneRenderBridge.setGeometryData(this, geometry, data);

  public function objectDetail(id:String):String {
    final number = partNumbers.get(id);
    return number == null ? id : number + " · " + app.viewport.ViewportPresentation.occurrenceId(id);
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

  public function recordMaterial(red:Float, green:Float, blue:Float, appearance:Null<Appearance>, kind:String,
      meshSnapshot:Null<String>):MaterialData
    return EditorSceneRenderBridge.recordMaterial(this, {
      red: red, green: green, blue: blue, appearance: appearance, kind: kind, meshSnapshot: meshSnapshot
    });

  internal function previewGeometry(snapshot:String):GeometryData
    return EditorSceneRenderBridge.previewGeometry(this, snapshot);

  internal function addObjects(data:Array<SceneObjectData>):Void SceneObjectMutations.addObjects(this, data);
  public function extrusionPlacementRef():ExtrusionPlacement return extrusionPlacement;
  public function cadModelFor(id:String):Null<CadSessionModelRef> return cadSessions.get(id)?.model;
  public function externalExtrusionTarget(id:String):Null<ExtrusionTarget> {
    final provider = extrusionTargetProvider;
    return provider == null ? null : provider(id);
  }
  public function applyExtrusionPoses(updates:Array<ExtrusionPoseUpdate>):Void applyObjectPoses(updates);

  // ---- Object creation and worker edits ----
  public function canCreate():Bool return part == null && objects.length < 10000;
  public function createRectangle():Bool return model.createDefault(this, "rectangle", "rectangle", "Create rectangle");
  public function createMountingPlate():Bool
    return model.createDefault(this, "cad-plate", "plate", "Create mounting plate");
  public function createBracket():Bool return model.createDefault(this, "cad-bracket", "bracket", "Create L bracket");
  public function createStockSimulation(?jobPath:String):Bool
    return model.createDefault(this, StockSimulationKind.KIND, "stock", "Create stock simulation",
      record -> record.jobPath = jobPath);
  public function createWorker():Bool return model.createDefault(this, HumanWorkerKind.KIND, "worker", "Create worker");
  public function createCadPart():Bool return model.createDefault(this, "cad-part", "part", "Create CAD part");

  /** Replaces the authored worker payload in one undoable scene edit. */
  public function setWorkerData(id:String, worker:WorkerObjectData):Bool {
    final item = requiredObject(id);
    if (item.kind != HumanWorkerKind.KIND) throw 'Scene object "$id" is not a worker';
    final after = records();
    final cost = HumanWorkerKind.applyWorkerData(after, id, worker, item.worker?.asset);
    return model.replaceRecordsWithUndo(this, "Edit worker", after, id, cost);
  }

  /** Sets an authored worker's only editable rotation, about the floor normal. */
  public function setWorkerYaw(id:String, yaw:Float):Bool {
    final item = requiredObject(id);
    if (item.kind != HumanWorkerKind.KIND) throw 'Scene object "$id" is not a worker';
    final after = records();
    HumanWorkerKind.applyWorkerYaw(after, id, yaw);
    return model.replaceRecordsWithUndo(this, "Rotate worker", after, id, 256);
  }

  // ---- Sketch tools (the headless editor of materia.cad.sketch.edit behind the viewport) ----
  public function createSketch():Bool return CadSketchPicking.createSketch(this);
  public function beginSketchDraftPointDrag(pointId:String):Bool
    return CadSketchPicking.beginSketchDraftPointDrag(this, pointId);
  public function dragSketchDraftPoint(x:Float, y:Float):Bool
    return CadSketchPicking.dragSketchDraftPoint(this, x, y);
  public function endSketchDraftPointDrag(keep:Bool):Void CadSketchPicking.endSketchDraftPointDrag(this, keep);
  public function sketchDraftPointNear(x:Float, y:Float, radius:Float):Null<String>
    return CadSketchPicking.sketchDraftPointNear(this, x, y, radius);

  // ---- CAD features, imports, extrusions, and CAD edit lifecycle ----
  @:borrowed public function selectedCadFeature(id:String):Null<Feature>
    return CadSketchPicking.selectedCadFeature(this, id);
  public function importStep(path:String, ?supplierId:String):Bool
    return ExtrusionEditing.importStep(this, path, supplierId);
  public function importSupplierHardware(path:String, productId:String):Bool
    return ExtrusionEditing.importSupplierHardware(this, path, productId);
  public function setExtrusionLength(id:String, value:Float):Void ExtrusionEditing.setExtrusionLength(this, id, value);
  public function duplicateSelected():Bool return part == null && model.duplicateSelected(this);
  public function deleteSelected():Bool return SceneObjectMutations.deleteSelected(this);
  public function refreshExtrusionMates():Void if (extrusionPlacement.refresh()) publish();
  public function setExtrusionSlotDistance(id:String, distance:Float):Void
    ExtrusionEditing.setExtrusionSlotDistance(this, id, distance);
  public function detachExtrusion(id:String):Bool return ExtrusionEditing.detachExtrusion(this, id);
  public function applyCadEdit(id:String, label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool
    return CadSketchPicking.applyCadEdit(this, id, label, redo, undo);
  public function syncCadSession(id:String):Void CadSketchPicking.syncCadSession(this, id);
  public function advanceCadMeshRefinement():Bool return CadSketchPicking.advanceCadMeshRefinement(this);
  public function partFocusChanged():Void selection.partFocusChanged(this);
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
  public function replaceGeneratedGeometry(data:Array<SceneObjectData>, geometry:Map<String, GeometryData>):Void
    SceneObjectMutations.replaceGeneratedGeometry(this, data, geometry);
  public function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void
    SceneObjectMutations.replacePartGeometry(this, item, meshes);
  public function refreshGenerated(data:Array<SceneObjectData>, geometry:Map<String, GeometryData>,
      ?textures:Map<String, PatternTexture>, selectFirst:Bool = true):Void
    SceneObjectMutations.refreshGenerated(this, data, geometry, textures, selectFirst);
  public function reconcileRecords(data:Array<SceneObjectData>, selectFirst:Bool = true):Void
    SceneObjectMutations.reconcileRecords(this, data, selectFirst);
  internal function replaceObjects(data:Array<SceneObjectData>, selection:String):Void
    SceneReconciler.replace(this, data, selection);
  internal function remapSelectedCadFace(session:CadDocumentSession, priorFace:Null<Shape>,
      fingerprint:TopologyFingerprint):Int
    return CadSketchPicking.remapSelectedCadFace(this, session, priorFace, fingerprint);
  public function setName(id:String, label:String):Void SceneObjectMutations.setName(this, id, label);
  public function items():ReadonlyArray<EditorSceneObject> return objects;
  public function sceneItems():Array<SceneItemView> return [for (o in objects) o];
  public function configureAssemblyOccurrences(occurrenceIds:Array<String>,
      propertyProvider:Null<(String) -> Array<PropertyDescriptor>>,
      ?dragProvider:(String, Array<Float>) -> Null<SceneAssemblyDrag>):Void
    SceneObjectMutations.configureAssemblyOccurrences(this, occurrenceIds, propertyProvider, dragProvider);
  public function beginAssemblyDrag(id:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag>
    return SceneObjectMutations.beginAssemblyDrag(this, id, worldPoint);
  /** A joint owns a generated occurrence's pose; direct object moves are unavailable. */
  public function canMoveObject(id:String):Bool
    return !viewOnly && !id.startsWith("hxon:") && part == null && object(id) != null
      && !kinematicOccurrences.exists(id) && !extrusionPlacement.isMounted(id);
  public function refreshAssemblyProperties():Void if (assemblyPropertyProvider != null) selection.changed(this);
  public function setAssemblyOccurrenceTransforms(transforms:Array<{
    id:String, x:Float, y:Float, z:Float, rotation:Array<Float>
  }>):Void SceneObjectMutations.setAssemblyOccurrenceTransforms(this, transforms);
  public function object(id:String):Null<EditorSceneObject> {
    if (id == null) return null;
    // Subscribe callers to membership revisions without tracking per-object fields.
    _ = objectMembershipRevision;
    return objectIndex.get(id);
  }
  public function hasObject(id:String):Bool return object(id) != null;
  public function objectRotation(id:String):Null<Array<Float>> return object(id)?.rotation;
  public function sceneObject(id:String):Null<SceneItemView> return object(id);
  internal function runtimeFor(id:String):EditorSceneRuntimeObject
    return EditorSceneRenderBridge.runtimeFor(this, id);
  public function info(id:String):SceneNode return EditorSceneRenderBridge.info(this, id);

  // ---- Presentation, render views, and live displays ----
  public function prepareCadDetails():Void presentation.ensureCadDetails(this);
  public function hasLiveDisplays():Bool return presentation.threads.hasLiveDisplays();
  public function advanceLiveDisplays(controls:materia.sim.ui.LiveControls):Bool
    return EditorSceneRenderBridge.advanceLiveDisplays(this, controls);
  public function takeLiveDisplayNotices():Array<String> return presentation.threads.takeNotices();
  public function takeLiveJogs():Array<materia.project.LiveDisplay.LiveJog> return presentation.threads.takeJogs();
  public function renderSnapshot():SceneSnapshot {
    presentation.refreshIfStale(this);
    return presentation.snapshot;
  }
  public function prepareFrame(cosmeticThreads:Bool = true):Void presentation.prepareFrame(this, cosmeticThreads);
  public function translucentViewMaterial():Material return presentation.translucentViewMaterial;
  public function configureRenderView(view:SceneView, viewProjection:Transform,
      ?poses:Array<SimulationPoseVisual>, ?hoveredId:String, hoveredFaceIndex:Int = -1,
      ?collisions:Array<SceneCollisionPair>, cosmeticThreads:Bool = true):SceneView
    return presentation.configureRenderView(this, view, viewProjection, {
      poses: poses,
      hoveredId: hoveredId,
      hoveredFaceIndex: hoveredFaceIndex,
      collisions: collisions,
      cosmeticThreads: cosmeticThreads
    });
  public function configurePosedView(view:SceneView, viewProjection:Transform,
      poses:Array<SimulationPoseVisual>):SceneView return configureRenderView(view, viewProjection, poses);
  public function configureSensorView(view:SceneView, poses:Array<SimulationPoseVisual>):SceneView
    return presentation.configureSensorView(view, poses);
  internal static function poseTransform(position:Array<Float>, rotation:Array<Float>, ?target:Transform):Transform
    return EditorSceneRenderBridge.poseTransform(position, rotation, target);

  // ---- Selection, CAD history, sketch edit lifecycle, and picking ----
  public function select(id:String):Bool return selection.select(this, id);
  public function treeSelectionKey():String return selectedFeatureKey ?? selectedId;
  public function selectTreeKey(key:String):Bool return selection.selectTreeKeyWithPart(this, key);
  public function cadFeatureNames(id:String):Array<String> return CadSketchPicking.cadFeatureNames(this, id);
  public function cadFeatureCount(id:String):Int return CadSketchPicking.cadFeatureCount(this, id);
  public function cadFeatureNameAt(id:String, index:Int):String
    return CadSketchPicking.cadFeatureNameAt(this, id, index);
  public function canRollBackToStep(sourceId:String):Bool
    return CadSketchPicking.canRollBackToStep(this, sourceId);
  public function rollBackToStep(sourceId:String):Bool return CadSketchPicking.rollBackToStep(this, sourceId);
  public function isHistoryRolledBack(objectId:String):Bool
    return histories.has(objectId) && histories.session(objectId).document.rollbackIndex >= 0;
  public function rollHistoryForward(objectId:String):Bool
    return CadSketchPicking.rollHistoryForward(this, objectId);
  public function canRollBackToSelectedFeature():Bool
    return CadSketchPicking.canRollBackToSelectedFeature(this);
  public function rollBackToSelectedFeature():Bool return CadSketchPicking.rollBackToSelectedFeature(this);
  public function canRollForward():Bool return CadSketchPicking.canRollForward(this);
  public function rollForward():Bool return CadSketchPicking.rollForward(this);
  public function canBeginSelectedSketchEdit():Bool return CadSketchPicking.canBeginSelectedSketchEdit(this);
  public function beginSelectedSketchEdit():Bool return CadSketchPicking.beginSelectedSketchEdit(this);
  public function openCadSketch(id:String, session:CadSketchEditSession, plane:Plane):Void
    CadSketchPicking.openCadSketch(this, id, session, plane);
  public function cancelSelectedSketchEdit():Bool return CadSketchPicking.cancelSelectedSketchEdit(this);
  public function applySelectedSketchEdit():Bool return CadSketchPicking.applySelectedSketchEdit(this);
  public function surfaceHitRayWithView(view:SceneView, originX:Float, originY:Float, originZ:Float,
      directionX:Float, directionY:Float, directionZ:Float):Null<Array<Float>>
    return ScenePickingAndSketch.surfaceHitRayWithView(this, view,
      PerspectiveRay(originX, originY, originZ, directionX, directionY, directionZ));
  public function pickHitRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0):{
    edge:Bool, face:Int, id:String, x:Float, y:Float, z:Float
  } return ScenePickingAndSketch.pickHitRayWithView(this, view, ray, edgeAngularTolerance);
  public function selectRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0.0,
      toggle:Bool = false):String
    return ScenePickingAndSketch.selectRayWithView(this, view, ray, edgeAngularTolerance, toggle);
  public function selectPickedRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0.0):String
    return ScenePickingAndSketch.selectPickedRayWithView(this, view, ray, edgeAngularTolerance);
  public function pickRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0.0):String
    return ScenePickingAndSketch.pickRayWithView(this, view, ray, edgeAngularTolerance);
  public function selectAtXY(x:Float, y:Float):String return ScenePickingAndSketch.selectAtXY(this, x, y);
  public function selectAtRay(originX:Float, originY:Float, originZ:Float, directionX:Float, directionY:Float,
      directionZ:Float):String
    return ScenePickingAndSketch.selectAtRay(this, originX, originY, originZ, directionX, directionY, directionZ);
  public function showPartEdges(id:String, indices:Array<Int>):Void
    ScenePickingAndSketch.showPartEdges(this, id, indices);
  internal function selectHit(hit:PickResult, toggle:Bool = false):String
    return ScenePickingAndSketch.selectHit(this, hit, toggle);
  public function context():CommandContext
    return CommandContext(document, selectedId == "scene" ? [] : [selectedId], "scene-viewport", null, "scene-editor");
  public function pick(x:Float, y:Float):String return ScenePickingAndSketch.pick(this, x, y);
  public function hoverHit(x:Float, y:Float):{id:String, faceIndex:Int} return ScenePickingAndSketch.hoverHit(this, x,
    y);
  public function hoverHitRay(originX:Float, originY:Float, originZ:Float, directionX:Float, directionY:Float,
      directionZ:Float):{
        id:String,
        faceIndex:Int
      } return ScenePickingAndSketch.hoverHitRay(this, originX, originY, originZ, directionX, directionY, directionZ);
  public function hoverHitRayWithView(view:SceneView, originX:Float, originY:Float, originZ:Float,
      directionX:Float, directionY:Float, directionZ:Float):{
        id:String,
        faceIndex:Int
      } return ScenePickingAndSketch.hoverHitRayWithView(this, view,
    PerspectiveRay(originX, originY, originZ, directionX, directionY, directionZ));
  internal function ensureFaceHoverPresentation(id:String, faceIndex:Int):Void
    presentation.ensureFaceHover(this, id, faceIndex);
  public function pickRay(originX:Float, originY:Float, originZ:Float, directionX:Float, directionY:Float,
      directionZ:Float):String
    return ScenePickingAndSketch.pickRay(this, originX, originY, originZ, directionX, directionY, directionZ);

  // ---- Object mutations, publication, contributor visuals, and runtime nodes ----
  public function setPosition(id:String, axis:Int, value:Float):Void
    SceneObjectMutations.setPosition(this, id, axis, value);
  public function setPositionXY(id:String, x:Float, y:Float):Void SceneObjectMutations.setPositionXY(this, id, x, y);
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
    return item != null && app.scene.SceneVisibility.shown(item.visible, item.hiddenBy);
  }
  public function setVisible(id:String, visible:Bool):Void SceneObjectMutations.setVisible(this, id, visible);
  public function setDimensions(id:String, width:Float, height:Float, ?depth:Float):Void
    SceneObjectMutations.setDimensions(this, id, width, height, depth);
  public function setCadParameter(id:String, name:String, value:Float):Void
    CadFeatureEditing.setCadPlateParameter(this, id, name, value);
  public function setColour(id:String, red:Float, green:Float, blue:Float):Void
    SceneObjectMutations.setColour(this, id, red, green, blue);
  public function setFinish(id:String, finish:Appearance):Void SceneObjectMutations.setFinish(this, id, finish);
  public function configureComponentFinishes(baseline:Array<SceneObjectData>):Void
    SceneObjectMutations.configureComponentFinishes(this, baseline);
  public function resetComponentFinish(id:String):Void SceneObjectMutations.resetComponentFinish(this, id);
  internal function publish(?updatedNodes:Array<NodeId>, physicsChanged:Bool = true, ?changes:ChangeSet,
      poseOnly:Bool = false):Void
    EditorSceneRenderBridge.publish(this, updatedNodes, physicsChanged, changes, poseOnly);
  public function hasWorkerVisual(id:String):Bool return HumanWorkerRenderContributor.hasVisual(this, id);
  public function setWorkerVisualsVisible(visible:Bool):Void
    renderContributors.setRuntimeVisualsVisible(this, visible);
  public function syncWorkerVisuals():Void syncRenderContributors();
  @:borrowed public function runtimeContentScene():Scene return scene;
  public function setRuntimeNodeSource(node:NodeId, source:Null<String>):Void
    EditorSceneRenderBridge.setRuntimeNodeSource(this, node, source);
  public function runtimeNodesForSource(source:String):Array<NodeId>
    return EditorSceneRenderBridge.runtimeNodesForSource(this, source);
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
  public function setStockSimulationPosition(id:String, position:Int):Void
    StockSimulationRenderContributor.setPosition(this, id, position);
  public function setStockSimulationColouring(id:String, mode:String):Void
    StockSimulationRenderContributor.setColouring(this, id, mode);
  public function setRuntimeGeometry(id:String, data:GeometryData):Void
    SceneRuntimeGeometry.setRuntimeGeometry(this, id, data);
  public function setRuntimeGeometries(changed:Map<String, GeometryData>):Void
    SceneRuntimeGeometry.setRuntimeGeometries(this, changed);
  public function clearRuntimeGeometry(id:String):Void SceneRuntimeGeometry.clearRuntimeGeometry(this, id);
  public function runtimePartNodes(id:String):Array<NodeId> return SceneRuntimeGeometry.runtimePartNodes(this, id);
  public function pruneRuntimeGeometry():Void SceneRuntimeGeometry.pruneRuntimeGeometry(this);
  public function setRuntimeGeometryParts(id:String, count:Int, changed:Map<Int, GeometryData>):Void
    SceneRuntimeGeometry.setRuntimeGeometryParts(this, id, count, changed);
  public function setRuntimeGeometryPartTransform(id:String, index:Int, transform:Transform):Void
    SceneRuntimeGeometry.setRuntimeGeometryPartTransform(this, id, index, transform);
  public function setRuntimeGeometryPartTransforms(changed:Map<String, Map<Int, Transform>>):Void
    SceneRuntimeGeometry.setRuntimeGeometryPartTransforms(this, changed);

  // ---- Persistence, diagnostics, CAD session access, and disposal ----
  public function records():Array<SceneObjectData> return model.records();
  public function recordsForSave():Array<SceneObjectData> return model.recordsForSave(this);
  public function hasUnsavedSketchDraftChanges():Bool {
    if (part?.hasDraftChanges == true) return true;
    final present = activeSketchEdit != null;
    return present != savedSketchDraftPresent
      || (present && sketchController.sketchDraftRevision != savedSketchDraftRevision);
  }
  public function markSaved():Void {
    savedSketchDraftPresent = activeSketchEdit != null;
    savedSketchDraftRevision = sketchController.sketchDraftRevision;
  }
  public function cadSession(id:String):CadDocumentSession return requireCadSession(id);
  public function cadCollisionHull(id:String):CollisionHullResult return requireCadSession(id).collisionHull();
  public function objectFlags(id:String):Null<{final dynamicBody:Bool, final collisionEnabled:Bool}> {
    final item = object(id);
    return item == null ? null : {dynamicBody: item.dynamicBody, collisionEnabled: item.collisionEnabled};
  }
  public function diagnosticState():JsonValue return EditorSceneRenderBridge.diagnosticState(this);
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    renderContributors.disposeAll(this);
    extensions.dispose();
    histories.clear();
    presentation.disposeCadOverlays(this);
    for (geometry in ownedRuntimeGeometry) geometry.dispose();
    ownedRuntimeGeometry.clear();
    for (parts in runtimeParts) {
      for (geometry in parts.geometries) geometry.dispose();
    }
    runtimeParts.clear();
    final changes = presentation.pendingRenderChanges;
    changes?.dispose();
    presentation.pendingRenderChanges = null;
    final face = selection.selectedCadFace;
    if (face != null) {
      face.close();
      selection.selectedCadFace = null;
    }
    for (session in cadSessions) session.close();
    cadSessions = Map();
    presentation.spatial.dispose();
    presentation.snapshot.dispose();
    bridge.dispose();
  }
  internal function isCadKind(kind:String):Bool return objectKinds.find(kind)?.isCad() == true;
  internal function isFaceHoverKind(kind:String):Bool
    return objectKinds.find(kind)?.supportsFaceHover() == true;
  internal function requireCadSession(id:String):CadDocumentSession
    return cadSessions.get(id) ?? throw "CAD document session is unavailable for: " + id;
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
  public var jobPath:Null<String>;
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
    hiddenBy = app.scene.SceneVisibility.masks(data.hiddenBy);
    worker = data.worker;
    jobPath = data.jobPath;
  }
}
