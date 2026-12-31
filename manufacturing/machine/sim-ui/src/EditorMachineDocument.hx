package materia.machine.sim.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.project.SessionContributorStore;
import app.core.project.AssemblyDocumentSurface;
import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.component.extensions.ExtensionCapability;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;

/** A document's assembly, plus the capabilities attached to it, as the machine and sensor panels see them. */
class EditorMachineDocument implements MachineDocumentSurface {
  public function new(final document:AssemblyDocumentSurface,
      final payloads:() -> Array<ExtensionCapability>) {}

  /** Session-lifetime slot, so panels that compare documents see one instance for each. */
  public static final KEY = ExtensionKey<EditorMachineDocument>("sim.machine-document",
    raw -> raw as? EditorMachineDocument);

  public static function of(document:AssemblyDocumentSurface):EditorMachineDocument
    return document.resources.getOrCreate(KEY, () -> EditorMachineDocument(document,
      () -> attachedTo(document)));

  static function attachedTo(document:AssemblyDocumentSurface):Array<ExtensionCapability> {
    final attached:Array<ExtensionCapability> = [];
    for (record in SessionContributorStore.recordsOf(document)) {
      if (record.payload != null) attached.push(record.payload);
    }
    return attached;
  }

  public var generation:Int {
    get return document.generation;
  }
  public var missions:Null<Array<SceneArtifactMission>> {
    get return MachineArtifactState.of(document).missions;
  }
  public var machineMotion:Null<SceneArtifactMachineMotion> {
    get return MachineArtifactState.of(document).machineMotion;
  }
  public var robotSensors:Array<SceneArtifactRobotSensor> {
    get return MachineArtifactState.of(document).robotSensors;
  }
  public var controllers:Array<SceneArtifactCellController> {
    get return MachineArtifactState.of(document).controllers;
  }
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return document.projectAssemblyDefinition;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get return document.projectAssemblyState;
  }
  public var liveAssemblyState:Null<AssemblyStateRecord> {
    get return document.liveAssemblyState;
  }

  public function attachedPayloads():Array<ExtensionCapability> return payloads();
  public function hasScriptOwnership():Bool return document.hasScriptOwnership();
  public function assemblyUnitMetres():Float return document.assemblyUnitMetres();
  public function assemblySceneId(occurrenceId:String):String return document.assemblySceneId(occurrenceId);
  public function saveCurrentPoseAsInitial():Bool return document.saveCurrentPoseAsInitial();
  public function initialJointCoordinate(id:String, fallback:Float):Float
    return document.initialJointCoordinate(id, fallback);
  public function assemblyJointIsDependent(jointId:String):Bool return document.assemblyJointIsDependent(jointId);
  public function setAssemblyJointCoordinate(jointId:String, value:Float):Bool
    return document.setAssemblyJointCoordinate(jointId, value);
  public function previewAssemblyJoints(values:Map<String, Float>):Void document.previewAssemblyJoints(values);
  public function beginAssemblyJointEdit(jointId:String):JointEditHandle
    return document.beginAssemblyJointEdit(jointId);
}
