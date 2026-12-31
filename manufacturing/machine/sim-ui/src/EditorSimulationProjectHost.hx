package materia.machine.sim.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.AssemblySessionHost.AssemblySessionHosts;
import app.core.project.SessionContributorStore;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.GeometricConnectors;
import materia.cad.ui.CadAssemblyRuntime.CadAssemblyRuntimes;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import materia.material.MaterialDef;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import materia.sim.runtime.SessionAssemblyPlacement;
import materia.sim.runtime.SessionBuildContext.SessionPlanarFace;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.SessionProviderCapability.WorkbenchSessionProviders;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** A saved assembly state, read through `SessionAssemblyPlacement`. */
private class SavedAssemblyPlacement implements SessionAssemblyPlacement {
  public function new(final state:AssemblyState) {}

  public function joint(id:String):Float return state.joint(id);

  public function worldPose(id:String):AssemblyFrame return state.worldPose(id);
}

/** `SimulationProjectHost` backed by the document surfaces, `MachineArtifactState`, and the assembly session host. */
class EditorSimulationProjectHost implements SimulationProjectHost {
  public function new(final session:AssemblyDocumentSurface) {}

  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return session.projectAssemblyDefinition;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get return session.projectAssemblyState;
  }
  public var projectPhysical:Null<AssemblyPhysicalData> {
    get return session.projectPhysical;
  }
  public var customMaterials:Array<MaterialDef> {
    get return session.customMaterials;
  }
  public var robotMotions:Array<RobotMotionTrack> {
    get return MachineArtifactState.of(session).robotMotions;
  }
  public var mobileBase:Null<SceneArtifactMobileBase> {
    get return MachineArtifactState.of(session).mobileBase;
  }
  public var missions:Null<Array<SceneArtifactMission>> {
    get return MachineArtifactState.of(session).missions;
  }
  public var robotTools:Array<SceneArtifactRobotTool> {
    get return MachineArtifactState.of(session).robotTools;
  }
  public var robotSensors:Array<SceneArtifactRobotSensor> {
    get return MachineArtifactState.of(session).robotSensors;
  }
  public var machineMotion:Null<SceneArtifactMachineMotion> {
    get return MachineArtifactState.of(session).machineMotion;
  }
  public var controllers:Array<SceneArtifactCellController> {
    get return MachineArtifactState.of(session).controllers;
  }
  public var artifactExtensions:Array<SceneArtifactExtension> {
    get return MachineArtifactState.of(session).artifactExtensions;
  }
  public var signals:Array<SceneArtifactCellSignal> {
    get return MachineArtifactState.of(session).signals;
  }
  public var hobbingScenario:Null<String> {
    get return session.extensions.get(MachineSimulationServices.HOBBING_SCENARIO)?.currentScenario();
    set(value) {
      session.extensions.get(MachineSimulationServices.HOBBING_SCENARIO)?.setCurrentScenario(value);
      return value;
    }
  }

  public function attachedContributorRecords():Array<AttachedDocumentRecord>
    return SessionContributorStore.recordsOf(session);

  public function simulationScene():SimulationSceneHost
    return session.sceneSurface.extensions.get(SimulationHostServices.SCENE)
      ?? throw Exception("Scene is missing SimulationSceneHost");

  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();

  public function assemblyPlanarFaces(definitionId:String):Null<Array<SessionPlanarFace>> {
    final descriptors = AssemblySessionHosts.of(session).faceDescriptorsFor(definitionId);
    if (descriptors == null) return null;
    return [for (face in GeometricConnectors.planarFaces(descriptors)) {
      origin: {x: face.origin.x, y: face.origin.y, z: face.origin.z},
      normal: {x: face.normal.x, y: face.normal.y, z: face.normal.z}
    }];
  }

  public function assemblyPlacement(definition:AssemblyDefinition,
      record:Null<AssemblyStateRecord>):SessionAssemblyPlacement
    return SavedAssemblyPlacement(CadAssemblyRuntimes.stateAt(session, definition, record));

  public function assemblySceneId(occurrenceId:String):String return session.assemblySceneId(occurrenceId);

  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>>
    return AssemblySessionHosts.of(session).previewCenter(definitionId);

  public function domains():std.collections.ReadonlyArray<materia.sim.runtime.SimulationDomainContributor> return WorkbenchSessionProviders.domains(session.workbenches());
  public function sessionProviders() return WorkbenchSessionProviders.collect(session.workbenches());
}
