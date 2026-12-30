package materia.sim.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.cad.modeling.AssemblyState;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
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
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.SessionProviderCapability.WorkbenchSessionProviders;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/**
 * Narrow session bindings supplying assembly/material data that is not stored directly on
 * `AssemblyDocumentSurface` or `MachineArtifactState`.
 */
class SimulationProjectBindings {
  public function new(public final projectPhysical:() -> Null<AssemblyPhysicalData>,
      public final customMaterials:() -> Array<MaterialDef>,
      public final attachedContributorRecords:() -> Array<AttachedDocumentRecord>,
      public final assemblyFaceDescriptorsFor:(String) -> Null<String>,
      public final assemblyStateAt:(AssemblyDefinition, Null<AssemblyStateRecord>) -> AssemblyState,
      public final assemblyPreviewCenter:(String) -> Null<Array<Float>>) {}
}

/** Non-disposable holder for `SimulationProjectBindings` read by `SimulationEditorExtension.onSessionInit`. */
final class SimulationProjectBindingsRef {
  public function new(public final bindings:SimulationProjectBindings) {}
}

/** Slot of `DocumentSessionSurface.extensions` holding `SimulationProjectBindings`. */
class SimulationProjectBindingsSlot {
  public static final KEY = ExtensionKey<SimulationProjectBindingsRef>("simulation.project-bindings",
    raw -> raw as? SimulationProjectBindingsRef);

  public static function bind(session:DocumentSessionSurface, bindings:SimulationProjectBindings):Void
    session.extensions.set(KEY, SimulationProjectBindingsRef(bindings));

  public static function of(session:DocumentSessionSurface):Null<SimulationProjectBindings>
    return session.extensions.get(KEY)?.bindings;
}

/** `SimulationProjectHost` backed by `AssemblyDocumentSurface`, `MachineArtifactState`, and `SimulationProjectBindings`. */
class EditorSimulationProjectHost implements SimulationProjectHost {
  public function new(final session:AssemblyDocumentSurface, final bindings:SimulationProjectBindings) {}

  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return session.projectAssemblyDefinition;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get return session.projectAssemblyState;
  }
  public var projectPhysical:Null<AssemblyPhysicalData> {
    get return bindings.projectPhysical();
  }
  public var customMaterials:Array<MaterialDef> {
    get return bindings.customMaterials();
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
    get return session.extensions.get(SimulationHostServices.HOBBING_SCENARIO)?.currentScenario();
    set(value) {
      session.extensions.get(SimulationHostServices.HOBBING_SCENARIO)?.setCurrentScenario(value);
      return value;
    }
  }

  public function attachedContributorRecords():Array<AttachedDocumentRecord>
    return bindings.attachedContributorRecords();

  public function simulationScene():SimulationSceneHost
    return session.sceneSurface.extensions.get(SimulationHostServices.SCENE)
      ?? throw Exception("Scene is missing SimulationSceneHost");

  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();

  public function assemblyFaceDescriptorsFor(definitionId:String):Null<String>
    return bindings.assemblyFaceDescriptorsFor(definitionId);

  public function assemblyStateAt(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>):AssemblyState
    return bindings.assemblyStateAt(definition, record);

  public function assemblySceneId(occurrenceId:String):String return session.assemblySceneId(occurrenceId);

  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>>
    return bindings.assemblyPreviewCenter(definitionId);

  public function sessionProviders() return WorkbenchSessionProviders.collect(session.workbenches());
}
