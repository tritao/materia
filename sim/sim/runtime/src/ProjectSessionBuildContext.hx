package materia.sim.runtime;

import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.GeometricConnectors;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import materia.process.session.SessionAssemblyPlacement;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionBuildContext.SessionPlanarFace;
import materia.process.session.SessionRuntimeGeometry;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;

/** A `SimulationProjectHost` as session members see it. */
class ProjectSessionBuildContext implements SessionBuildContext {
  public function new(final session:SimulationProjectHost) {}

  public function assemblyDefinition():Null<AssemblyDefinition> return session.projectAssemblyDefinition;

  public function physical():Null<AssemblyPhysicalData> return session.projectPhysical;

  public function placement():Null<SessionAssemblyPlacement> {
    final definition = session.projectAssemblyDefinition;
    return definition == null ? null
      : SavedAssemblyPlacement(session.assemblyStateAt(definition, session.projectAssemblyState));
  }

  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();

  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>>
    return session.assemblyPreviewCenter(definitionId);

  public function assemblyPlanarFaces(definitionId:String):Null<Array<SessionPlanarFace>> {
    final descriptors = session.assemblyFaceDescriptorsFor(definitionId);
    if (descriptors == null) return null;
    final faces = GeometricConnectors.planarFaces(descriptors);
    return [for (face in faces) {
      origin: {x: face.origin.x, y: face.origin.y, z: face.origin.z},
      normal: {x: face.normal.x, y: face.normal.y, z: face.normal.z}
    }];
  }

  public function robotSensors():Array<SceneArtifactRobotSensor> return session.robotSensors;

  public function robotTools():Array<SceneArtifactRobotTool> return session.robotTools;

  public function artifactExtensions():Array<SceneArtifactExtension> return session.artifactExtensions;

  public function mobileBase():Null<SceneArtifactMobileBase> return session.mobileBase;

  public function machineMotion():Null<SceneArtifactMachineMotion> return session.machineMotion;

  public function signals():Array<SceneArtifactCellSignal> return session.signals;

  public function robotMotions():Array<RobotMotionTrack> return session.robotMotions;

  public function controllers():Array<SceneArtifactCellController> return session.controllers;

  public function missions():Null<Array<SceneArtifactMission>> return session.missions;

  public function hobbingScenario():Null<String> return session.hobbingScenario;

  public function hasSceneObject(id:String):Bool return session.simulationScene().hasObject(id);

  public function assemblySceneId(occurrenceId:String):String return session.assemblySceneId(occurrenceId);

  public function sceneObjectRotation(id:String):Null<Array<Float>>
    return session.simulationScene().objectRotation(id);

  public function runtimeGeometry():SessionRuntimeGeometry return session.simulationScene();
}

/** A saved assembly state, read through `SessionAssemblyPlacement`. */
private class SavedAssemblyPlacement implements SessionAssemblyPlacement {
  public function new(final state:AssemblyState) {}

  public function joint(id:String):Float return state.joint(id);

  public function worldPose(id:String):AssemblyFrame return state.worldPose(id);
}
