package nativekit.scene;

import NativeKitScene;
import std.collections.ReadonlyArray;

/** Immutable read-only scene state captured at one scene revision. */
class SceneSnapshot implements std.Disposable {
  final owner:Ownednkscene_snapshot;
  var disposed:Bool = false;
  var nodeCache:Null<Array<SceneNode>> = null;
  var nodeIndex:Null<Map<String, SceneNode>> = null;
  var childrenIndex:Null<Map<String, Array<NodeId>>> = null;
  var sourceNodeIndex:Null<Map<String, Array<NodeId>>> = null;
  var geometryNodeIndex:Null<Map<String, Array<NodeId>>> = null;
  var materialNodeIndex:Null<Map<String, Array<NodeId>>> = null;

  @:allow(nativekit.scene.Scene) private function new(owner:Ownednkscene_snapshot) {
    this.owner = owner;
  }

  public function nativeHandle():nkscene_snapshot {
    ensureLive();
    return owner.borrow();
  }

  public function revision():Int64 {
    ensureLive();
    var result = NativeKitScene.nkscene_snapshot_get_revision(owner.borrow());
    check(result.status, "snapshot.revision");
    return result.out_revision;
  }

  public function nodeCount():Int {
    ensureLive();
    var result = NativeKitScene.nkscene_snapshot_get_node_count(owner.borrow());
    check(result.status, "snapshot.nodeCount");
    return std.Int64.toInt(result.out_count);
  }

  public function nodeAt(index:Int):SceneNode {
    ensureLive();
    if (index < 0) throw "SceneSnapshot node index cannot be negative";
    var cached = nodeCache;
    if (cached != null) {
      if (index >= cached.length) throw "SceneSnapshot node index is out of range";
      return cached[index];
    }
    var value = new nkscene_snapshot_node();
    value.set_struct_size(nkscene_snapshot_node.byteSize());
    var result = NativeKitScene.nkscene_snapshot_get_node(owner.borrow(), index, value);
    check(result.status, "snapshot.nodeAt");
    return new SceneNode(value);
  }

  /** Returns all published scene nodes. */
  public function nodes():ReadonlyArray<SceneNode> return ensureNodeCache();

  public function findNode(node:NodeId):Null<SceneNode> {
    ensureLive();
    var value = new nkscene_snapshot_node();
    value.set_struct_size(nkscene_snapshot_node.byteSize());
    var result = NativeKitScene.nkscene_snapshot_find_node(owner.borrow(), node.nativeValue(), value);
    if (result.status == NativeKitSceneConstants.NKS_ERROR_STALE_ID) return null;
    check(result.status, "snapshot.findNode");
    return new SceneNode(value);
  }

  public function childrenOf(parent:NodeId):ReadonlyArray<NodeId> {
    ensureNodeCache();
    var index = childrenIndex;
    var result = index != null ? index.get(key(parent)) : null;
    return result == null ? [] : result;
  }

  /** Returns nodes associated with one source entity. */
  public function nodesForSource(source:Int64):ReadonlyArray<NodeId> {
    ensureLive();
    var index = sourceNodeIndex;
    if (index == null) {
      index = new Map();
      sourceNodeIndex = index;
    }
    var sourceKey = std.Int64.toStr(source), cached = index.get(sourceKey);
    if (cached != null) return cached;

    var entity = new nkscene_entity_id();
    entity.set_value(source);
    var countResult = NativeKitScene.nkscene_snapshot_get_source_node_count(owner.borrow(), entity);
    check(countResult.status, "snapshot.sourceNodeCount");
    var result:Array<NodeId> = [];
    for (i in 0...std.Int64.toInt(countResult.out_count)) {
      var value = NativeKitScene.nkscene_snapshot_get_source_node(owner.borrow(), entity, i);
      check(value.status, "snapshot.sourceNode");
      result.push(NodeId.fromNative(value.out_node));
    }
    index.set(sourceKey, result);
    return result;
  }

  /** Returns nodes associated with one geometry resource. */
  public function nodesForGeometry(geometry:Geometry):ReadonlyArray<NodeId> {
    ensureLive();
    var index = geometryNodeIndex;
    if (index == null) {
      index = new Map();
      geometryNodeIndex = index;
    }
    var geometryKey = std.Int64.toStr(geometry.id().get_value()), cached = index.get(geometryKey);
    if (cached != null) return cached;

    var countResult = NativeKitScene.nkscene_snapshot_get_geometry_node_count(owner.borrow(), geometry.id());
    check(countResult.status, "snapshot.geometryNodeCount");
    var result:Array<NodeId> = [];
    for (i in 0...std.Int64.toInt(countResult.out_count)) {
      var value = NativeKitScene.nkscene_snapshot_get_geometry_node(owner.borrow(), geometry.id(), i);
      check(value.status, "snapshot.geometryNode");
      result.push(NodeId.fromNative(value.out_node));
    }
    index.set(geometryKey, result);
    return result;
  }

  /** Returns nodes associated with one material resource. */
  public function nodesForMaterial(material:Material):ReadonlyArray<NodeId> {
    ensureLive();
    var index = materialNodeIndex;
    if (index == null) {
      index = new Map();
      materialNodeIndex = index;
    }
    var materialKey = std.Int64.toStr(material.id().get_value()), cached = index.get(materialKey);
    if (cached != null) return cached;

    var countResult = NativeKitScene.nkscene_snapshot_get_material_node_count(owner.borrow(), material.id());
    check(countResult.status, "snapshot.materialNodeCount");
    var result:Array<NodeId> = [];
    for (i in 0...std.Int64.toInt(countResult.out_count)) {
      var value = NativeKitScene.nkscene_snapshot_get_material_node(owner.borrow(), material.id(), i);
      check(value.status, "snapshot.materialNode");
      result.push(NodeId.fromNative(value.out_node));
    }
    index.set(materialKey, result);
    return result;
  }

  public function dispose():Void {
    if (disposed) return;
    owner.close();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  function ensureLive():Void {
    if (disposed) throw "Scene snapshot has been disposed";
  }

  static function check(status:Int, operation:String):Void {
    if (status != NativeKitSceneConstants.NKS_OK) throw '$operation failed with NativeKit scene status $status';
  }

  function ensureNodeCache():Array<SceneNode> {
    var result = nodeCache;
    if (result != null) return result;

    result = [];
    var byValue:Map<String, SceneNode> = new Map(),
      byParent:Map<String, Array<NodeId>> = new Map(),
      count = nodeCount(),
      pageSize = NativeKitSceneConstants.NKS_SCENE_SNAPSHOT_NODE_PAGE_CAPACITY,
      page = new nkscene_snapshot_node_page();
    page.set_struct_size(nkscene_snapshot_node_page.byteSize());
    var offset = 0;
    while (offset < count) {
      var pageResult = NativeKitScene.nkscene_snapshot_get_node_page(owner.borrow(), offset, page);
      check(pageResult.status, "snapshot.nodePage");
      var pageCount = page.get_count();
      if (pageCount <= 0 || pageCount > pageSize
        || pageCount > count - offset) throw "SceneSnapshot node page returned an invalid count";
      for (index in 0...pageCount) {
        var info = new SceneNode(page.get_nodes(index));
        result.push(info);
        byValue.set(key(info.node()), info);
        var parent = info.parent();
        if (parent != null) {
          var children = byParent.get(key(parent));
          if (children == null) {
            children = [];
            byParent.set(key(parent), children);
          }
          children.push(info.node());
        }
      }
      offset += pageCount;
    }
    nodeCache = result;
    nodeIndex = byValue;
    childrenIndex = byParent;
    return result;
  }

  static function key(node:NodeId):String return std.Int64.toStr(node.stableValue());
}
