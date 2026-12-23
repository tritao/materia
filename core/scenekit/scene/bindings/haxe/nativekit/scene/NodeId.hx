package nativekit.scene;

import NativeKitScene;

/** Stable identity for one positioned item in a scene hierarchy. */
class NodeId {
  final value:nkscene_node_id;

  @:allow(nativekit.scene.Transaction) private function new(value:nkscene_node_id) {
    this.value = value;
  }

  @:allow(nativekit.scene.PickResult, nativekit.scene.SceneNode,
    nativekit.scene.SpatialIndex,
    nativekit.scene.SceneSnapshot,
    nativekit.scene.SceneInteraction) static function fromNative(value:nkscene_node_id):NodeId return new NodeId(value);

  /** Returns the stable 64-bit node value for logging or maps. */
  public function stableValue():Int64 return value.get_value();

  public function equals(other:NodeId):Bool return stableValue() == other.stableValue();

  @:allow(nativekit.scene.Transaction, nativekit.scene.SceneView,
    nativekit.scene.VisibilityFilter, nativekit.scene.SelectionSet, nativekit.scene.SceneRenderer,
    nativekit.scene.SceneSnapshot, nativekit.scene.TransformUpdate,
    nativekit.scene.SpatialIndex, nativekit.scene.SceneInteraction) function nativeValue():nkscene_node_id return value;
}
