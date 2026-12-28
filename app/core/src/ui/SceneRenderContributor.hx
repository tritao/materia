package app.core.ui;

import app.core.ui.SceneSurface;
import nativekit.scene.ChangeSet;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import projectkit.scene.SceneObjectData;
import std.collections.ReadonlyArray;

/** Pose update applied atomically to a scene object and its native node. */
typedef SceneObjectPoseUpdate = {
  final id:String;
  final x:Float;
  final y:Float;
  final z:Float;
  final rotation:Array<Float>;
}

/** Authored dimensions and identity passed when resolving custom object geometry. */
typedef SceneGeometrySpec = {
  final id:String;
  final kind:String;
  final width:Float;
  final height:Float;
  final depth:Float;
}

/**
 * Narrow render-bridge surface exposed by `EditorScene` to domain `SceneRenderContributor`s
 * without coupling `app-core` to upper-layer kits.
 */
interface SceneRenderHost extends SceneSurface {
  @:borrowed public function nativeScene():Scene;
  public function objectNode(id:String):Null<NodeId>;
  public function setObjectGeometryData(id:String, data:GeometryData):Void;
  public function mapRuntimeNode(node:NodeId, objectId:String):Void;
  public function unmapRuntimeNode(node:NodeId):Void;
  public function publishRender(updatedNodes:Null<Array<NodeId>>, physicsChanged:Bool = false):Void;
  public function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:ChangeSet):Void;
  public function applyObjectPoses(updates:Array<SceneObjectPoseUpdate>):Void;
}

/**
 * Domain-contributed render and visual synchronization hooks plugged into `EditorScene`.
 * Contributors are registered outside reactive tracking scopes (at startup or scene construction).
 */
interface SceneRenderContributor {
  public function id():String;

  /** Called once after initial scene records are loaded into the native scene. */
  public function onInitialDataLoaded(_host:SceneRenderHost, _data:Array<SceneObjectData>):Void {}

  /**
   * Supplies custom initial/fallback geometry for an authored object kind (such as simulated stock).
   * Return `null` to defer to the default primitive box geometry.
   */
  public function prepareGeometry(_host:SceneRenderHost, _spec:SceneGeometrySpec):Null<GeometryData> return null;

  /** Called right before `data` is assigned to a native geometry resource (single or batch). */
  public function prepareGeometryData(_host:SceneRenderHost, _data:GeometryData):Void {}

  /** Called right after `data` has been assigned to native `geometry`. */
  public function onGeometryDataAssigned(_host:SceneRenderHost, _geometry:Geometry, _data:GeometryData):Void {}

  /** Synchronizes contributor-owned runtime visuals and prunes stale per-scene caches. */
  public function syncRender(_host:SceneRenderHost):Void {}

  /**
   * Runs right before scene publication commits a new snapshot (such as solving follower poses).
   * Return `true` when transforms changed and full spatial bounds should be refreshed.
   */
  public function beforePublish(_host:SceneRenderHost):Bool return false;

  /** Extra child nodes owned beneath object `id` that must be destroyed with `id` during reconciliation. */
  public function childNodesFor(_host:SceneRenderHost, _id:String):Array<NodeId> return [];

  /** Optional replacement highlight/hover node list for object `id` (e.g. a skinned character mesh). */
  public function highlightNodesFor(_host:SceneRenderHost, _id:String):Null<Array<NodeId>> return null;

  /** Toggles visibility of idle runtime visuals (e.g. hiding idle workers while a simulation plays). */
  public function setRuntimeVisualsVisible(_host:SceneRenderHost, _visible:Bool):Void {}

  /** Handles domain-specific subelement picking on object `id`. */
  public function onObjectPicked(_host:SceneRenderHost, _id:String, _subelement:Int):Void {}

  /** Whether object `id` suppresses generic CAD/preview picked-face reporting. */
  public function suppressesPickedFace(_host:SceneRenderHost, _id:String):Bool return false;

  /** Called when an object is removed from the scene during reconciliation. */
  public function onObjectRemoved(_host:SceneRenderHost, _id:String):Void {}

  /** Called when reconciliation clears all objects from the scene. */
  public function onSceneCleared(_host:SceneRenderHost):Void {}

  /** Releases contributor-managed resources tied to `host` when the scene disposes. */
  public function dispose(_host:SceneRenderHost):Void {}
}

/**
 * Non-observable registry of `SceneRenderContributor`s attached to a scene, plus process-wide
 * default contributors installed by the composition root at startup.
 */
class SceneRenderContributors {
  @:processWide("default scene render contributors registered at startup on the editor's thread")
  static var defaultContributors:Array<SceneRenderContributor> = [];

  final contributors:Array<SceneRenderContributor> = [];

  public function new(?initial:ReadonlyArray<SceneRenderContributor>) {
    if (initial != null) {
      for (contributor in initial) contributors.push(contributor);
    }
  }

  /** Register a default contributor attached to every subsequently constructed scene (idempotent by id). */
  public static function registerDefault(contributor:SceneRenderContributor):Void {
    final id = contributor.id();
    if (id == "") throw Exception("Scene render contributor id must be non-empty");
    if (defaultContributors.exists(existing -> existing.id() == id)) return;
    defaultContributors = defaultContributors.concat([contributor]);
  }

  /** Unregister a default contributor by id; returns true if removed. */
  public static function unregisterDefault(id:String):Bool {
    if (!defaultContributors.exists(existing -> existing.id() == id)) return false;
    defaultContributors = [for (existing in defaultContributors) if (existing.id() != id) existing];
    return true;
  }

  /** Default contributors currently registered process-wide. */
  public static function defaults():ReadonlyArray<SceneRenderContributor> return defaultContributors;

  /** Create a new per-scene registry seeded with the current process-wide defaults. */
  public static function createWithDefaults():SceneRenderContributors
    return SceneRenderContributors(defaultContributors);

  /** Register a contributor on this scene; rejects empty or duplicate ids. */
  public function register(contributor:SceneRenderContributor):Void {
    final id = contributor.id();
    if (id == "") throw Exception("Scene render contributor id must be non-empty");
    if (contributors.exists(existing -> existing.id() == id))
      throw Exception('Duplicate scene render contributor "$id"');
    contributors.push(contributor);
  }

  /** Remove a contributor by id; returns true if found and removed. */
  public function unregister(id:String):Bool {
    for (index in 0...contributors.length) {
      if (contributors[index].id() == id) {
        contributors.splice(index, 1);
        return true;
      }
    }
    return false;
  }

  public function find(id:String):Null<SceneRenderContributor> {
    for (contributor in contributors) {
      if (contributor.id() == id) return contributor;
    }
    return null;
  }

  public function all():ReadonlyArray<SceneRenderContributor> return contributors;

  public function notifyInitialDataLoaded(host:SceneRenderHost, data:Array<SceneObjectData>):Void {
    for (contributor in contributors) contributor.onInitialDataLoaded(host, data);
  }

  public function prepareGeometry(host:SceneRenderHost, spec:SceneGeometrySpec):Null<GeometryData> {
    for (contributor in contributors) {
      final geometry = contributor.prepareGeometry(host, spec);
      if (geometry != null) return geometry;
    }
    return null;
  }

  public function prepareGeometryData(host:SceneRenderHost, data:GeometryData):Void {
    for (contributor in contributors) contributor.prepareGeometryData(host, data);
  }

  public function notifyGeometryDataAssigned(host:SceneRenderHost, geometry:Geometry, data:GeometryData):Void {
    for (contributor in contributors) contributor.onGeometryDataAssigned(host, geometry, data);
  }

  public function syncAll(host:SceneRenderHost):Void {
    for (contributor in contributors) contributor.syncRender(host);
  }

  public function runBeforePublish(host:SceneRenderHost):Bool {
    var changed = false;
    for (contributor in contributors) {
      if (contributor.beforePublish(host)) changed = true;
    }
    return changed;
  }

  public function childNodesFor(host:SceneRenderHost, id:String):Array<NodeId> {
    final result:Array<NodeId> = [];
    for (contributor in contributors) {
      for (node in contributor.childNodesFor(host, id)) result.push(node);
    }
    return result;
  }

  public function highlightNodesFor(host:SceneRenderHost, id:String):Null<Array<NodeId>> {
    for (contributor in contributors) {
      final nodes = contributor.highlightNodesFor(host, id);
      if (nodes != null) return nodes;
    }
    return null;
  }

  public function setRuntimeVisualsVisible(host:SceneRenderHost, visible:Bool):Void {
    for (contributor in contributors) contributor.setRuntimeVisualsVisible(host, visible);
  }

  public function notifyObjectPicked(host:SceneRenderHost, id:String, subelement:Int):Void {
    for (contributor in contributors) contributor.onObjectPicked(host, id, subelement);
  }

  public function suppressesPickedFace(host:SceneRenderHost, id:String):Bool {
    for (contributor in contributors) {
      if (contributor.suppressesPickedFace(host, id)) return true;
    }
    return false;
  }

  public function notifyObjectRemoved(host:SceneRenderHost, id:String):Void {
    for (contributor in contributors) contributor.onObjectRemoved(host, id);
  }

  public function notifySceneCleared(host:SceneRenderHost):Void {
    for (contributor in contributors) contributor.onSceneCleared(host);
  }

  public function disposeAll(host:SceneRenderHost):Void {
    var index = contributors.length - 1;
    while (index >= 0) {
      contributors[index].dispose(host);
      index--;
    }
    contributors.truncate(0);
  }
}
