package app.simulation;

import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation.SimulationPoseVisual;
import app.ui.EditorScene;
import machinekit.process.MissionCellAdapters;
import machinekit.process.SimulatedMobilePower;
import processkit.session.MissionSessionProvider;
import processkit.session.SessionBuild;
import processkit.session.SessionKey;

private final class LaserRendererSlot {
  public final value:() -> nativekit.scene.SceneRenderer;

  public function new(escaping value:() -> nativekit.scene.SceneRenderer) this.value = value;

  public static function wrap(escaping value:() -> nativekit.scene.SceneRenderer):Any return new LaserRendererSlot(value);
}

private final class PlantPosesSlot {
  public final value:() -> Array<SimulationPoseVisual>;

  public function new(escaping value:() -> Array<SimulationPoseVisual>) this.value = value;

  public static function wrap(escaping value:() -> Array<SimulationPoseVisual>):Any return new PlantPosesSlot(value);
}

/** What the application supplies to the session providers of its workbenches (`BuiltinWorkbenches`). */
class AppSessionProviders {
  /** The editor scene the session is built from. */
  public static final SCENE = new SessionKey<EditorScene>("app.scene", raw -> raw as? EditorScene);
  /** The document session the session simulates. */
  public static final DOCUMENT = new SessionKey<ProjectDocumentSession>("app.document",
    raw -> raw as? ProjectDocumentSession);
  /** Factory for a scene depth renderer bound to the host's GPU device. */
  public static final LASER_RENDERER = new SessionKey<() -> nativekit.scene.SceneRenderer>("app.laserRenderer",
    raw -> (raw as? LaserRendererSlot)?.value, LaserRendererSlot.wrap);
  /** Live poses of the simulation's assembly parts and free objects. */
  public static final PLANT_POSES = new SessionKey<() -> Array<SimulationPoseVisual>>("app.plantPoses",
    raw -> (raw as? PlantPosesSlot)?.value, PlantPosesSlot.wrap);

  /** Shares what the application supplies to its providers with a build before they are asked. */
  public static function prepare(build:SessionBuild,
      scene:EditorScene,
      document:Null<ProjectDocumentSession>,
      escaping ?laserRendererFactory:() -> nativekit.scene.SceneRenderer,
      escaping ?plantPoses:() -> Array<SimulationPoseVisual>):Void {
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
