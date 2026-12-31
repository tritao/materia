package materia.machine.extrusion.ui;

import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneRenderHost;

/**
 * Scene render contributor solving mounted extrusion accessory follower poses right before
 * scene snapshots publish.
 */
class ExtrusionRenderContributor implements SceneRenderContributor {
  public static inline final ID = "materia.machine.extrusion-placement";

  public function new() {}

  public function id():String return ID;

  public function beforePublish(host:SceneRenderHost):Bool {
    final extrusionScene = ExtrusionSceneSurfaces.of(host);
    return extrusionScene == null ? false : extrusionScene.extrusionPlacementRef().refresh();
  }
}
