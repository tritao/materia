package nativekit.scene;

import NativeKitScene;

/** Stable identity for one positioned item in a scene hierarchy. */
class NodeId {

  internal function new(final value:nkscene_node_id) {}

  internal static function fromNative(value:nkscene_node_id):NodeId return NodeId(value);

  /** Returns the stable 64-bit node value for logging or maps. */
  public function stableValue():Int64 return value.get_value();

  public function equals(other:NodeId):Bool return stableValue() == other.stableValue();

  internal function nativeValue():nkscene_node_id return value;
}
