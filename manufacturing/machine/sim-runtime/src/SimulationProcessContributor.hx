package materia.machine.sim.runtime;

import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.VirtualHeaters.HeaterSetup;
import materia.robot.tool.HeaterChannels;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;

/** Optional assembly hooks. Providers bind the resulting channels and session members feed them each tick. */
interface SimulationProcessContributor extends SimulationDomainContributor {
  function freeStock(project:SimulationProjectHost, free:Map<String, Bool>):Void {}
  function heater(project:SimulationProjectHost, controller:Null<String>):Null<ProcessHeater> return null;
  function materializeLimits(project:SimulationProjectHost):Bool return false;
  function mountedStep(step:SceneArtifactMissionStep):Bool return false;
  function needsToolFrame(step:SceneArtifactMissionStep):Bool return false;
  function sensorKind(tool:SceneArtifactRobotTool):Null<String> return null;
  function bindTool(tool:SceneArtifactRobotTool, model:RobotModel, blueprint:RobotRuntimeBlueprint):Bool return false;
  function configureDevice(binding:ProcessDevice):Void {}
}

typedef ProcessDevice = {
  final tools:Array<SceneArtifactRobotTool>;
  final localOnly:Bool;
  final blueprint:RobotRuntimeBlueprint;
  final device:Null<VirtualDeviceOptions>;
  final virtualWelder:Bool;
  final virtualNutrunner:Bool;
}

typedef ProcessHeater = {
  final mount:String;
  final setup:HeaterSetup;
  final channels:HeaterChannels;
  final stepTickHz:() -> Int;
}
