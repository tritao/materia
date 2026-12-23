package app;

import app.ApplicationSimulation.SimulationPoseVisual;
import processkit.session.MissionSessionProvider;
import processkit.session.SessionBuild;
import processkit.session.SessionKey;

/** What the application supplies to the session providers of its workbenches (`BuiltinWorkbenches`). */
class AppSessionProviders {
  /** The editor scene the session is built from. */
  public static final SCENE = new SessionKey<EditorScene>("app.scene");
  /** The document session the session simulates. */
  public static final DOCUMENT = new SessionKey<ProjectDocumentSession>("app.document");
  /** Factory for a scene depth renderer bound to the host's GPU device. */
  public static final LASER_RENDERER = new SessionKey<Void->nativekit.scene.SceneRenderer>("app.laserRenderer");
  /** Live poses of the simulation's assembly parts and free objects. */
  public static final PLANT_POSES = new SessionKey<Void->Array<SimulationPoseVisual>>("app.plantPoses");

  /** Shares what the application supplies to its providers with a build before they are asked. */
  public static function prepare(build:SessionBuild,
      scene:EditorScene,
      document:Null<ProjectDocumentSession>,
      ?laserRendererFactory:Void->nativekit.scene.SceneRenderer,
      ?plantPoses:Void->Array<SimulationPoseVisual>):Void {
    build.put(SCENE, scene);
    if (document != null) build.put(DOCUMENT, document);
    if (laserRendererFactory != null) build.put(LASER_RENDERER, laserRendererFactory);
    if (plantPoses != null) build.put(PLANT_POSES, plantPoses);
    build.put(MissionSessionProvider.SERVICES, MissionCellAdapters.services);
    build.put(MissionSessionProvider.POWER,
      (energy, mobileBase, robot, robotIndex, welder) -> new SimulatedMobilePower(energy,
      mobileBase,
      robot,
      build.simulation,
      robotIndex,
      build.timestep,
      welder));
  }
}
