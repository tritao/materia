package app.simulation;

import app.core.workbench.EditorPluginBundle;
import app.scene.EditorScene;
import app.workbench.BuiltinWorkbenches;
import nativekit.sim.SimulationFidelity;
import projectkit.scene.ProjectLoadControl;
import simkit.runtime.RuntimePresentationSnapshot.PresentationSnapshotOptions;
import simkit.runtime.RuntimePresentationSnapshot.RuntimePhysicsFrame;
import simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import simkit.runtime.RuntimePresentationSnapshot.SimulationRobotVisual;
import simkit.runtime.SimulationHostSurface.PreparedRobotModel;
import simkit.runtime.SimulationHostSurface.SimulationProjectHost;
import simkit.runtime.SimulationHostSurface.SimulationRobotSource;
import simkit.runtime.SimulationRuntime;
import simkit.runtime.SimulationRuntime.RuntimeWorld;
import simkit.ui.MachineControlModel;
import simkit.ui.SensorConfiguration;
import simkit.ui.SessionProviderCapability.WorkbenchSessionProviders;
import simkit.ui.SimulationControlSurface;

/** The robots of the Sensors panel's configuration, as the headless runtime reads them. */
final class SensorRobotSource implements SimulationRobotSource {
  public function new(final configuration:SensorConfiguration) {}

  public function robotModels():Array<PreparedRobotModel> return configuration.robotModels();

  public function documentRevision():Int return configuration.document.revision;
}

/** The desktop editor's `SimulationRuntime`: its panels' control surface, sensor configuration and workbenches. */
class ApplicationSimulation extends SimulationRuntime implements SimulationControlSurface {
  public static inline final DETERMINISTIC:Int = SimulationRuntime.DETERMINISTIC;
  public static inline final MUJOCO:Int = SimulationRuntime.MUJOCO;

  public function new(world:RuntimeWorld, backend:Int = DETERMINISTIC, ?plugins:EditorPluginBundle) {
    super(world, backend);
    final resolved = plugins ?? BuiltinWorkbenches.defaultBundle();
    defaultProviders = () -> WorkbenchSessionProviders.collect(resolved.createWorkbenches());
  }

  public function rebuild(configuration:SensorConfiguration, scene:EditorScene, ?session:SimulationProjectHost,
      publishVisuals:Bool = true, ?control:ProjectLoadControl, ?preparedModels:Array<PreparedRobotModel>):Bool
    return build(SensorRobotSource(configuration), scene, session, publishVisuals, control, preparedModels);

  public function pending(configuration:SensorConfiguration, scene:EditorScene):Bool
    return changedSince(configuration.document.revision, scene);

  override public function capturePresentationSnapshot():ApplicationPresentationSnapshot
    return super.capturePresentationSnapshot() as? ApplicationPresentationSnapshot
      ?? throw "Expected an application presentation snapshot";

  override function createSnapshot(physics:Null<RuntimePhysicsFrame>, robots:Array<SimulationRobotVisual>,
      environment:Array<SimulationPoseVisual>, actual:SimulationFidelity,
      options:PresentationSnapshotOptions):ApplicationPresentationSnapshot
    return ApplicationPresentationSnapshot(physics, robots, environment, actual, options);

  override function jointTitle(id:String):String return MachineControlModel.rotaryTitle(id);
}
