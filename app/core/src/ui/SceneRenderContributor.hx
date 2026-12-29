package app.core.ui;

import app.core.ui.SceneSurface;
import materia.project.LiveDisplay.LiveInputs;
import materia.project.LiveDisplay.LiveJog;
import materia.project.scene.SceneObjectData;
import materia.scene.ChangeSet;
import materia.scene.Geometry;
import materia.scene.GeometryData;
import materia.scene.NodeId;
import materia.scene.Scene;
import materia.scene.SceneView;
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
  final ?extensions:Map<String, String>;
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

  // Detail overlays: display-only nodes a contributor draws over objects, such as threads and source faces.

  /** Builds the overlays of this frame; `details` is whether surface details are shown. */
  public function prepareFrame(_host:SceneRenderHost, _details:Bool):Void {}

  /** Builds surface details ahead of the first frame. */
  public function prepareDetails(_host:SceneRenderHost):Void {}

  public function hasLiveDisplays():Bool return false;

  /** Redraws live displays; true when a picture changed. */
  public function advanceLiveDisplays(_host:SceneRenderHost, _nowMs:Int, _controls:LiveInputs):Bool return false;

  public function takeLiveDisplayNotices():Array<String> return [];

  public function takeLiveJogs():Array<LiveJog> return [];

  /** Overlay nodes drawn with the selection material in this frame. */
  public function selectionOverlayNodes(_host:SceneRenderHost, _details:Bool):Array<NodeId> return [];

  /** Sets the visibility and materials of overlays in `view`, after the selection is applied. */
  public function configureView(_host:SceneRenderHost, _view:SceneView, _details:Bool):Void {}

  /** The overlay that draws face `face` of object `id` and so takes its hover highlight, or null. */
  public function faceDetailNode(_id:String, _face:Int):Null<NodeId> return null;

  /** Shows detail overlays in `view`, after the hover highlight is applied. */
  public function presentDetails(_host:SceneRenderHost, _view:SceneView, _details:Bool):Void {}

  /** Overlay nodes that follow the pose of object `id`. */
  public function overlayNodesFor(_id:String):Array<NodeId> return [];

  /** The object a picked overlay node highlights, or null when `node` is no overlay of this contributor. */
  public function overlayObjectFor(_node:NodeId):Null<String> return null;

  /** The face a picked overlay node highlights, or -1. */
  public function overlayFaceFor(_node:NodeId):Int return -1;

  /** Releases the detail overlays of an object that reconciliation retired. */
  public function releaseDetails(_host:SceneRenderHost, _id:String):Void {}

  /** Releases contributor-managed resources tied to `host` when the scene disposes. */
  public function dispose(_host:SceneRenderHost):Void {}
}

/**
 * Non-observable registry of `SceneRenderContributor`s attached to a scene.
 */
class SceneRenderContributors {
  final contributors:Array<SceneRenderContributor> = [];

  public function new(?initial:ReadonlyArray<SceneRenderContributor>) {
    if (initial != null) {
      for (contributor in initial) contributors.push(contributor);
    }
  }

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

  public function prepareFrame(host:SceneRenderHost, details:Bool):Void {
    for (contributor in contributors) contributor.prepareFrame(host, details);
  }

  public function prepareDetails(host:SceneRenderHost):Void {
    for (contributor in contributors) contributor.prepareDetails(host);
  }

  public function hasLiveDisplays():Bool return contributors.any(contributor -> contributor.hasLiveDisplays());

  public function advanceLiveDisplays(host:SceneRenderHost, nowMs:Int, controls:LiveInputs):Bool {
    var changed = false;
    for (contributor in contributors) {
      if (contributor.advanceLiveDisplays(host, nowMs, controls)) changed = true;
    }
    return changed;
  }

  public function takeLiveDisplayNotices():Array<String> {
    final result:Array<String> = [];
    for (contributor in contributors) {
      for (notice in contributor.takeLiveDisplayNotices()) result.push(notice);
    }
    return result;
  }

  public function takeLiveJogs():Array<LiveJog> {
    final result:Array<LiveJog> = [];
    for (contributor in contributors) {
      for (jog in contributor.takeLiveJogs()) result.push(jog);
    }
    return result;
  }

  public function selectionOverlayNodes(host:SceneRenderHost, details:Bool):Array<NodeId> {
    final result:Array<NodeId> = [];
    for (contributor in contributors) {
      for (node in contributor.selectionOverlayNodes(host, details)) result.push(node);
    }
    return result;
  }

  public function configureView(host:SceneRenderHost, view:SceneView, details:Bool):Void {
    for (contributor in contributors) contributor.configureView(host, view, details);
  }

  public function faceDetailNode(id:String, face:Int):Null<NodeId> {
    for (contributor in contributors) {
      final node = contributor.faceDetailNode(id, face);
      if (node != null) return node;
    }
    return null;
  }

  public function presentDetails(host:SceneRenderHost, view:SceneView, details:Bool):Void {
    for (contributor in contributors) contributor.presentDetails(host, view, details);
  }

  public function overlayNodesFor(id:String):Array<NodeId> {
    final result:Array<NodeId> = [];
    for (contributor in contributors) {
      for (node in contributor.overlayNodesFor(id)) result.push(node);
    }
    return result;
  }

  public function overlayObjectFor(node:NodeId):Null<String> {
    for (contributor in contributors) {
      final id = contributor.overlayObjectFor(node);
      if (id != null) return id;
    }
    return null;
  }

  public function overlayFaceFor(node:NodeId):Int {
    for (contributor in contributors) {
      final face = contributor.overlayFaceFor(node);
      if (face >= 0) return face;
    }
    return -1;
  }

  public function releaseDetails(host:SceneRenderHost, id:String):Void {
    for (contributor in contributors) contributor.releaseDetails(host, id);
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
