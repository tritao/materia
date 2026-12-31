package materia.machine.sim.ui;

import app.core.ui.SceneSurface;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.platform.event.EventPump;
import materia.machine.sim.runtime.SimulationRuntime;
import materia.scene.SceneRenderer;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.PlaybackRuntime;
import materia.sim.ui.PlaybackRuntime.GeometryPreview;
import materia.sim.ui.PlaybackRuntime.PlaybackFrame;
import materia.sim.ui.PlaybackRuntime.SimulationBuildHandle;
import materia.sim.ui.SimulationControlSurface;

/** One host's `ApplicationSimulation`, configured by the sensors of the document in front. */
class EditorPlaybackRuntime implements PlaybackRuntime implements std.Disposable {
  public function new(final simulation:ApplicationSimulation, final host:WorkbenchHost) {}

  function sensors():SensorConfiguration return SensorConfiguration.of(host.documentSession);

  public function surface():SimulationControlSurface return simulation;
  public function timestep():Float return simulation.timestep;
  public function setTimestep(value:Float):Void _ = simulation.setTimestep(value);
  public function worldStatusLabel():String return simulation.worldStatusLabel();
  public function previewBlock(level:SimulationFidelity, project:SimulationProjectHost):Null<String>
    return simulation.previewBlock(level, project);
  public function pending(scene:SceneSurface):Bool return simulation.pending(sensors(), scene);
  public function rebuild(scene:SceneSurface, project:SimulationProjectHost):Bool
    return simulation.rebuild(sensors(), scene, project);
  public function supportsBackgroundBuild(scene:SimulationSceneHost, project:SimulationProjectHost):Bool
    return simulation.supportsBackgroundBuild(scene, project);
  public function startBuild(scene:SimulationSceneHost, project:SimulationProjectHost,
      events:Null<EventPump>):SimulationBuildHandle
    return SimulationBuildJob(simulation, sensors(), scene, project, events);
  public function beginStop():Void simulation.beginStop();
  public function quiesceForStop():Void simulation.quiesceForStop();
  public function clearWithReleases(releases:Null<Array<() -> Void>>):Void simulation.clearWithReleases(releases);
  public function recoverFailedStop():Void simulation.recoverFailedStop();
  public function clear():Void simulation.clear();
  public function pump():Void simulation.pump();
  public function captureFrame():PlaybackFrame return simulation.capturePresentationSnapshot();
  public function openGeometryPreview(project:SimulationProjectHost, scene:SimulationSceneHost):GeometryPreview {
    for (workbench in host.documentSession.workbenches().all()) {
      if (workbench.descriptor().id != "simulation") continue;
      for (capability in workbench.capabilities()) {
        final preview = capability as? GeometryPreviewCapability;
        if (preview != null) return preview.open(project, scene, simulation.timestep);
      }
    }
    throw Exception("No process in this editor previews program geometry");
  }

  public function syncReadOnlyState():Void sensors().setReadOnlyRobots(simulation.readOnlyRobotIds());
  public function setSensorRendererFactory(escaping factory:() -> SceneRenderer):Void
    simulation.laserRendererFactory = factory;
  public function shutdownPlanners():Void SimulationRuntime.shutdownPlanners();

  public function dispose():Void {
    simulation.dispose();
    simulation.closeWorld();
  }
}
