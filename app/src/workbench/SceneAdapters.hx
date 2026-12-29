package app.workbench;

import app.core.ui.ForwardingSceneRenderHost;
import app.core.ui.ForwardingSceneSurface;
import app.scene.EditorScene;
import app.scene.SceneObjectMutations;
import materia.cad.ui.CadDocumentSession;
import materia.cad.ui.CadRenderContributor.CadSessionModelRef;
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
import materia.project.scene.SceneObjectData;
import materia.project.scene.WorkerObjectData;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import materia.sim.runtime.SceneCollision.SceneCollisionSource;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.spatial.ConvexHullVertices.CollisionHullResult;
import materia.scene.ChangeSet;
import materia.scene.GeometryData;
import materia.scene.NodeId;
import materia.scene.PerspectiveCamera.PerspectiveRay;
import materia.scene.Scene;
import materia.scene.SceneSnapshot;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;
import materia.machine.ui.StockSimulationKind.StockSceneSurfaces;
import materia.human.ui.HumanWorkerKind.WorkerSceneSurfaces;
import std.Observable;

/** Puts the surfaces that workbenches and render contributors look up into `scene.extensions`. */
class SceneSurfaceSlots {
  public static function register(scene:EditorScene):Void {
    scene.extensions.set<CadPartSceneSurface>(CadSceneSurfaces.KEY, scene.cad);
    scene.extensions.set<ExtrusionSceneSurface>(ExtrusionSceneSurfaces.KEY, scene.extrusion);
    scene.extensions.set<StockSimulationSceneSurface>(StockSceneSurfaces.KEY, scene.stock);
    scene.extensions.set<WorkerSceneSurface>(WorkerSceneSurfaces.KEY, scene.workers);
  }
}

/** Profile placement, supplier imports, and slot mates of one `EditorScene`. */
class SceneExtrusionAdapter extends ForwardingSceneSurface implements ExtrusionEditingSurface implements Observable {
  public var extrusionTargetProvider:Null<(String) -> Null<ExtrusionTarget>> = null;
  public var extrusionPlacement:ExtrusionPlacement {
    get return extensions.getOrCreate(ExtrusionPlacement.SCENE_KEY, () -> ExtrusionPlacement(this));
  }

  public function new(final scene:EditorScene) {
    super(scene);
  }

  public function extrusionPlacementRef():ExtrusionPlacement return extrusionPlacement;
  public function cadModelFor(id:String):Null<CadSessionModelRef> return scene.cad.cadSessions.get(id)?.model;
  public function externalExtrusionTarget(id:String):Null<ExtrusionTarget> {
    final provider = extrusionTargetProvider;
    return provider == null ? null : provider(id);
  }
  public function applyExtrusionPoses(updates:Array<ExtrusionPoseUpdate>):Void scene.applyObjectPoses(updates);
  public function canCreate():Bool return scene.canCreate();
  public function importStep(path:String, ?supplierId:String):Bool
    return ExtrusionEditing.importStep(this, path, supplierId);
  public function importSupplierHardware(path:String, productId:String):Bool
    return ExtrusionEditing.importSupplierHardware(this, path, productId);
  public function setExtrusionLength(id:String, value:Float):Void ExtrusionEditing.setExtrusionLength(this, id, value);
  public function setExtrusionSlotDistance(id:String, distance:Float):Void
    ExtrusionEditing.setExtrusionSlotDistance(this, id, distance);
  public function detachExtrusion(id:String):Bool return ExtrusionEditing.detachExtrusion(this, id);
  public function refreshExtrusionMates():Void if (extrusionPlacement.refresh()) scene.publish();
  public function allocateSceneId(prefix:String):String return scene.model.allocateId(scene, prefix);
  public function addSceneRecord(label:String, record:SceneObjectData):Bool
    return SceneObjectMutations.addSceneRecord(scene, label, record);
  public function applyCadEdit(id:String, label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool return scene.cad.applyCadEdit(id, label, redo, undo);
  public function notifyExtrusionSelection(id:String):Void if (id == selectedId) scene.refreshSelectionRevision();
}

/** Stock simulation objects of one `EditorScene`. */
class SceneStockAdapter extends ForwardingSceneRenderHost implements StockSimulationSceneSurface {

  public function new(final scene:EditorScene) {
    super(scene);
  }

  public function canCreate():Bool return scene.canCreate();
  public function createStockSimulation(?source:String,
      ?size:{width:Float, height:Float, depth:Float}, ?label:String):Bool
    return scene.model.createDefault(scene, StockSimulationKind.KIND, "stock", "Create stock simulation",
      record -> {
        if (source != null) record.setExtension(StockSimulationKind.SOURCE_EXTENSION_KEY, source);
        if (size != null) {
          record.width = size.width;
          record.height = size.height;
          record.depth = size.depth;
        }
        if (label != null && label != "") record.label = label;
      });
  public function setStockSimulationSource(id:String, source:Null<String>,
      ?size:{width:Float, height:Float, depth:Float}, ?label:String):Bool {
    final item = scene.requiredObject(id);
    if (item.kind != StockSimulationKind.KIND) throw 'Scene object "$id" is not a stock simulation';
    final after = scene.records();
    for (record in after) {
      if (record.id == id) {
        record.setExtension(StockSimulationKind.SOURCE_EXTENSION_KEY, source);
        if (size != null) {
          record.width = size.width;
          record.height = size.height;
          record.depth = size.depth;
        }
        if (label != null && label != "") record.label = label;
        break;
      }
    }
    return scene.model.replaceRecordsWithUndo(scene, "Change stock simulation source", after, id, 256);
  }
  public function setStockSimulationPosition(id:String, position:Int):Void
    StockSimulationRenderContributor.setPosition(this, id, position);
  public function setStockSimulationColouring(id:String, mode:String):Void
    StockSimulationRenderContributor.setColouring(this, id, mode);
}

/** Authored workers of one `EditorScene`. */
class SceneWorkerAdapter extends ForwardingSceneSurface implements WorkerSceneSurface {

  public function new(final scene:EditorScene) {
    super(scene);
  }

  public function canCreate():Bool return scene.canCreate();
  public function createWorker():Bool
    return scene.model.createDefault(scene, HumanWorkerKind.KIND, "worker", "Create worker");
  public function workerData(id:String):Null<WorkerObjectData> {
    final item = scene.object(id);
    return item != null && item.kind == HumanWorkerKind.KIND ? item.worker : null;
  }
  public function workerRotation(id:String):Null<Array<Float>> return scene.object(id)?.rotation;
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>
    return scene.cad.partCollisionBounds(id);
  public function hasWorkerVisual(id:String):Bool return HumanWorkerRenderContributor.hasVisual(scene, id);

  /** Replaces the authored worker payload in one undoable scene edit. */
  public function setWorkerData(id:String, worker:WorkerObjectData):Bool {
    final item = scene.requiredObject(id);
    if (item.kind != HumanWorkerKind.KIND) throw 'Scene object "$id" is not a worker';
    final after = scene.records();
    final cost = HumanWorkerKind.applyWorkerData(after, id, worker, item.worker?.asset);
    return scene.model.replaceRecordsWithUndo(scene, "Edit worker", after, id, cost);
  }

  /** Sets an authored worker's only editable rotation, about the floor normal. */
  public function setWorkerYaw(id:String, yaw:Float):Bool {
    final item = scene.requiredObject(id);
    if (item.kind != HumanWorkerKind.KIND) throw 'Scene object "$id" is not a worker';
    final after = scene.records();
    HumanWorkerKind.applyWorkerYaw(after, id, yaw);
    return scene.model.replaceRecordsWithUndo(scene, "Rotate worker", after, id, 256);
  }
}

/** One `EditorScene` as the simulation and the collision checks read it. */
class SceneSimulationAdapter implements SimulationSceneHost implements SceneCollisionSource implements Observable {
  final scene:EditorScene;

  public function new(scene:EditorScene) this.scene = scene;

  public var revision:Int {
    get return scene.revision;
  }
  public var contentRevision:Int {
    get return scene.contentRevision;
  }
  public var environmentRevision:Int {
    get return scene.environmentRevision;
  }

  public function records():Array<SceneObjectData> return scene.records();
  public function hasObject(id:String):Bool return scene.hasObject(id);
  public function objectRotation(id:String):Null<Array<Float>> return scene.objectRotation(id);
  public function objectFlags(id:String):Null<{final dynamicBody:Bool, final collisionEnabled:Bool}>
    return scene.objectFlags(id);
  public function isCadPart(id:String):Bool return scene.cad.isCadPart(id);
  public function hasCollisionBody(id:String):Bool return scene.cad.hasCollisionBody(id);
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>
    return scene.cad.partCollisionBounds(id);
  public function cadCollisionHull(id:String):CollisionHullResult return scene.cad.cadSession(id).collisionHull();
  public function setWorkerVisualsVisible(visible:Bool):Void scene.setRuntimeVisualsVisible(visible);
  public function prepareFrame(cosmeticThreads:Bool = true):Void scene.prepareFrame(cosmeticThreads);
  public function renderSnapshot():SceneSnapshot return scene.renderSnapshot();
  public function configurePosedView(view:SceneView, viewProjection:Transform,
      poses:Array<SimulationPoseVisual>):SceneView return scene.configureRenderView(view, viewProjection, poses);
  public function configureSensorView(view:SceneView, poses:Array<SimulationPoseVisual>):SceneView
    return scene.configureSensorView(view, poses);
  public function pickRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0.0):String
    return scene.pickRayWithView(view, ray, edgeAngularTolerance);

  @:borrowed public function runtimeContentScene():Scene return scene.nativeScene();
  public function setRuntimeNodeSource(node:NodeId, source:Null<String>):Void scene.setRuntimeNodeSource(node, source);
  public function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:ChangeSet):Void
    scene.publishRuntimeNodes(nodes, changes);
  public function setRuntimeGeometry(id:String, data:GeometryData):Void scene.setRuntimeGeometry(id, data);
  public function setRuntimeGeometries(changed:Map<String, GeometryData>):Void scene.setRuntimeGeometries(changed);
  public function clearRuntimeGeometry(id:String):Void scene.clearRuntimeGeometry(id);
  public function setRuntimeGeometryParts(id:String, count:Int, changed:Map<Int, GeometryData>):Void
    scene.setRuntimeGeometryParts(id, count, changed);
  public function setRuntimeGeometryPartTransform(id:String, index:Int, transform:Transform):Void
    scene.setRuntimeGeometryPartTransform(id, index, transform);
  public function setRuntimeGeometryPartTransforms(changed:Map<String, Map<Int, Transform>>):Void
    scene.setRuntimeGeometryPartTransforms(changed);
}
