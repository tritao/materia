package app.workbench;

import app.scene.EditorScene;
import materia.cad.ui.CadEditSurface;
import materia.cad.ui.CadEditSurface.CadEditSurfaces;
import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.human.ui.HumanWorkerKind.WorkerSceneSurface;
import materia.human.ui.HumanWorkerKind.WorkerSceneSurfaces;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;
import materia.machine.ui.StockSimulationKind.StockSimulationSceneSurface;
import materia.machine.ui.StockSimulationKind.StockSceneSurfaces;
import materia.project.scene.SceneObjectData;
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
import std.Observable;

/** The domain surfaces of an `EditorScene`, built by their UI kits over its edit contract. */
typedef SceneExtrusionAdapter = materia.machine.ui.EditorExtrusionScene;

typedef SceneStockAdapter = materia.machine.ui.EditorStockScene;
typedef SceneWorkerAdapter = materia.human.ui.EditorWorkerScene;

/** Puts the surfaces that workbenches and render contributors look up into `scene.extensions`. */
class SceneSurfaceSlots {
  public static function register(scene:EditorScene):Void {
    scene.extensions.set<CadPartSceneSurface>(CadSceneSurfaces.KEY, scene.cad);
    scene.extensions.set<CadEditSurface>(CadEditSurfaces.KEY, scene.cad);
    scene.extensions.set<ExtrusionSceneSurface>(ExtrusionSceneSurfaces.KEY, scene.extrusion);
    scene.extensions.set<StockSimulationSceneSurface>(StockSceneSurfaces.KEY, scene.stock);
    scene.extensions.set<WorkerSceneSurface>(WorkerSceneSurfaces.KEY, scene.workers);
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
