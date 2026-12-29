package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import materia.cad.ui.CosmeticThreadPresentation.CosmeticThreadHost;
import materia.cad.ui.SourceFacePresentation.SourceFaceHost;
import app.core.editor.ObjectKindRegistry;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneRenderContributors;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.scene.CadEdgeMode;
import materia.cad.scene.CadEdgeModes;
import materia.cad.scene.CadGeometryData;
import materia.cad.scene.CadSessionModel;
import materia.cad.scene.SketchDraftCodec;
import materia.cad.ui.CadSketchPicking.CadSketchPickingSurface;
import materia.scene.Geometry;
import materia.scene.GeometryData;
import materia.scene.NodeId;
import materia.scene.SceneView;
import materia.project.LiveDisplay.LiveInputs;
import materia.project.LiveDisplay.LiveJog;
import materia.project.scene.SceneObjectData;
import std.Disposable;
import std.Observable;

/** Tracked native geometry handle paired with its CAD display-edge geometry data. */
typedef CadDisplayGeometryEntry = {
  final geometry:Geometry;
  final data:CadGeometryData;
}

/** Re-export alias so upper layers referencing `EditorScene.cadModelFor` avoid a direct `materia.cad.scene` dep. */
typedef CadSessionModelRef = CadSessionModel;

/**
 * Per-scene CAD display state stored on `scene.extensions`, tracking the active edge mode
 * and every live native geometry handle backed by `CadGeometryData`.
 */
class CadSceneState implements Observable implements Disposable {
  public static final SCENE_KEY = ExtensionKey<CadSceneState>("materia.cad.scene-display",
    raw -> raw as? CadSceneState);

  public var edgeMode:CadEdgeMode = Feature;
  @:unobservable public final displayGeometry:Map<String, CadDisplayGeometryEntry> = Map();

  public function new() {}

  /** Return the `CadSceneState` attached to `host`, creating it lazily without bumping extension revision. */
  @:borrowed public static function of(host:SceneRenderHost):CadSceneState
    return host.extensions.getOrCreate(SCENE_KEY, () -> CadSceneState());

  public function entryFor(geometry:Geometry):Null<CadDisplayGeometryEntry>
    return displayGeometry.get(CadRenderContributor.geometryKey(geometry));

  public function dispose():Void displayGeometry.clear();
}

/** What the CAD overlays read from the scene; implemented by the scene's CAD surface. */
interface CadOverlayScene {
  public function cosmeticThreadHost():CosmeticThreadHost;
  /** `detailNode` is the thread or detail overlay drawn over a face, which a source highlight must not cover. */
  public function sourceFaceHost(detailNode:(String, Int) -> Null<NodeId>):SourceFaceHost;
}

/**
 * Scene render contributor handling CAD sketch-draft restoration on scene load, display-edge mode
 * tracking across single and batched geometry uploads, cosmetic-thread and source-face overlays, and cleanup on
 * scene disposal.
 */
class CadRenderContributor implements SceneRenderContributor {
  public static inline final ID = "materia.cad.sketch-lifecycle";

  public final sourceFaces:SourceFacePresentation = SourceFacePresentation();
  public final threads:CosmeticThreadPresentation = CosmeticThreadPresentation();

  public function new() {}

  /** The CAD contributor of a scene, which holds its thread and source-face overlays. */
  public static function of(contributors:SceneRenderContributors):CadRenderContributor
    return contributors.find(ID) as? CadRenderContributor ?? throw Exception("The scene has no CAD render contributor");

  static function overlayScene(host:SceneRenderHost):Null<CadOverlayScene>
    return CadSceneSurfaces.of(host) as? CadOverlayScene;

  function sourceFaceHost(scene:CadOverlayScene):SourceFaceHost
    return scene.sourceFaceHost((id, face) -> threads.faceNode(id, face));

  public function prepareFrame(host:SceneRenderHost, details:Bool):Void {
    final scene = overlayScene(host);
    if (scene == null) return;
    if (details) threads.ensure(scene.cosmeticThreadHost());
    sourceFaces.prepare(sourceFaceHost(scene));
  }

  public function prepareDetails(host:SceneRenderHost):Void {
    final scene = overlayScene(host);
    if (scene != null) threads.ensure(scene.cosmeticThreadHost());
  }

  public function hasLiveDisplays():Bool return threads.hasLiveDisplays();

  public function advanceLiveDisplays(host:SceneRenderHost, nowMs:Int, controls:LiveInputs):Bool {
    final scene = overlayScene(host);
    return scene != null && threads.advance(scene.cosmeticThreadHost(), nowMs, controls);
  }

  public function takeLiveDisplayNotices():Array<String> return threads.takeNotices();

  public function takeLiveJogs():Array<LiveJog> return threads.takeJogs();

  public function selectionOverlayNodes(host:SceneRenderHost, details:Bool):Array<NodeId> {
    final scene = overlayScene(host);
    return scene == null ? [] : sourceFaces.texturedNodes(sourceFaceHost(scene), details);
  }

  public function configureView(host:SceneRenderHost, view:SceneView, details:Bool):Void {
    final scene = overlayScene(host);
    if (scene != null) sourceFaces.apply(sourceFaceHost(scene), view, details);
  }

  public function faceDetailNode(id:String, face:Int):Null<NodeId> return threads.faceNode(id, face);

  public function presentDetails(host:SceneRenderHost, view:SceneView, details:Bool):Void {
    final scene = overlayScene(host);
    if (scene != null) threads.show(scene.cosmeticThreadHost(), view, details);
  }

  public function overlayNodesFor(id:String):Array<NodeId> {
    final result:Array<NodeId> = [];
    for (entry in sourceFaces.entries) {
      if (entry.id == id) result.push(entry.node);
    }
    for (node in threads.nodesFor(id)) result.push(node);
    return result;
  }

  public function overlayObjectFor(node:NodeId):Null<String> return sourceFaces.owner(node);

  public function overlayFaceFor(node:NodeId):Int return sourceFaces.face(node);

  public function childNodesFor(_host:SceneRenderHost, id:String):Array<NodeId> return threads.nodesFor(id);

  public function releaseDetails(host:SceneRenderHost, id:String):Void {
    final scene = overlayScene(host);
    if (scene != null) threads.release(scene.cosmeticThreadHost(), id);
  }

  public function id():String return ID;

  public static function geometryKey(geometry:Geometry):String
    return std.Int64.toStr(geometry.id().get_value());

  public static function edgeMode(host:SceneRenderHost):CadEdgeMode
    return CadSceneState.of(host).edgeMode;

  public static function edgeModeLabel(host:SceneRenderHost):String
    return CadEdgeModes.label(edgeMode(host));

  public static function setEdgeMode(host:SceneRenderHost, mode:CadEdgeMode):Void {
    final state = CadSceneState.of(host);
    if (state.edgeMode == mode) return;
    state.edgeMode = mode;
    final disposedKeys:Array<String> = [];
    final scene = host.nativeScene();
    for (key => entry in state.displayGeometry) {
      if (entry.geometry.isDisposed()) {
        disposedKeys.push(key);
        continue;
      }
      entry.data.setEdgeMode(mode);
      scene.setGeometryData(entry.geometry, entry.data);
    }
    for (key in disposedKeys) state.displayGeometry.remove(key);
    host.publishRuntimeNodes([]);
  }

  public static function cycleEdgeMode(host:SceneRenderHost):Void
    setEdgeMode(host, CadEdgeModes.next(edgeMode(host)));

  public static function createCadSession(objectKinds:ObjectKindRegistry, graph:Null<String>, width:Float,
      height:Float, depth:Float, kind:String = "cad-plate"):CadDocumentSession {
    final provider = objectKinds.require(kind);
    final result = provider is CadObjectKindProvider
      ? provider.createCadSession(graph, width, height, depth) : null;
    if (result == null) throw "Object kind has no CAD session: " + kind;
    return result;
  }

  public static function encodeSketchDraft(s:CadSketchPickingSurface, draft:CadSketchEditSession):String
    return SketchDraftCodec.encode(draft.sketch.snapshot(), CadSketchPicking.sketchDraftFeatureIndex(s, draft));

  public function onInitialDataLoaded(host:SceneRenderHost, data:Array<SceneObjectData>):Void {
    final cadScene = CadSceneSurfaces.of(host) as? CadSketchPickingSurface;
    if (cadScene == null) return;
    var savedDraft:Null<SceneObjectData> = null;
    for (item in data) {
      if (item.sketchDraft != null) {
        if (savedDraft != null) throw Exception("scene contains more than one active sketch draft");
        savedDraft = item;
      }
    }
    if (savedDraft != null) CadSketchPicking.restoreSketchDraft(cadScene, savedDraft);
  }

  public function prepareGeometryData(host:SceneRenderHost, data:GeometryData):Void {
    final cad = data as? CadGeometryData;
    cad?.setEdgeMode(CadSceneState.of(host).edgeMode);
  }

  public function onGeometryDataAssigned(host:SceneRenderHost, geometry:Geometry, data:GeometryData):Void {
    final state = CadSceneState.of(host);
    // Generation-bearing resource IDs distinguish disposed handles and shared CAD geometry.
    final key = geometryKey(geometry);
    final cad = data as? CadGeometryData;
    if (cad != null) state.displayGeometry.set(key, {geometry: geometry, data: cad});
    else state.displayGeometry.remove(key);
  }

  public function dispose(host:SceneRenderHost):Void {
    final overlays = overlayScene(host);
    if (overlays != null) {
      sourceFaces.dispose(sourceFaceHost(overlays));
      threads.dispose(overlays.cosmeticThreadHost());
    }
    host.extensions.get(CadSceneState.SCENE_KEY)?.dispose();
    final cadScene = CadSceneSurfaces.of(host) as? CadSketchPickingSurface;
    if (cadScene != null) CadSketchPicking.closeCadSketch(cadScene);
  }
}
