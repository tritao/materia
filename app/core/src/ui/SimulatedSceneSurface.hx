package app.core.ui;

import materia.scene.ChangeSet;
import materia.scene.GeometryData;
import materia.scene.NodeId;
import materia.scene.PerspectiveCamera.PerspectiveRay;
import materia.scene.Scene;
import materia.scene.ScenePoseOverride;
import materia.scene.SceneSnapshot;
import materia.scene.SceneView;
import materia.scene.Transform;

/** An authored scene as a runtime reads it, poses it and publishes its own nodes into it. */
interface SimulatedSceneSurface extends SceneSurface {
  public private(set) var revision:Int;
  public private(set) var contentRevision:Int;
  public private(set) var environmentRevision:Int;

  public function hasObject(id:String):Bool;
  public function objectRotation(id:String):Null<Array<Float>>;
  public function objectFlags(id:String):Null<{final dynamicBody:Bool, final collisionEnabled:Bool}>;
  public function setRuntimeVisualsVisible(visible:Bool):Void;
  public function prepareFrame(cosmeticThreads:Bool = true):Void;
  public function renderSnapshot():SceneSnapshot;
  public function configureRenderView(view:SceneView, viewProjection:Transform,
      ?poses:Array<ScenePoseOverride>, ?hoveredId:String, hoveredFaceIndex:Int = -1,
      ?collisions:Array<SceneCollisionPair>, cosmeticThreads:Bool = true):SceneView;
  public function configureSensorView(view:SceneView, poses:Array<ScenePoseOverride>):SceneView;
  public function pickRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0.0):String;
  @:borrowed public function nativeScene():Scene;
  public function setRuntimeNodeSource(node:NodeId, source:Null<String>):Void;
  public function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:ChangeSet):Void;
  public function setRuntimeGeometry(id:String, data:GeometryData):Void;
  public function setRuntimeGeometries(changed:Map<String, GeometryData>):Void;
  public function clearRuntimeGeometry(id:String):Void;
  public function setRuntimeGeometryParts(id:String, count:Int, changed:Map<Int, GeometryData>):Void;
  public function setRuntimeGeometryPartTransform(id:String, index:Int, transform:Transform):Void;
  public function setRuntimeGeometryPartTransforms(changed:Map<String, Map<Int, Transform>>):Void;
}
