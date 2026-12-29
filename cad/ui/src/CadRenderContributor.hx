package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.editor.ObjectKindRegistry;
import app.core.ui.SceneRenderContributor;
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

/**
 * Scene render contributor handling CAD sketch-draft restoration on scene load, display-edge mode
 * tracking across single and batched geometry uploads, and cleanup on scene disposal.
 */
class CadRenderContributor implements SceneRenderContributor {
  public static inline final ID = "materia.cad.sketch-lifecycle";

  public function new() {}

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
    host.extensions.get(CadSceneState.SCENE_KEY)?.dispose();
    final cadScene = CadSceneSurfaces.of(host) as? CadSketchPickingSurface;
    if (cadScene != null) CadSketchPicking.closeCadSketch(cadScene);
  }
}
