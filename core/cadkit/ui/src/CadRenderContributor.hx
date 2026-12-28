package cadkit.ui;

import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import cadkit.ui.CadSketchPicking.CadSketchPickingSurface;
import projectkit.scene.SceneObjectData;

/**
 * Scene render contributor handling CAD sketch-draft restoration on scene load and sketch
 * session cleanup on scene disposal.
 */
class CadRenderContributor implements SceneRenderContributor {
  public static inline final ID = "cadkit.sketch-lifecycle";

  public function new() {}

  public function id():String return ID;

  public function onInitialDataLoaded(host:SceneRenderHost, data:Array<SceneObjectData>):Void {
    final cadScene = host as? CadSketchPickingSurface;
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

  public function dispose(host:SceneRenderHost):Void {
    final cadScene = host as? CadSketchPickingSurface;
    if (cadScene != null) CadSketchPicking.closeCadSketch(cadScene);
  }
}
