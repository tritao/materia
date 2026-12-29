package app.core.ui;

import app.core.ui.SceneRenderContributor.SceneObjectPoseUpdate;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import nativekit.scene.ChangeSet;
import nativekit.scene.GeometryData;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;

/** `ForwardingSceneSurface` for adapters whose domain interface also reaches the render bridge. */
class ForwardingSceneRenderHost extends ForwardingSceneSurface implements SceneRenderHost {

  public function new(final renderHost:SceneRenderHost) {
    super(renderHost);
  }

  @:borrowed public function nativeScene():Scene return renderHost.nativeScene();
  public function objectNode(id:String):Null<NodeId> return renderHost.objectNode(id);
  public function setObjectGeometryData(id:String, data:GeometryData):Void renderHost.setObjectGeometryData(id, data);
  public function mapRuntimeNode(node:NodeId, objectId:String):Void renderHost.mapRuntimeNode(node, objectId);
  public function unmapRuntimeNode(node:NodeId):Void renderHost.unmapRuntimeNode(node);
  public function publishRender(updatedNodes:Null<Array<NodeId>>, physicsChanged:Bool = false):Void
    renderHost.publishRender(updatedNodes, physicsChanged);
  public function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:ChangeSet):Void
    renderHost.publishRuntimeNodes(nodes, changes);
  public function applyObjectPoses(updates:Array<SceneObjectPoseUpdate>):Void renderHost.applyObjectPoses(updates);
}
