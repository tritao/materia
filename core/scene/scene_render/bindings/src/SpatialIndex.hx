package materia.scene;

import NativeKitScene;
import NativeKitSceneRender;

/** 3D ray origin and direction for spatial queries. */
typedef SpatialRay = {
  originX:Float,
  originY:Float,
  originZ:Float,
  directionX:Float,
  directionY:Float,
  directionZ:Float
}

/** Read-only spatial queries and CPU ray picking for one scene snapshot. */
class SpatialIndex implements std.Disposable {
  var disposed:Bool = false;

  private function new(final owner:Ownednkscene_render_spatial_index) {}

  public static function create(snapshot:SceneSnapshot, ?view:SceneView):SpatialIndex {
    var owner:Ownednkscene_render_spatial_index;
    if (view == null) {
      final made = NativeKitSceneRender.nkscene_render_spatial_index_create(snapshot.nativeHandle());
      check(made.status, "spatialIndex.create");
      owner = made.out_index;
    } else {
      final made = NativeKitSceneRender.nkscene_render_spatial_index_create_with_view(snapshot.nativeHandle(),
        view.nativeValue());
      check(made.status, "spatialIndex.create");
      owner = made.out_index;
    }
    return SpatialIndex(owner);
  }

  public function sourceRevision():Int64 {
    ensureLive();
    final result = NativeKitSceneRender.nkscene_render_spatial_index_get_revision(owner.borrow());
    check(result.status, "spatialIndex.sourceRevision");
    return result.out_revision;
  }

  /** Refit this index after a transform-only update to one existing node. */
  public function updateNode(snapshot:SceneSnapshot, node:NodeId):Bool {
    ensureLive();
    final result = NativeKitSceneRender.nkscene_render_spatial_index_update_node(owner.borrow(),
      snapshot.nativeHandle(),
      node.nativeValue());
    check(result.status, "spatialIndex.updateNode");
    return result.out_updated != 0;
  }

  /** Refits all changed bounds, or advances a metadata-only snapshot with an empty array. */
  public function updateNodes(snapshot:SceneSnapshot, nodes:Array<NodeId>):Bool {
    ensureLive();
    final values:Array<nkscene_node_id> = [];
    for (node in nodes) values.push(node.nativeValue());
    final result = NativeKitSceneRender.nkscene_render_spatial_index_update_nodes(owner.borrow(),
      snapshot.nativeHandle(),
      values);
    check(result.status, "spatialIndex.updateNodes");
    return result.out_updated != 0;
  }

  /** Returns nodes whose snapshot bounds overlap the supplied box. */
  public function queryBounds(minX:Float, minY:Float, minZ:Float, maxX:Float, maxY:Float, maxZ:Float):Array<NodeId> {
    ensureLive();
    final bounds = new nkscene_bounds();
    bounds.set_valid(1);
    bounds.set_minimum(0, minX);
    bounds.set_minimum(1, minY);
    bounds.set_minimum(2, minZ);
    bounds.set_maximum(0, maxX);
    bounds.set_maximum(1, maxY);
    bounds.set_maximum(2, maxZ);
    final result = NativeKitSceneRender.nkscene_render_spatial_index_query_bounds(owner.borrow(), bounds);
    check(result.status, "spatialIndex.queryBounds");
    return readNodes(result.out_count);
  }

  /** Returns nodes whose snapshot bounds intersect the supplied ray. */
  public function queryRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):Array<NodeId> {
    ensureLive();
    final ray = makeRay(originX, originY, originZ,
      directionX, directionY, directionZ);
    final result = NativeKitSceneRender.nkscene_render_spatial_index_query_ray(owner.borrow(),
      ray);
    check(result.status, "spatialIndex.queryRay");
    return readNodes(result.out_count);
  }

  /** Returns the nearest visible triangle hit, including source and subelement identity. */
  public function pickRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):PickResult {
    ensureLive();
    final ray = makeRay(originX, originY,
      originZ, directionX, directionY, directionZ);
    final result = NativeKitSceneRender.nkscene_render_spatial_index_pick_ray(owner.borrow(),
      ray);
    check(result.status, "spatialIndex.pickRay");
    return PickResult(result.out_result);
  }

  /** Picks the presented view using this retained scene index and its current pose overrides. */
  public function pickRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):PickResult {
    ensureLive();
    final ray = makeRay(originX, originY, originZ, directionX,
      directionY, directionZ);
    final result = NativeKitSceneRender.nkscene_render_spatial_index_pick_ray_with_view(owner.borrow(),
      view.nativeValue(),
      ray);
    check(result.status, "spatialIndex.pickRayWithView");
    return PickResult(result.out_result);
  }

  public function pickRayWithViewEdges(view:SceneView, ray:SpatialRay, angularTolerance:Float):PickResult {
    ensureLive();
    final nativeRay = makeRay(ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY, ray.directionZ);
    final result = NativeKitSceneRender.nkscene_render_spatial_index_pick_ray_with_view_edges(owner.borrow(),
      view.nativeValue(),
      nativeRay,
      angularTolerance);
    check(result.status, "spatialIndex.pickRayWithViewEdges");
    return PickResult(result.out_result);
  }

  public function dispose():Void {
    if (disposed) return;
    owner.close();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  function readNodes(count:Int64):Array<NodeId> {
    final result:Array<NodeId> = [];
    final total = std.Int64.toInt(count);
    for (index in 0...total) {
      final node = NativeKitSceneRender.nkscene_render_spatial_index_get_node(owner.borrow(), index);
      check(node.status, "spatialIndex.getNode");
      result.push(NodeId.fromNative(node.out_result.get_node()));
    }
    return result;
  }

  static function makeRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):nkscene_render_ray {
    final ray = new nkscene_render_ray();
    ray.set_origin(0, originX);
    ray.set_origin(1, originY);
    ray.set_origin(2, originZ);
    ray.set_direction(0, directionX);
    ray.set_direction(1, directionY);
    ray.set_direction(2, directionZ);
    return ray;
  }

  function ensureLive():Void {
    if (disposed) throw Exception("Spatial index has been disposed");
  }

  static function check(status:Int, operation:String):Void {
    if (status != 0) throw Exception('$operation failed with NativeKit scene status $status');
  }
}
