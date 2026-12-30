package materia.cad.ui;

import app.core.ui.ForwardingSceneSurface;
import app.core.ui.SceneAuthoringSurface;
import app.core.ui.SceneAuthoringSurface.ScenePartHooks;
import app.core.ui.SceneAuthoringSurface.ScenePartHookSlots;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.editing.EditorDocument;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.parametric.Feature;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.ui.CadEditSurface.CadEditSurfaces;
import materia.cad.ui.CadEditSurface.CadSceneQueries;
import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import materia.cad.ui.CadReferenceRepair.PendingReferenceChoice;
import materia.cad.ui.CadRenderContributor.CadOverlayScene;
import materia.cad.ui.CadRenderContributor.CadSessionModelRef;
import materia.cad.ui.CadSketchPicking.CadSketchPickingSurface;
import materia.cad.ui.CosmeticThreadPresentation.CosmeticThreadHost;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.cad.ui.SceneOverlayHosts.SceneCosmeticThreadHost;
import materia.cad.ui.SceneOverlayHosts.SceneSourceFaceHost;
import materia.cad.ui.SourceFacePresentation.SourceFaceHost;
import materia.project.SceneSourceMap;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import materia.scene.NodeId;
import materia.spatial.ConvexHullVertices.CollisionHullResult;
import std.Disposable;
import std.Observable;

/** The CAD features, sketches, and part projects of one editable scene: their state and the surface CAD tools edit. */
class SceneCadAdapter extends ForwardingSceneSurface implements CadSketchPickingSurface implements CadEditSurface implements CadSceneQueries implements CadOverlayScene implements ScenePartHooks implements Observable {
  public static final SCENE_KEY = ExtensionKey<SceneCadAdapter>("cad.scene-adapter",
    raw -> raw as? SceneCadAdapter);
  static final CLEANUP_KEY = ExtensionKey<SceneCadCleanup>("cad.scene-adapter-cleanup",
    raw -> raw as? SceneCadCleanup);

  public static function forScene(host:SceneAuthoringSurface):SceneCadAdapter {
    final found = host.extensions.get(SCENE_KEY);
    if (found != null) return found;
    final adapter = SceneCadAdapter(host);
    host.extensions.set(SCENE_KEY, adapter);
    host.extensions.set(CLEANUP_KEY, SceneCadCleanup(adapter));
    return adapter;
  }

  public static function existing(scene:SceneSurface):Null<SceneCadAdapter>
    return scene.extensions.get(SCENE_KEY);

  /** Returns the scene's registered `SceneCadAdapter`, throwing if `CadEditorExtension` did not initialize it. */
  public static function of(scene:SceneSurface):SceneCadAdapter
    return existing(scene) ?? throw "The scene's cad surface is not built yet";

  /** Creates or reuses the scene's `SceneCadAdapter` and registers all CAD extension slots on `host.extensions`. */
  public static function register(host:SceneAuthoringSurface):SceneCadAdapter {
    final adapter = forScene(host);
    host.extensions.set<CadPartSceneSurface>(CadSceneSurfaces.KEY, adapter);
    host.extensions.set<CadEditSurface>(CadEditSurfaces.KEY, adapter);
    host.extensions.set<CadSceneQueries>(CadEditSurfaces.QUERIES_KEY, adapter);
    host.extensions.set<ScenePartHooks>(ScenePartHookSlots.KEY, adapter);
    return adapter;
  }

  public final document:EditorDocument;
  var pendingChoice:Null<PendingReferenceChoice> = null;
  var selectedCadFace:Null<Shape> = null;
  var selectedCadFaceFingerprint:Null<TopologyFingerprint> = null;
  public final sketchController:SketchEditController;
  public var activeSketchEdit:Null<CadSketchEditSession> = null;
  public var activeSketchObjectId:Null<String> = null;
  var sketchPointDrag:Null<String> = null;
  var savedSketchDraftRevision:Int = 0;
  var savedSketchDraftPresent:Bool = false;
  public var cadSessions:Map<String, CadDocumentSession> = Map();
  /** Recorded histories of generated parts; rolling one back swaps that part's geometry and step rows. */
  public final histories:PartHistories = PartHistories();
  /** A sheet base uses an explicitly chosen stock and development rule. */
  public final sheetAuthoring = SheetMetalAuthoring();
  /** Told why a part refused to apply its sketch draft. */
  public var onSketchRefused:Null<(String) -> Void> = null;

  public function new(public final host:SceneAuthoringSurface) {
    super(host);
    document = host.document;
    sketchController = SketchEditController(() -> host.refreshSelectionRevision());
  }

  internal function closeCadState():Void {
    final previousFace = selectedCadFace;
    selectedCadFace = null;
    selectedCadFaceFingerprint = null;
    previousFace?.close();
    histories.clear();
    closeSessions();
  }

  public function hasActivePart():Bool return part != null;
  public function cadCollisionHull(id:String):CollisionHullResult return cadSession(id).collisionHull();

  // ---- Detail overlays ----
  public function cosmeticThreadHost():CosmeticThreadHost
    return SceneCosmeticThreadHost(host, id -> cadSessions.get(id)?.geometry());
  public function sourceFaceHost(detailNode:(String, Int) -> Null<NodeId>):SourceFaceHost
    return SceneSourceFaceHost(host, detailNode, () -> part);
  public function cadModelFor(id:String):Null<CadSessionModelRef> return cadSessions.get(id)?.model;

  // ---- Part project ----
  public var part:Null<HxonPartProject> {
    get return extensions.get(HxonPartProject.SCENE_KEY);
  }
  public function attachPart(value:HxonPartProject):Void extensions.set(HxonPartProject.SCENE_KEY, value);
  public function activePart():Null<HxonPartProject> return part;
  public function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void
    host.replacePartGeometry(item, meshes);
  public function partFocusChanged():Void host.partFocusChanged();

  // ---- Selection state read from the scene ----
  public var selectedCadFaceIndex:Int {
    get return host.selectedCadFaceIndex;
  }
  public var selectedCadFaceX:Float {
    get return host.selectedCadFaceX;
  }
  public var selectedCadFaceY:Float {
    get return host.selectedCadFaceY;
  }
  public var selectedCadEdgeIndex:Int {
    get return host.selectedCadEdgeIndex;
  }
  public var partEdgeSegments:Null<Array<Array<Float>>> {
    get return host.partEdgeSegments;
  }
  @:borrowed public function selectedCadFaceShape():Null<Shape> return selectedCadFace;
  public function selectedCadFaceFingerprintValue():Null<TopologyFingerprint> return selectedCadFaceFingerprint;
  public function selectCadFeatureKey(key:String):Void host.setSelectedFeatureKeyState(key);
  public function selectedFeatureKeyValue():Null<String> {
    final key = host.treeSelectionKey();
    return key == host.selectedId ? null : key;
  }
  public function setSelectedFeatureKeyState(key:Null<String>):Void host.setSelectedFeatureKeyState(key);
  public function setSelectedIdValue(id:String):Void host.setSelectedIdValue(id);
  public function clearPartEdgeAndFaceState():Void {
    final previousFace = selectedCadFace;
    selectedCadFace = null;
    selectedCadFaceFingerprint = null;
    previousFace?.close();
    host.clearPartEdgeAndFaceState();
  }
  public function setSelectedCadFaceState(face:Shape, index:Int, x:Float, y:Float,
      fingerprint:TopologyFingerprint):Void {
    final previousFace = selectedCadFace;
    selectedCadFace = face;
    selectedCadFaceFingerprint = fingerprint;
    previousFace?.close();
    host.setSelectedFaceState(index, x, y);
  }
  public function clearPickedFaceState():Void host.clearPickedFaceState();
  public function setSelectedCadEdgeIndexValue(index:Int):Void host.setSelectedCadEdgeIndexValue(index);
  public function setPartEdgeState(indices:Array<Int>, segments:Null<Array<Array<Float>>>):Void
    host.setPartEdgeSelection(indices, segments);
  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}> return host.pickedFaceInfo();
  public function partEdgeSelection():Array<Int> return host.partEdgeIndices;
  public function showPartEdges(id:String, indices:Array<Int>):Void host.showPartEdges(id, indices);
  public function notifySelectionChanged():Void host.refreshSelectionRevision();
  public function refreshSelectionRevision():Void host.refreshSelectionRevision();
  public function selectionRevisionValue():Int return host.selectionRevision;
  public function visualRevisionValue():Int return host.visualRevision;
  public function clearFaceHover(id:String):Void host.clearFaceHover(id);
  public function clearSelectedCadFace():Void CadSketchPicking.clearSelectedCadFace(this);

  // ---- Geometry publication and CAD sessions ----
  public function publishCadSessionGeometry(id:String, data:GeometryData, width:Float, height:Float,
      depth:Float):Void
    host.publishCadObjectGeometry(id, data, {width: width, height: height, depth: depth});
  public function publishCadHistoryGeometry(id:String, data:GeometryData):Void
    host.publishCadObjectGeometry(id, data);
  public function forEachCadSession(visitor:(String, CadDocumentSession) -> Void):Void {
    for (id => session in cadSessions) {
      if (session != null) visitor(id, session);
    }
  }
  public function cadSession(id:String):CadDocumentSession return requireCadSession(id);
  public function requireCadSession(id:String):CadDocumentSession
    return cadSessions.get(id) ?? throw "CAD document session is unavailable for: " + id;
  public function closeSessions():Void {
    for (session in cadSessions) session.close();
    cadSessions = Map();
  }
  public function partHistoriesRef():PartHistories return histories;
  public function sourceMapRef():Null<SceneSourceMap> return host.sourceMap;
  public function pendingChoiceState():Null<PendingReferenceChoice> return pendingChoice;
  public function setPendingChoiceState(choice:Null<PendingReferenceChoice>):Void pendingChoice = choice;

  // ---- CAD objects and features ----
  public function canCreate():Bool return host.canCreate();
  public function createMountingPlate():Bool
    return host.createDefault("cad-plate", "plate", "Create mounting plate");
  public function createBracket():Bool
    return host.createDefault("cad-bracket", "bracket", "Create L bracket");
  public function createCadPart():Bool
    return host.createDefault("cad-part", "part", "Create CAD part");
  public function importStep(path:String, ?supplierId:String):Bool return host.importStep(path, supplierId);
  public function setCadParameter(id:String, name:String, value:Float):Void
    CadFeatureEditing.setCadPlateParameter(this, id, name, value);
  @:borrowed public function selectedCadFeature(id:String):Null<Feature>
    return CadSketchPicking.selectedCadFeature(this, id);
  public function applyCadEdit(id:String, label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool
    return CadSketchPicking.applyCadEdit(this, id, label, redo, undo);
  public function syncCadSession(id:String):Void CadSketchPicking.syncCadSession(this, id);
  public function advanceCadMeshRefinement():Bool return CadSketchPicking.advanceCadMeshRefinement(this);
  public function remapSelectedCadFace(session:CadDocumentSession, priorFace:Null<Shape>,
      fingerprint:TopologyFingerprint):Int
    return CadSketchPicking.remapSelectedCadFace(this, session, priorFace, fingerprint);

  // ---- Feature history ----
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

  // ---- Sketch drafts ----
  public function activeSketchEditFor(id:String):Null<CadSketchEditSession>
    return activeSketchObjectId == id ? activeSketchEdit : null;
  public function hasActiveCadSketchDraft():Bool return activeSketchEdit != null;
  public function activeSketchEditState():Null<CadSketchEditSession> return activeSketchEdit;
  public function activeSketchObjectIdState():Null<String> return activeSketchObjectId;
  public function setActiveSketchEditState(session:Null<CadSketchEditSession>, objectId:Null<String>):Void {
    activeSketchEdit = session;
    activeSketchObjectId = objectId;
  }
  public function sketchPointDragState():Null<String> return sketchPointDrag;
  public function setSketchPointDragState(pointId:Null<String>):Void sketchPointDrag = pointId;
  public function markSketchDraftSaved(present:Bool, revision:Int):Void {
    savedSketchDraftPresent = present;
    savedSketchDraftRevision = revision;
  }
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
  public function sketchControllerRef():SketchEditController return sketchController;
  public function createSketch():Bool return CadSketchPicking.createSketch(this);
  public function beginSketchDraftPointDrag(pointId:String):Bool
    return CadSketchPicking.beginSketchDraftPointDrag(this, pointId);
  public function dragSketchDraftPoint(x:Float, y:Float):Bool
    return CadSketchPicking.dragSketchDraftPoint(this, x, y);
  public function endSketchDraftPointDrag(keep:Bool):Void CadSketchPicking.endSketchDraftPointDrag(this, keep);
  public function sketchDraftPointNear(x:Float, y:Float, radius:Float):Null<String>
    return CadSketchPicking.sketchDraftPointNear(this, x, y, radius);
  public function canBeginSelectedSketchEdit():Bool return CadSketchPicking.canBeginSelectedSketchEdit(this);
  public function beginSelectedSketchEdit():Bool return CadSketchPicking.beginSelectedSketchEdit(this);
  public function openCadSketch(id:String, session:CadSketchEditSession, plane:Plane):Void
    CadSketchPicking.openCadSketch(this, id, session, plane);
  public function cancelSelectedSketchEdit():Bool return CadSketchPicking.cancelSelectedSketchEdit(this);
  public function applySelectedSketchEdit():Bool return CadSketchPicking.applySelectedSketchEdit(this);
}

/** Owns `SceneCadAdapter`'s disposal inside `SceneSurface.extensions` so borrowed lookups are non-`Disposable`. */
private class SceneCadCleanup implements Disposable {
  public function new(final adapter:SceneCadAdapter) {}

  public function dispose():Void adapter.closeCadState();
}
