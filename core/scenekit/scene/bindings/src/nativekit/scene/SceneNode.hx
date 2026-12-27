package nativekit.scene;

import NativeKitScene;

/** Immutable node state captured by a scene snapshot. */
class SceneNode {
  final nodeValue:NodeId;
  final parentValue:Null<NodeId>;
  final sourceId:Int64;
  final geometryId:Int64;
  final materialId:Int64;
  final cameraId:Int64;
  final lightId:Int64;
  final visibleValue:Bool;
  final localTransformValue:Transform;
  final worldTransformValue:Transform;
  final worldTransformRevisionValue:Int64;
  final boundsValue:Bounds;

  @:allow(nativekit.scene.SceneSnapshot) private function new(value:nkscene_snapshot_node) {
    nodeValue = NodeId.fromNative(value.get_node());
    final parent = value.get_parent();
    parentValue = std.Int64.toInt(parent.get_value()) == 0 ? null : NodeId.fromNative(parent);
    sourceId = value.get_source().get_value();
    geometryId = value.get_geometry().get_value();
    materialId = value.get_material().get_value();
    cameraId = value.get_camera().get_value();
    lightId = value.get_light().get_value();
    visibleValue = value.get_visible() != 0;
    localTransformValue = Transform.fromNative(value.get_local_transform());
    worldTransformValue = Transform.fromNative(value.get_world_transform());
    worldTransformRevisionValue = value.get_world_transform_revision();
    boundsValue = Bounds.fromNative(value.get_bounds());
  }

  public function node():NodeId return nodeValue;

  public function parent():Null<NodeId> return parentValue;

  public function sourceValue():Int64 return sourceId;

  public function geometryValue():Int64 return geometryId;

  public function materialValue():Int64 return materialId;

  public function cameraValue():Int64 return cameraId;

  public function lightValue():Int64 return lightId;

  public function visible():Bool return visibleValue;

  public function localTransform():Transform return localTransformValue;

  public function worldTransform():Transform return worldTransformValue;

  public function worldTransformRevision():Int64 return worldTransformRevisionValue;

  public function bounds():Bounds return boundsValue;
}
