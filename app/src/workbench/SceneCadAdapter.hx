package app.workbench;

import app.core.ui.ForwardingSceneSurface;
import app.scene.EditorScene;
import materia.cad.ui.CadRenderContributor.CadOverlayScene;
import materia.cad.ui.CosmeticThreadPresentation.CosmeticThreadHost;
import materia.cad.ui.SourceFacePresentation.SourceFaceHost;
import materia.cad.ui.CadEditSurface;
import materia.cad.ui.CadRenderContributor.CadSessionModelRef;
import materia.cad.ui.SceneOverlayHosts.SceneCosmeticThreadHost;
import materia.cad.ui.SceneOverlayHosts.SceneSourceFaceHost;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.parametric.Feature;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.ui.CadDocumentSession;
import materia.cad.ui.CadFeatureEditing;
import materia.cad.ui.CadReferenceRepair.PendingReferenceChoice;
import materia.cad.ui.CadSketchEditSession;
import materia.cad.ui.CadSketchPicking;
import materia.cad.ui.CadSketchPicking.CadSketchPickingSurface;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.PartHistories;
import materia.cad.ui.SheetMetalAuthoring;
import materia.cad.ui.SketchEditController;
import haxeon.ui.editing.EditorDocument;
import materia.project.SceneSourceMap;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import materia.scene.NodeId;
import std.Observable;

/** The CAD features, sketches, and part projects of one `EditorScene`: their state and the surface CAD tools edit. */
class SceneCadAdapter extends ForwardingSceneSurface implements CadSketchPickingSurface implements CadEditSurface implements CadOverlayScene implements Observable {
  public final document:EditorDocument;
  internal var pendingChoice:Null<PendingReferenceChoice> = null;
  internal final sketchController:SketchEditController;
  internal var activeSketchEdit:Null<CadSketchEditSession>;
  internal var activeSketchObjectId:Null<String>;
  internal var sketchPointDrag:Null<String>;
  internal var savedSketchDraftRevision:Int = 0;
  internal var savedSketchDraftPresent:Bool = false;
  internal var cadSessions:Map<String, CadDocumentSession> = Map();
  /** Recorded histories of generated parts; rolling one back swaps that part's geometry and step rows. */
  public final histories:PartHistories = PartHistories();
  /** A sheet base uses an explicitly chosen stock and development rule. */
  public final sheetAuthoring = SheetMetalAuthoring();
  /** Told why a part refused to apply its sketch draft. */
  public var onSketchRefused:Null<(String) -> Void> = null;

  public function new(internal final scene:EditorScene) {
    super(scene);
    document = scene.document;
    sketchController = SketchEditController(() -> scene.refreshSelectionRevision());
  }

  // ---- Detail overlays ----
  public function cosmeticThreadHost():CosmeticThreadHost
    return SceneCosmeticThreadHost(scene, id -> cadSessions.get(id)?.geometry());
  public function sourceFaceHost(detailNode:(String, Int) -> Null<NodeId>):SourceFaceHost
    return SceneSourceFaceHost(scene, detailNode, () -> part);
  public function cadModelFor(id:String):Null<CadSessionModelRef> return cadSessions.get(id)?.model;

  // ---- Part project ----
  public var part:Null<HxonPartProject> {
    get return extensions.get(HxonPartProject.SCENE_KEY);
  }
  public function attachPart(value:HxonPartProject):Void extensions.set(HxonPartProject.SCENE_KEY, value);
  public function activePart():Null<HxonPartProject> return part;
  public function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void
    scene.replacePartGeometry(item, meshes);
  public function partFocusChanged():Void scene.partFocusChanged();

  // ---- Selection state read from the scene ----
  public var selectedCadFaceIndex:Int {
    get return scene.selectedCadFaceIndex;
  }
  public var selectedCadFaceX:Float {
    get return scene.selectedCadFaceX;
  }
  public var selectedCadFaceY:Float {
    get return scene.selectedCadFaceY;
  }
  public var selectedCadEdgeIndex:Int {
    get return scene.selectedCadEdgeIndex;
  }
  public var partEdgeSegments:Null<Array<Array<Float>>> {
    get return scene.partEdgeSegments;
  }
  @:borrowed public function selectedCadFaceShape():Null<Shape> return scene.selection.selectedCadFace;
  public function selectedCadFaceFingerprintValue():Null<TopologyFingerprint>
    return scene.selection.selectedCadFaceFingerprint;
  public function selectCadFeatureKey(key:String):Void scene.selection.selectedFeatureKey = key;
  public function selectedFeatureKeyValue():Null<String> return scene.selection.selectedFeatureKey;
  public function setSelectedFeatureKeyState(key:Null<String>):Void scene.selection.selectedFeatureKey = key;
  public function setSelectedIdValue(id:String):Void scene.selection.selectedId = id;
  public function clearPartEdgeAndFaceState():Void scene.selection.clearPartEdgeAndFace();
  public function setSelectedCadFaceState(face:Shape, index:Int, x:Float, y:Float,
      fingerprint:TopologyFingerprint):Void scene.selection.setSelectedCadFace(face, index, x, y, fingerprint);
  public function clearPickedFaceState():Void scene.selection.pickedFace = null;
  public function setSelectedCadEdgeIndexValue(index:Int):Void scene.selection.selectedCadEdgeIndex = index;
  public function setPartEdgeState(indices:Array<Int>, segments:Null<Array<Array<Float>>>):Void
    scene.setPartEdgeSelection(indices, segments);
  public function pickedFaceInfo():Null<{index:Int,
    pointMm:Null<Array<Float>>}> return scene.selection.pickedFaceInfo();
  public function partEdgeSelection():Array<Int> return scene.partEdgeIndices;
  public function showPartEdges(id:String, indices:Array<Int>):Void scene.showPartEdges(id, indices);
  public function notifySelectionChanged():Void scene.refreshSelectionRevision();
  public function refreshSelectionRevision():Void scene.refreshSelectionRevision();
  public function selectionRevisionValue():Int return scene.selectionRevision;
  public function visualRevisionValue():Int return scene.visualRevision;
  public function clearFaceHover(id:String):Void scene.presentation.faceHoverIndexes.remove(id);
  public function clearSelectedCadFace():Void CadSketchPicking.clearSelectedCadFace(this);

  // ---- Geometry publication and CAD sessions ----
  public function publishCadSessionGeometry(id:String, data:GeometryData, width:Float, height:Float,
      depth:Float):Void {
    final item = scene.requiredObject(id);
    scene.setGeometryData(scene.runtimeFor(id).geometry, data);
    item.width = Math.max(Math.abs(width), 0.000001);
    item.height = Math.max(Math.abs(height), 0.000001);
    item.depth = Math.max(Math.abs(depth), 0.000001);
    scene.publish();
  }
  public function publishCadHistoryGeometry(id:String, data:GeometryData):Void {
    scene.setGeometryData(scene.runtimeFor(id).geometry, data);
    scene.publish();
  }
  public function forEachCadSession(visitor:(String, CadDocumentSession) -> Void):Void {
    for (id => session in cadSessions) {
      if (session != null) visitor(id, session);
    }
  }
  public function cadSession(id:String):CadDocumentSession return requireCadSession(id);
  internal function requireCadSession(id:String):CadDocumentSession
    return cadSessions.get(id) ?? throw "CAD document session is unavailable for: " + id;
  internal function closeSessions():Void {
    for (session in cadSessions) session.close();
    cadSessions = Map();
  }
  public function partHistoriesRef():PartHistories return histories;
  public function sourceMapRef():Null<SceneSourceMap> return scene.sourceMap;
  public function pendingChoiceState():Null<PendingReferenceChoice> return pendingChoice;
  public function setPendingChoiceState(choice:Null<PendingReferenceChoice>):Void pendingChoice = choice;

  // ---- CAD objects and features ----
  public function canCreate():Bool return scene.canCreate();
  public function createMountingPlate():Bool
    return scene.model.createDefault(scene, "cad-plate", "plate", "Create mounting plate");
  public function createBracket():Bool
    return scene.model.createDefault(scene, "cad-bracket", "bracket", "Create L bracket");
  public function createCadPart():Bool
    return scene.model.createDefault(scene, "cad-part", "part", "Create CAD part");
  public function importStep(path:String, ?supplierId:String):Bool return scene.extrusion.importStep(path, supplierId);
  public function setCadParameter(id:String, name:String, value:Float):Void
    CadFeatureEditing.setCadPlateParameter(this, id, name, value);
  @:borrowed public function selectedCadFeature(id:String):Null<Feature>
    return CadSketchPicking.selectedCadFeature(this, id);
  public function applyCadEdit(id:String, label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool
    return CadSketchPicking.applyCadEdit(this, id, label, redo, undo);
  public function syncCadSession(id:String):Void CadSketchPicking.syncCadSession(this, id);
  public function advanceCadMeshRefinement():Bool return CadSketchPicking.advanceCadMeshRefinement(this);
  internal function remapSelectedCadFace(session:CadDocumentSession, priorFace:Null<Shape>,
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
  internal function markSaved():Void {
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
