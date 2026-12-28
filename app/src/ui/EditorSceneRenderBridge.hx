package app.ui;

import app.core.editor.ObjectKindRegistry;
import app.editor.viewport.ScenePresentation;
import app.model.SceneObjectMutations;
import app.ui.EditorScene.EditorSceneObject;
import cadkit.ui.CadSketchPicking;
import humankit.sim.WorkerVisual;
import humankit.ui.HumanWorkerKind.WorkerVisualStore;
import machinekit.ui.ExtrusionPlacement.ExtrusionPoseUpdate;
import materia.project.Appearance;
import materia.project.Appearance.Appearances;
import materia.project.CanonicalJson;
import nativekit.scene.ChangeSet;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.ImageData;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import nativekit.scene.SceneNode;
import nativekit.scene.SpatialIndex;
import nativekit.scene.TextureData;
import nativekit.scene.Transform;
import projectkit.scene.SceneObjectData;
import simkit.ui.LiveControls;
import spatialkit.Transform3;
import std.collections.ReadonlyMap;
import std.json.JsonObject;
import std.json.JsonValue;

/** Material inputs for resolving an object's base finish or printed-pattern texture. */
typedef RecordMaterialSpec = {
  var red:Float;
  var green:Float;
  var blue:Float;
  var appearance:Null<Appearance>;
  var kind:String;
  var meshSnapshot:Null<String>;
}

/**
 * SceneKit resource lifecycle, geometry sharing, material/texture resolution, transforms,
 * and render-change publication backing `EditorScene`.
 */
internal class EditorSceneRenderBridge {
  public static function initialize(owner:EditorScene, data:Null<Array<SceneObjectData>>):Void {
    try {
      if (data == null) {
        SceneObjectMutations.addObject(owner, SceneObjectData {
          id = "box",
          label = "Blue box",
          type = "rectangle",
          x = -1.5,
          y = 0.0,
          z = 0.0,
          width = 1.6,
          height = 1.2,
          depth = 0.1,
          red = 0.22,
          green = 0.52,
          blue = 0.85,
          visible = true,
          collisionEnabled = true,
          dynamicBody = false,
          mass = 1.0
        });
        SceneObjectMutations.addObject(owner, SceneObjectData {
          id = "tower",
          label = "Orange tower",
          type = "rectangle",
          x = 1.1,
          y = 0.0,
          z = 0.1,
          width = 1.2,
          height = 1.8,
          depth = 0.2,
          red = 0.92,
          green = 0.48,
          blue = 0.22,
          visible = true,
          collisionEnabled = true,
          dynamicBody = false,
          mass = 1.0
        });
      } else {
        SceneObjectMutations.addObjects(owner, data);
        owner.syncWorkerVisuals();
        owner.selection.selectedId = data.length == 0 ? "scene" : data[0].id;
        var savedDraft:Null<SceneObjectData> = null;
        for (item in data) {
          if (item.sketchDraft != null) {
            if (savedDraft != null) throw "scene contains more than one active sketch draft";
            savedDraft = item;
          }
        }
        if (savedDraft != null) CadSketchPicking.restoreSketchDraft(owner, savedDraft);
      }
      var phaseStarted = profileLoadStart(owner);
      owner.scene.setMaterialData(owner.presentation.translucentViewMaterial,
        MaterialData.opaque(0.6, 0.68, 0.75).setOpacity(0.15).setOpaque(false).setRoughness(0.6));
      owner.scene.setMaterialData(owner.presentation.selectionMaterial,
        MaterialData.opaque(1.0, 0.88, 0.35).setRoughness(0.7));
      owner.scene.setMaterialData(owner.presentation.hoverMaterial,
        MaterialData.opaque(0.45, 0.78, 1.0).setRoughness(0.55));
      owner.scene.setMaterialData(owner.presentation.collidingMaterial, MaterialData.opaque(0.92, 0.22, 0.2));
      owner.scene.setMaterialData(owner.presentation.nearMaterial, MaterialData.opaque(1.0, 0.66, 0.18));
      profileLoadEnd(owner, "finalMaterial", phaseStarted);
      phaseStarted = profileLoadStart(owner);
      final nextSnapshot = owner.scene.snapshot();
      profileLoadEnd(owner, "snapshot", phaseStarted);
      phaseStarted = profileLoadStart(owner);
      var nextSpatial:SpatialIndex;
      try nextSpatial = SpatialIndex.create(nextSnapshot) catch (error:Exception) {
        nextSnapshot.dispose();
        throw error;
      }
      final previousSpatial = owner.presentation.spatial;
      final previousSnapshot = owner.presentation.snapshot;
      owner.presentation.snapshot = nextSnapshot;
      owner.presentation.spatial = nextSpatial;
      previousSpatial.dispose();
      previousSnapshot.dispose();
      profileLoadEnd(owner, "spatialIndex", phaseStarted);
      if (owner.extrusionPlacement.refresh()) publish(owner);
    } catch (error:Exception) {
      owner.extensions.dispose();
      for (session in owner.cadSessions) session.close();
      owner.cadSessions = Map();
      owner.presentation.spatial.dispose();
      owner.presentation.snapshot.dispose();
      owner.bridge.dispose();
      throw error;
    }
  }

  public static function dispose(owner:EditorScene):Void {
    if (owner.disposed) return;
    owner.disposed = true;
    owner.extensions.dispose();
    owner.cadDisplayGeometry.clear();
    owner.histories.clear();
    owner.insertionPreview.dispose(owner);
    owner.presentation.disposeCadOverlays(owner);
    for (geometry in owner.ownedRuntimeGeometry) geometry.dispose();
    owner.ownedRuntimeGeometry.clear();
    for (parts in owner.runtimeParts) {
      for (geometry in parts.geometries) geometry.dispose();
    }
    owner.runtimeParts.clear();
    final changes = owner.presentation.pendingRenderChanges;
    changes?.dispose();
    owner.presentation.pendingRenderChanges = null;
    CadSketchPicking.closeCadSketch(owner);
    final face = owner.selection.selectedCadFace;
    if (face != null) {
      face.close();
      owner.selection.selectedCadFace = null;
    }
    for (session in owner.cadSessions) session.close();
    owner.cadSessions = Map();
    owner.presentation.spatial.dispose();
    owner.presentation.snapshot.dispose();
    owner.bridge.dispose();
  }

  public static function profileLoadStart(owner:EditorScene):Float {
    return owner.loadProfilePhases == null ? -1.0 : std.time.Clock.unixTime();
  }

  public static function profileLoadEnd(owner:EditorScene, phase:String, started:Float):Void {
    final phases = owner.loadProfilePhases;
    if (started < 0.0 || phases == null) return;
    final previous = phases.get(phase) ?? 0.0;
    phases.set(phase, previous + std.time.Clock.unixTime() - started);
  }

  public static function loadProfileSummary(phases:Null<Map<String, Float>>):JsonValue {
    if (phases == null) return JsonValue.Object(JsonObject.of([]));
    return CanonicalJson.toJsonValue({
      geometryDataSeconds: phases.get("geometryData"),
      geometryBatchCreatePublishSeconds: phases.get("geometryBatchCreatePublish"),
      materialBatchCreatePublishSeconds: phases.get("materialBatchCreatePublish"),
      transactionPrepareSeconds: phases.get("transactionPrepare"),
      transactionCommitSeconds: phases.get("transactionCommit"),
      applicationBookkeepingSeconds: phases.get("applicationBookkeeping"),
      finalMaterialSeconds: phases.get("finalMaterial"),
      snapshotSeconds: phases.get("snapshot"),
      spatialIndexSeconds: phases.get("spatialIndex")
    });
  }

  /**
   * A record's material: its colour and finish, or, for a part that carries printed patterns, its printed texture
   * on a white base, since the texture holds the print's own black and white.
   */
  public static function recordMaterial(owner:EditorScene, spec:RecordMaterialSpec):MaterialData {
    final material = ScenePresentation.materialFor(spec.red, spec.green, spec.blue, spec.appearance, spec.kind);
    final meshSnapshot = spec.meshSnapshot;
    final printed = meshSnapshot == null ? null : owner.generatedTextures.get(meshSnapshot);
    if (meshSnapshot == null || printed == null) return material;
    var texture = owner.sceneTextures.get(meshSnapshot);
    if (texture == null) {
      final image = owner.scene.createImage();
      owner.scene.setImageData(image,
        ImageData(printed.width, printed.height, NativeKitScene.NksceneImageFormat.R8).setPixels(printed.pixels));
      texture = owner.scene.createTexture();
      owner.scene.setTextureData(texture, TextureData(image));
      owner.sceneTextures.set(meshSnapshot, texture);
    }
    return MaterialData.opaque(1.0, 1.0, 1.0).setRoughness(0.8).setBaseColorTexture(texture);
  }

  public static function previewGeometry(owner:EditorScene, snapshot:String):GeometryData {
    final generated = owner.generatedGeometry.get(snapshot);
    if (generated != null) return generated;
    if (snapshot.startsWith("materia.artifact-part/1:"))
      throw "Generated preview geometry is missing from its project source";
    throw "This scene stores CAD preview geometry in a format that is no longer supported";
  }

  public static function sharedPreviewGeometry(snapshot:Null<String>,
      entries:Map<String, EditorSceneRuntimeObject>,
      first:Array<EditorSceneObject>,
      second:Array<EditorSceneObject>,
      ?excludeId:String):Null<Geometry> {
    if (snapshot == null) return null;
    for (candidate in first.concat(second)) {
      if (candidate.id == excludeId || !ObjectKindRegistry.require(candidate.kind).hasGeneratedGeometry()
        || candidate.meshSnapshot != snapshot) {
        continue;
      }
      final runtime = entries.get(candidate.id);
      if (runtime != null && !runtime.geometry.isDisposed()) return runtime.geometry;
    }
    return null;
  }

  /**
   * What identifies the mesh of a plain box, to the micrometre; null for kinds whose mesh is not only their size.
   * Each mesh takes several of the limited number of GPU buffers, so a building's many equal panels share one.
   */
  public static function boxKey(kind:String, width:Float, height:Float, depth:Float):Null<String> {
    if (!ObjectKindRegistry.require(kind).isPrimitive()) return null;
    return [for (size in [width, height, depth]) Math.round(size * 1.0e6)].join("/");
  }

  /** The meshes of the boxes in the scene by `boxKey`, without those showing runtime geometry instead. */
  public static function sharedBoxGeometry(owner:EditorScene):Map<String, Geometry> {
    final result:Map<String, Geometry> = Map();
    for (item in owner.objects) {
      final key = boxKey(item.kind, item.width, item.height, item.depth);
      if (key == null || owner.ownedRuntimeGeometry.exists(item.id)) continue;
      final runtime = owner.bridge.runtime(item.id);
      if (runtime != null && !runtime.geometry.isDisposed()) result.set(key, runtime.geometry);
    }
    return result;
  }

  public static function geometryKey(geometry:Geometry):String return std.Int64.toStr(geometry.id().get_value());

  /** The `geometryKey`s of what objects show, or get back when their runtime geometry is cleared. */
  public static function geometriesInUse(owner:EditorScene):Map<String, Bool> {
    final result:Map<String, Bool> = Map();
    for (runtime in owner.bridge.entries()) {
      if (!runtime.geometry.isDisposed()) {
        result.set(geometryKey(runtime.geometry), true);
      }
    }
    for (original in owner.runtimeOriginalGeometry) {
      if (!original.isDisposed()) result.set(geometryKey(original), true);
    }
    return result;
  }

  /** Disposes `geometry` unless an object still needs it: boxes of one size and generated parts share theirs. */
  public static function releaseGeometry(owner:EditorScene, geometry:Geometry):Void {
    if (!geometry.isDisposed() && !geometriesInUse(owner).exists(geometryKey(geometry))) geometry.dispose();
  }

  public static function setWorkerVisualsVisible(owner:EditorScene, visible:Bool):Void {
    final store = owner.extensions.get(WorkerVisualStore.SCENE_KEY);
    if (store == null || !store.visuals.iterator().hasNext()) return;
    final transaction = owner.scene.beginTransaction();
    defer transaction.dispose();
    for (visual in store.visuals) transaction.setVisibility(visual.character.root, visible);
    transaction.commit();
    owner.publishRuntimeNodes([]);
  }

  /** Keeps each worker's idle mesh attached to its authored scene node. */
  public static function syncWorkerVisuals(owner:EditorScene):Void {
    final entries:Array<{id:String, asset:String}> = [];
    for (item in owner.objects) {
      final worker = item.worker;
      if (item.kind == "human-worker" && worker != null) entries.push({id: item.id, asset: worker.asset});
    }
    final existingStore = owner.extensions.get(WorkerVisualStore.SCENE_KEY);
    if (entries.length == 0 && existingStore == null) return;
    final store = existingStore ?? owner.extensions.getOrCreate(WorkerVisualStore.SCENE_KEY,
      () -> WorkerVisualStore(visual -> visual.dispose(owner.scene, false)));
    store.sync(entries, (id, visual) -> {
      for (node in visual.nodes()) owner.bridge.mapNode(node, id);
    }, (visual, keepProxy) -> {
      for (node in visual.nodes()) owner.bridge.unmapNode(node);
      visual.dispose(owner.scene, keepProxy);
    }, (id, asset) -> WorkerVisual(owner.scene, owner.runtimeFor(id).node, asset));
  }

  public static function boxGeometry(width:Float, height:Float, depth:Float):GeometryData {
    return GeometryData.box(width, height, depth);
  }

  public static function applyExtrusionPoses(owner:EditorScene, updates:Array<ExtrusionPoseUpdate>):Void {
    final transaction = owner.scene.beginTransaction();
    try {
      for (update in updates) {
        transaction.setTransform(runtimeFor(owner, update.id).node,
          objectTransform(update.x, update.y, update.z, update.rotation));
      }
      owner.presentation.queueRenderChanges(transaction.commitWithChanges());
    } catch (failure:Exception) {
      transaction.dispose();
      throw failure;
    }
    for (update in updates) {
      final item = owner.requiredObject(update.id);
      item.x = update.x;
      item.y = update.y;
      item.z = update.z;
      item.rotation = update.rotation;
    }
  }

  public static function runtimeFor(owner:EditorScene, id:String):EditorSceneRuntimeObject {
    final value = owner.bridge.runtime(id);
    if (value == null) throw "Missing runtime scene node: " + id;
    return value;
  }

  public static function info(owner:EditorScene, id:String):SceneNode {
    owner.presentation.refreshIfStale(owner);
    final item = owner.object(id);
    if (item == null) throw "Unknown scene object: " + id;
    final value = owner.presentation.snapshot.findNode(runtimeFor(owner, id).node);
    if (value == null) throw "Missing scene node: " + id;
    return value;
  }

  public static function advanceLiveDisplays(owner:EditorScene, controls:LiveControls):Bool {
    final now = std.time.Clock.unixTime();
    if (owner.liveDisplayClock < 0) owner.liveDisplayClock = now;
    return owner.presentation.advanceLiveDisplays(owner, ((now - owner.liveDisplayClock) * 1000).toInt(), controls);
  }

  public static function publish(owner:EditorScene,
      ?updatedNodes:Array<NodeId>,
      physicsChanged:Bool = true,
      ?changes:ChangeSet,
      poseOnly:Bool = false):Void {
    if (!poseOnly) owner.markContentChanged();
    if (changes == null) owner.presentation.requireRenderRefresh();
    else owner.presentation.queueRenderChanges(changes);
    if (owner.extrusionPlacement.refresh()) updatedNodes = null;
    owner.bumpRevision();
    owner.markVisualChanged();
    if (physicsChanged) owner.bumpEnvironmentRevision();
    owner.presentation.rebuild(owner, updatedNodes);
  }

  public static function setRuntimeNodeSource(owner:EditorScene, node:NodeId, source:Null<String>):Void {
    final key = SceneBridge.nodeKey(node);
    if (source == null) {
      owner.bridge.unmapNode(node);
      owner.runtimeSources.remove(key);
    } else {
      runtimeFor(owner, source);
      owner.bridge.mapNode(node, source);
      owner.runtimeSources.set(key, {node: node, source: source});
    }
  }

  public static function runtimeNodesForSource(owner:EditorScene, source:String):Array<NodeId> {
    return [for (entry in owner.runtimeSources) if (entry.source == source) entry.node];
  }

  public static function publishRuntimeNodes(owner:EditorScene, nodes:Array<NodeId>, ?changes:ChangeSet):Void {
    if (changes == null) owner.presentation.requireRenderRefresh();
    else owner.presentation.queueRenderChanges(changes);
    owner.markVisualChanged();
    owner.presentation.rebuild(owner, nodes);
  }

  public static function diagnosticState(owner:EditorScene):JsonValue {
    return CanonicalJson.toJsonValue({
      objects: [for (item in owner.objects) {
        id: item.id, label: item.label, x: item.x, y: item.y, visible: item.visible
      }],
      selectedId: owner.selectedId,
      revision: owner.revision,
      canUndo: owner.document.canUndo,
      canRedo: owner.document.canRedo,
      dirty: owner.document.isDirty || owner.hasUnsavedSketchDraftChanges()
    });
  }

  public static function poseTransform(position:Array<Float>, rotation:Array<Float>, ?target:Transform):Transform {
    if (position == null || position.length != 3 || rotation == null || rotation.length != 4) {
      throw "Invalid presentation pose";
    }
    final rigid = Transform3.fromArrays(position, rotation);
    return target?.setRigidTransform(rigid) ?? Transform.fromRigidTransform(rigid);
  }

  public static function objectTransform(x:Float, y:Float, z:Float, rotation:Null<Array<Float>>):Transform {
    return rotation == null ? Transform.identity().translated(x, y, z) : poseTransform([x, y, z], rotation);
  }

  public static function sameRotation(left:Null<Array<Float>>, right:Null<Array<Float>>):Bool {
    if (left == null || right == null) return left == right;
    if (left.length != 4 || right.length != 4) return false;
    for (index in 0...4) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  public static function sameFinish(left:Null<Appearance>, right:Null<Appearance>):Bool {
    return Appearances.same(left, right);
  }

  public static inline function finiteCoordinate(value:Float):Bool {
    return value.isFinite() && Math.abs(value) <= 1000000;
  }

  public static inline function validDimension(value:Float):Bool {
    return value.isFinite() && value >= 0.000001 && value <= 1000000.0;
  }

  public static inline function validColour(value:Float):Bool {
    return value.isFinite() && value >= 0.0 && value <= 1.0;
  }

  public static function encodeColour(red:Float, green:Float, blue:Float):String {
    return ("#" + std.text.Format.hex(Math.round(red * 255), 2)
      + std.text.Format.hex(Math.round(green * 255), 2)
      + std.text.Format.hex(Math.round(blue * 255), 2)).toUpperCase();
  }

  public static function decodeColour(value:String):Null<Array<Float>> {
    if (value == null || !value.startsWith("#")) return null;
    final bytes = value.utf8Bytes();
    if (bytes.length != 7) return null;
    final channels:Array<Float> = [];
    for (offset in [1, 3, 5]) {
      for (index in 0...2) {
        final code = bytes.get(offset + index);
        if (!((code >= 48 && code <= 57) || (code >= 65 && code <= 70) || (code >= 97 && code <= 102))) return null;
      }
      final pair = value.slice(bytes.textIndex(offset), bytes.textIndex(offset + 2));
      final parsed:Null<Int> = switch Int.parse(pair, 16) {
        case Ok(v): v;
        case Err(_): null;
      };
      if (parsed == null) return null;
      channels.push(parsed / 255.0);
    }
    return channels;
  }
}

/** Runtime-only resources associated with one document object. */
class SceneBridge implements std.Disposable {
  public final scene:Scene;
  var objects:Map<String, EditorSceneRuntimeObject> = Map();
  var nodeEntries:Map<String, String> = Map();

  public function new() scene = Scene.create();

  public function mapNode(node:NodeId, id:String):Void nodeEntries.set(nodeKey(node), id);
  public function unmapNode(node:NodeId):Void nodeEntries.remove(nodeKey(node));

  public function attach(id:String, node:NodeId, geometry:Geometry, material:Material):Void {
    objects.set(id, EditorSceneRuntimeObject(node, geometry, material));
    nodeEntries.set(nodeKey(node), id);
  }

  public function runtime(id:String):Null<EditorSceneRuntimeObject> return objects.get(id);

  public function idForNode(node:NodeId):Null<String> return nodeEntries.get(nodeKey(node));

  public static function nodeKey(node:NodeId):String return std.Int64.toStr(node.stableValue());

  /** What each object shows, by object id. An edit works on a `copy()` of it, which `replaceEntries` puts in its place. */
  public function entries():ReadonlyMap<String, EditorSceneRuntimeObject> return objects;

  /** The object each node belongs to, by `nodeKey`. */
  public function nodeIndex():ReadonlyMap<String, String> return nodeEntries;

  public function replaceEntries(entries:Map<String, EditorSceneRuntimeObject>, nodes:Map<String, String>):Void {
    objects = entries;
    nodeEntries = nodes;
  }

  public function detach(id:String):Void {
    final value = objects.get(id);
    if (value != null) nodeEntries.remove(nodeKey(value.node));
    objects.remove(id);
  }

  public function dispose():Void scene.dispose();
}

/** The child nodes showing an object's runtime geometry in parts, by part index. */
class RuntimeGeometryParts {
  public final count:Int;
  public final nodes:Map<Int, NodeId> = Map();
  public final geometries:Map<Int, Geometry> = Map();
  public final transforms:Map<Int, Array<Float>> = Map();

  public function new(count:Int) this.count = count;

  /** Unmaps the part nodes, which are destroyed or going, and disposes their geometry. */
  public function release(bridge:SceneBridge):Void {
    for (node in nodes) bridge.unmapNode(node);
    for (geometry in geometries) geometry.dispose();
  }
}

class EditorSceneRuntimeObject {
  public function new(public final node:NodeId, public final geometry:Geometry, public final material:Material) {}
}
