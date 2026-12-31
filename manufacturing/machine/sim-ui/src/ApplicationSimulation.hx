package materia.machine.sim.ui;

import app.core.ui.SceneSurface;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.machine.sim.runtime.RobotSources.PreparedRobotModel;
import materia.machine.sim.runtime.RobotSources.SimulationRobotSource;
import materia.machine.sim.runtime.RuntimePresentationSnapshot.PresentationSnapshotOptions;
import materia.machine.sim.runtime.RuntimePresentationSnapshot.RuntimePhysicsFrame;
import materia.machine.sim.runtime.RuntimePresentationSnapshot.SimulationRobotVisual;
import materia.machine.sim.runtime.SimulationRuntime;
import materia.machine.sim.runtime.SimulationRuntime.RuntimeWorld;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import materia.project.scene.ProjectLoadControl;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.runtime.SimulationPoseVisual;
import materia.sim.ui.PlaybackRuntime.StoppableSimulation;
import materia.sim.ui.SessionProviderCapability.WorkbenchSessionProviders;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** The robots of the Sensors panel's configuration, as the headless runtime reads them. */
final class SensorRobotSource implements SimulationRobotSource {
  public function new(final configuration:SensorConfiguration) {}

  public function robotModels():Array<PreparedRobotModel> return configuration.robotModels();

  public function documentRevision():Int return configuration.document.revision;
}

/** The editor's `SimulationRuntime`: its panels' control surface, sensor configuration and workbenches. */
class ApplicationSimulation extends SimulationRuntime implements MachineSimulationSurface implements StoppableSimulation {
  public static inline final DETERMINISTIC:Int = SimulationRuntime.DETERMINISTIC;
  public static inline final MUJOCO:Int = SimulationRuntime.MUJOCO;

  public function new(world:RuntimeWorld, backend:Int = DETERMINISTIC, ?plugins:EditorPluginBundle) {
    super(world, backend, plugins == null ? [] : WorkbenchSessionProviders.domains(plugins.createWorkbenches()));
    defaultProviders = () -> plugins == null ? [] : WorkbenchSessionProviders.collect(plugins.createWorkbenches());
  }

  /** Returns the `ApplicationSimulation` attached to `host`, or throws when none is registered. */
  @:borrowed public static function of(host:WorkbenchHost):ApplicationSimulation {
    final found = host.extensions.get(MachineSimulationServices.RUNTIME);
    if (found == null) throw "No ApplicationSimulation is registered on this host";
    return found;
  }

  /** Returns the `ApplicationSimulation` attached to `host`, or null when absent. */
  @:borrowed public static function existing(host:WorkbenchHost):Null<ApplicationSimulation>
    return host.extensions.get(MachineSimulationServices.RUNTIME);

  static function sceneHost(scene:SceneSurface):SimulationSceneHost {
    final found = scene.extensions.get(SimulationHostServices.SCENE);
    if (found == null) throw "SceneSurface does not expose a SimulationSceneHost";
    return found;
  }

  public function rebuild(configuration:SensorConfiguration, scene:SceneSurface, ?session:SimulationProjectHost,
      publishVisuals:Bool = true, ?control:ProjectLoadControl, ?preparedModels:Array<PreparedRobotModel>):Bool
    return build(SensorRobotSource(configuration), sceneHost(scene), session, publishVisuals, control, preparedModels);

  public function pending(configuration:SensorConfiguration, scene:SceneSurface):Bool
    return changedSince(configuration.document.revision, sceneHost(scene));

  override public function capturePresentationSnapshot():ApplicationPresentationSnapshot
    return super.capturePresentationSnapshot() as? ApplicationPresentationSnapshot
      ?? throw "Expected an application presentation snapshot";

  override function createSnapshot(physics:Null<RuntimePhysicsFrame>, robots:Array<SimulationRobotVisual>,
      environment:Array<SimulationPoseVisual>, actual:SimulationFidelity,
      options:PresentationSnapshotOptions):ApplicationPresentationSnapshot
    return ApplicationPresentationSnapshot(physics, robots, environment, actual, options);

  override function jointTitle(id:String):String return MachineControlModel.rotaryTitle(id);
}
