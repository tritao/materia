package app.project;

import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactSheet;
import processkit.session.SessionAssemblyPlacement;
import processkit.session.SessionBuildContext;
import processkit.session.SessionBuildContext.SessionPlanarFace;
import processkit.session.SessionRuntimeGeometry;

/** The document session as session members see it. */
class ProjectSessionBuildContext implements SessionBuildContext {
  final session:ProjectDocumentSession;

  public function new(session:ProjectDocumentSession) this.session = session;

  public function assemblyDefinition():Null<AssemblyDefinition> return session.projectAssemblyDefinition;

  public function physical():Null<AssemblyPhysicalData> return session.projectPhysical;

  public function placement():Null<SessionAssemblyPlacement> {
    final definition = session.projectAssemblyDefinition;
    return definition == null ? null : SavedAssemblyPlacement(ProjectAssemblyController.assemblyStateAt(session,
      definition,
      session.projectAssemblyState));
  }

  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();

  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>> return session.assemblyPreviewCenter(definitionId);

  public function assemblyPlanarFaces(definitionId:String):Null<Array<SessionPlanarFace>> {
    final faces = session.assemblyPlanarFacesFor(definitionId);
    return faces == null ? null : [for (face in faces) {
      origin: {x: face.origin.x, y: face.origin.y, z: face.origin.z},
      normal: {x: face.normal.x, y: face.normal.y, z: face.normal.z}
    }];
  }

  public function robotSensors():Array<SceneArtifactRobotSensor> return session.robotSensors;

  public function robotTools():Array<SceneArtifactRobotTool> return session.robotTools;

  public function sheets():Array<SceneArtifactSheet> return session.sheets;

  public function mobileBase():Null<SceneArtifactMobileBase> return session.mobileBase;

  public function machineMotion():Null<SceneArtifactMachineMotion> return session.machineMotion;

  public function signals():Array<SceneArtifactCellSignal> return session.signals;

  public function robotMotions():Array<processkit.session.RobotMotionTrack> return session.robotMotions;

  public function controllers():Array<materia.project.SceneArtifact.SceneArtifactCellController> return session.controllers;

  public function missions():Null<Array<materia.project.SceneArtifact.SceneArtifactMission>> return session.missions;

  public function hobbingScenario():Null<String> return session.hobbingScenario;

  public function hasSceneObject(id:String):Bool return session.scene.object(id) != null;

  public function assemblySceneId(occurrenceId:String):String return session.assemblySceneId(occurrenceId);

  public function sceneObjectRotation(id:String):Null<Array<Float>> {
    final object = session.scene.object(id);
    return object?.rotation;
  }

  public function runtimeGeometry():SessionRuntimeGeometry return session.scene;
}

/** A saved assembly state, read through `SessionAssemblyPlacement`. */
private class SavedAssemblyPlacement implements SessionAssemblyPlacement {
  final state:AssemblyState;

  public function new(state:AssemblyState) this.state = state;

  public function joint(id:String):Float return state.joint(id);

  public function worldPose(id:String):AssemblyFrame return state.worldPose(id);
}
