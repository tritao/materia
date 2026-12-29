package app.scene;

import materia.cad.Shape;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.ui.SceneCadAdapter;
import materia.cad.ui.SceneCadAdapter.CadGeometryBounds;
import materia.cad.ui.SceneCadAdapter.CadSceneHost;
import app.workbench.SceneAdapters.SceneSurfaceSlots;
import app.workbench.SceneAdapters.SceneExtrusionAdapter;
import app.workbench.SceneAdapters.SceneSimulationAdapter;
import app.core.editor.ObjectKindRegistry;
import app.core.ui.SceneCollisionPair;
import app.core.ui.SceneDetailSurface;
import app.core.ui.SceneDetailSurface.SceneDetailItem;
import app.core.ui.SceneEditSurface;
import app.core.ui.SceneEditSurface.SceneOccurrenceTransform;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneObjectPoseUpdate;
import app.core.ui.SceneRenderContributor.SceneRenderContributors;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.project.SceneAssemblyDrag;
import app.scene.EditorSceneRenderBridge.EditorSceneRuntimeObject;
import app.scene.EditorSceneRenderBridge.RuntimeGeometryParts;
import app.scene.EditorSceneRenderBridge.SceneBridge;
import app.scene.SelectionReference.PickedFace;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyDescriptor;
import materia.project.Appearance;
import materia.project.PatternTexture;
import materia.scene.ChangeSet;
import materia.scene.Geometry;
import materia.scene.GeometryData;
import materia.scene.Material;
import materia.scene.MaterialData;
import materia.scene.NodeId;
import materia.scene.PerspectiveCamera.PerspectiveRay;
import materia.scene.PickResult;
import materia.scene.Scene;
import materia.scene.SceneNode;
import materia.scene.SceneSnapshot;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.project.scene.SceneObjectData;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import std.Observable;
import std.collections.ReadonlyArray;
import std.json.JsonValue;

/** One scene and one document shared by the hierarchy, inspector and viewport. */
class EditorScene implements SceneEditSurface implements SceneDetailSurface implements CadSceneHost implements Observable implements std.Disposable {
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

  public function commonProperties(id:String, prefix:String,
      kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor>
    return ScenePropertyProvider.common(this, id, prefix, kindProperties);

  // ---- Core document, model, presentation, and runtime state ----
  /** Opt-in constructor phase timings used by the headless architecture profile. */
  internal var loadProfilePhases:Null<Map<String, Float>>;
  /** Test-only synchronous fault injection for scene edit publication boundaries. */
  internal var failureInjection:Null<(String) -> Void> = null;
  // Retained UI caches survive document replacement, so revisions must too.
  @:processWide("revision counters across every scene, all made and edited on the editor's thread")
  static final revisions = SceneRevisions();
  public final extensions = ExtensionMap();
  public final renderContributors:SceneRenderContributors;
  public final document:EditorDocument;
  /** A projected view keeps placements in its source and visibility local to this view. */
  public final viewOnly:Bool;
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
  /** Geometry given to objects by setRuntimeGeometry, which the scene owns. */
  internal final ownedRuntimeGeometry:Map<String, Geometry> = Map();
  /** Each object's own geometry while runtime geometry stands in for it. The native scene keeps it until it goes. */
  @:borrowed internal final runtimeOriginalGeometry:Map<String, Geometry> = Map();
  /** Child nodes showing parts of objects' runtime geometry, by object then part. */
  internal final runtimeParts:Map<String, RuntimeGeometryParts> = Map();
  /** Independently transformed runtime visuals, indexed on the UI for picking/highlights. */
  internal final runtimeSources:Map<String, {node:NodeId, source:String}> = Map();
  internal final generatedGeometry:Map<String, GeometryData>;
  /** Printed-pattern textures by geometry key, and the textures made from them, which the native scene disposes of. */
  internal final generatedTextures:Map<String, PatternTexture>;
  @:borrowed internal final sceneTextures:Map<String, materia.scene.Texture> = Map();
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
  /** Optional hierarchy selection, including members of a selected assembly group. */
  public var sourceMap:Null<materia.project.SceneSourceMap> = null;
  public var sourceSelection:Null<() -> Array<materia.project.SceneSourceMap.SceneSourceFeature>> = null;
  public var selectionObjects:Null<() -> Array<String>> = null;
  /** Temporary viewport emphasis without changing the editable selection. */
  public var highlightedObjects:Null<Array<String>> {
    get return highlightedObjectsValue;
  }
  var highlightedObjectsValue:Null<Array<String>>;
  /** Diagnostic tint categories per scene object ID (`"clash"` red, `"floating"` amber), without mutating document materials. */
  public var diagnosticHighlights:Null<Map<String, String>> {
    get return diagnosticHighlightsValue;
  }
  var diagnosticHighlightsValue:Null<Map<String, String>> = null;
  internal var disposed:Bool = false;
  internal var liveDisplayClock:Float = -1;
  /** The face recorded by the last click on the selected part, or null. */
  public var pickedFace:Null<PickedFace> {
    get return selection.pickedFace;
  }

  public final objectKinds:ObjectKindRegistry;
  /** What each domain edits and reads of this scene. The first three are also in `extensions` for their workbenches. */
  public var cad:SceneCadAdapter {
    get return cadValue ?? throw "The scene's cad surface is not built yet";
  }
  var cadValue:Null<SceneCadAdapter> = null;
  public var extrusion:SceneExtrusionAdapter {
    get return extrusionValue ?? throw "The scene's extrusion surface is not built yet";
  }
  var extrusionValue:Null<SceneExtrusionAdapter> = null;
  public var simulated:SceneSimulationAdapter {
    get return simulatedValue ?? throw "The scene's simulated surface is not built yet";
  }
  var simulatedValue:Null<SceneSimulationAdapter> = null;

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
    revisions.document++;
    revision = revisions.document;
    revisions.visual++;
    visualRevision = revisions.visual;
    revisions.environment++;
    environmentRevision = revisions.environment;
    document = sharedDocument ?? EditorDocument("scene");
    model = SceneModel();
    presentation = ScenePresentation();
    objects = [];
    cadValue = SceneCadAdapter.register(this);
    extrusionValue = SceneExtrusionAdapter(this);
    simulatedValue = SceneSimulationAdapter(this);
    SceneSurfaceSlots.register(this);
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
    highlightedObjectsValue = ids;
    markVisualChanged();
  }

  public function setDiagnosticHighlights(highlights:Null<Map<String, String>>):Void {
    diagnosticHighlightsValue = highlights;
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

  public function previewGeometry(snapshot:String):GeometryData
    return EditorSceneRenderBridge.previewGeometry(this, snapshot);

  internal function addObjects(data:Array<SceneObjectData>):Void SceneObjectMutations.addObjects(this, data);
  // ---- Object creation and worker edits ----
  public function canCreate():Bool return cad.part == null && objects.length < 10000;
  public function createRectangle():Bool return model.createDefault(this, "rectangle", "rectangle", "Create rectangle");
  public function duplicateSelected():Bool return cad.part == null && model.duplicateSelected(this);
  public function deleteSelected():Bool return SceneObjectMutations.deleteSelected(this);
  public function partFocusChanged():Void selection.partFocusChanged(this);
  public function refreshSelectionRevision():Void selection.changed(this);
  internal function markContentChanged():Void contentRevision++;
  internal function bumpRevision():Void {
    revisions.document++;
    revision = revisions.document;
  }
  internal function markVisualChanged():Void {
    revisions.visual++;
    visualRevision = revisions.visual;
  }
  internal function bumpEnvironmentRevision():Void {
    revisions.environment++;
    environmentRevision = revisions.environment;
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
    return !viewOnly && !id.startsWith("hxon:") && cad.part == null && object(id) != null
      && !kinematicOccurrences.exists(id) && !extrusion.extrusionPlacement.isMounted(id);
  public function refreshAssemblyProperties():Void if (assemblyPropertyProvider != null) selection.changed(this);
  public function setAssemblyOccurrenceTransforms(transforms:Array<SceneOccurrenceTransform>):Void
    SceneObjectMutations.setAssemblyOccurrenceTransforms(this, transforms);
  public function object(id:String):Null<EditorSceneObject> {
    if (id == null) return null;
    // Subscribe callers to membership revisions without tracking per-object fields.
    _ = objectMembershipRevision;
    return objectIndex.get(id);
  }
  public function hasObject(id:String):Bool return object(id) != null;

  // ---- Domain authoring and detail overlays ----
  public function createDefault(kind:String, prefix:String, label:String,
      ?configure:(SceneObjectData) -> Void):Bool return model.createDefault(this, kind, prefix, label, configure);
  public function addSceneRecord(label:String, record:SceneObjectData):Bool
    return SceneObjectMutations.addSceneRecord(this, label, record);
  public function allocateSceneId(prefix:String):String return model.allocateId(this, prefix);
  public function objectRecord(id:String):Null<SceneObjectData> {
    final item = object(id);
    return item == null ? null : model.record(item);
  }
  public function replaceRecordsWithUndo(label:String, after:Array<SceneObjectData>, selection:String,
      cost:Int):Bool return model.replaceRecordsWithUndo(this, label, after, selection, cost);
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>
    return cad.partCollisionBounds(id);
  public function detailItems():Array<SceneDetailItem> return [for (item in objects) detailOf(item)];
  public function detailItem(id:String):Null<SceneDetailItem> {
    final item = object(id);
    return item == null ? null : detailOf(item);
  }
  function detailOf(item:EditorSceneObject):SceneDetailItem
    return {
      id: item.id,
      kind: item.kind,
      red: item.red,
      green: item.green,
      blue: item.blue,
      appearance: item.appearance,
      meshSnapshot: item.meshSnapshot,
      cad: isCadKind(item.kind)
    };
  public function objectGeometry(id:String):Geometry return runtimeFor(id).geometry;
  public function objectWorldTransform(id:String):Transform return info(id).worldTransform();
  public function itemMaterial(item:SceneDetailItem):MaterialData
    return ScenePresentation.materialFor(item.red, item.green, item.blue, item.appearance, item.kind);
  public function objectRotation(id:String):Null<Array<Float>> return object(id)?.rotation;
  public function sceneObject(id:String):Null<SceneItemView> return object(id);
  internal function runtimeFor(id:String):EditorSceneRuntimeObject
    return EditorSceneRenderBridge.runtimeFor(this, id);
  public function info(id:String):SceneNode return EditorSceneRenderBridge.info(this, id);

  // ---- Presentation, render views, and live displays ----
  public function prepareCadDetails():Void renderContributors.prepareDetails(this);
  public function hasLiveDisplays():Bool return renderContributors.hasLiveDisplays();
  public function advanceLiveDisplays(controls:materia.sim.ui.LiveControls):Bool
    return EditorSceneRenderBridge.advanceLiveDisplays(this, controls);
  public function takeLiveDisplayNotices():Array<String> return renderContributors.takeLiveDisplayNotices();
  public function takeLiveJogs():Array<materia.project.LiveDisplay.LiveJog> return renderContributors.takeLiveJogs();
  public function renderSnapshot():SceneSnapshot {
    presentation.refreshIfStale(this);
    return presentation.snapshot;
  }
  public function prepareFrame(cosmeticThreads:Bool = true):Void
    renderContributors.prepareFrame(this, cosmeticThreads);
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
  public function publishCadObjectGeometry(id:String, data:GeometryData, ?bounds:CadGeometryBounds):Void {
    if (bounds != null) {
      final item = requiredObject(id);
      item.width = Math.max(Math.abs(bounds.width), 0.000001);
      item.height = Math.max(Math.abs(bounds.height), 0.000001);
      item.depth = Math.max(Math.abs(bounds.depth), 0.000001);
    }
    setGeometryData(runtimeFor(id).geometry, data);
    publish();
  }
  public function clearFaceHover(id:String):Void presentation.faceHoverIndexes.remove(id);
  @:borrowed public function selectedCadFaceShape():Null<Shape> return selection.selectedCadFace;
  public function selectedCadFaceFingerprintValue():Null<TopologyFingerprint>
    return selection.selectedCadFaceFingerprint;
  public function setSelectedFeatureKeyState(key:Null<String>):Void selection.selectedFeatureKey = key;
  public function setSelectedIdValue(id:String):Void selection.selectedId = id;
  public function clearPartEdgeAndFaceState():Void selection.clearPartEdgeAndFace();
  public function setSelectedCadFaceState(face:Shape, index:Int, x:Float, y:Float,
      fingerprint:TopologyFingerprint):Void selection.setSelectedCadFace(face, index, x, y, fingerprint);
  public function clearPickedFaceState():Void selection.pickedFace = null;
  public function setSelectedCadEdgeIndexValue(index:Int):Void selection.selectedCadEdgeIndex = index;
  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}> return selection.pickedFaceInfo();
  public function importStep(path:String, ?supplierId:String):Bool return extrusion.importStep(path, supplierId);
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
  public function setColour(id:String, red:Float, green:Float, blue:Float):Void
    SceneObjectMutations.setColour(this, id, red, green, blue);
  public function setFinish(id:String, finish:Appearance):Void SceneObjectMutations.setFinish(this, id, finish);
  public function configureComponentFinishes(baseline:Array<SceneObjectData>):Void
    SceneObjectMutations.configureComponentFinishes(this, baseline);
  public function resetComponentFinish(id:String):Void SceneObjectMutations.resetComponentFinish(this, id);
  internal function publish(?updatedNodes:Array<NodeId>, physicsChanged:Bool = true, ?changes:ChangeSet,
      poseOnly:Bool = false):Void
    EditorSceneRenderBridge.publish(this, updatedNodes, physicsChanged, changes, poseOnly);
  /** Shows or hides the idle runtime visuals of render contributors, such as authored workers. */
  public function setRuntimeVisualsVisible(visible:Bool):Void
    renderContributors.setRuntimeVisualsVisible(this, visible);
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

  // ---- Runtime geometry ----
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
    cad.histories.clear();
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
    cad.closeSessions();
    presentation.spatial.dispose();
    presentation.snapshot.dispose();
    bridge.dispose();
  }
  internal function isCadKind(kind:String):Bool return objectKinds.find(kind)?.isCad() == true;
  internal function isFaceHoverKind(kind:String):Bool
    return objectKinds.find(kind)?.supportsFaceHover() == true;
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
  public var extensions:Null<Map<String, String>>;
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
    extensions = SceneObjectData.copyExtensions(data.extensions);
  }
}

/** The last revision handed out of each kind. */
private class SceneRevisions {
  public var document = 0;
  public var visual = 0;
  public var environment = 0;

  public function new() {}
}
