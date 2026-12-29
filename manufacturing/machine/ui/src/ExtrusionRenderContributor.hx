package materia.machine.ui;

import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;

/**
 * Scene render contributor solving mounted extrusion accessory follower poses right before
 * scene snapshots publish.
 */
class ExtrusionRenderContributor implements SceneRenderContributor {
  public static inline final ID = "machinekit.extrusion-placement";

  public function new() {}

  public function id():String return ID;

  public function beforePublish(host:SceneRenderHost):Bool {
    final extrusionScene = host as? ExtrusionSceneSurface;
    return extrusionScene == null ? false : extrusionScene.extrusionPlacementRef().refresh();
  }
}
