package materia.sim.runtime;

import materia.process.session.SessionBuild;
import materia.process.session.SessionMember;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.scene.SceneObjectData;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.SimulationPresentationSnapshot;
import materia.robot.simulation.VirtualHeaters.HeaterSetup;
import materia.robot.tool.HeaterChannels;
import materia.sim.SimFrame;
import materia.sim.SimObject;
import materia.sim.SimWorldOptions;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.RuntimePresentationSnapshot.GeometryOverlay;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.spatial.Transform3;

/** Stateless workbench contribution. Keep mutable state on the candidate build and its session members. */
interface SimulationDomainContributor {
  function prepare(build:SessionBuild, scene:SimulationSceneHost, project:Null<SimulationProjectHost>):Void {}
  function actorProvider(scene:SimulationSceneHost):Null<String> return null;
  function showAuthored(scene:SimulationSceneHost, visible:Bool):Void {}
  function blocksPreview(project:SimulationProjectHost):Bool return false;
  function solver(project:SimulationProjectHost, fidelity:SimulationFidelity):Null<SimWorldOptions> return null;
  /** Claim an object now. The returned factory runs after the main topology batch closes. */
  function body(project:SimulationProjectHost, object:SceneObjectData):Null<BodyFactory> return null;
}

typedef BodyFactory = (SessionBuild) -> SimObject;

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

/** Synchronize material before physics capture and consume the same native frame before it is released. */
interface MaterialPresentation {
  function prepareMaterialPreview():Void;
  function preparePresentation(physics:SimulationPresentationSnapshot, frame:SimFrame):Void;
}

/** A session member whose body frame differs from its visual frame and whose mesh changes during playback. */
interface GeometryPresentation extends SessionMember {
  var geometryId:String {
    get;
  }
  function visualPose(root:Transform3):{position:Array<Float>, rotation:Array<Float>};
  function capturePresentation():GeometryOverlay;
  function presentSnapshot(snapshot:GeometryOverlay):Void;
}
