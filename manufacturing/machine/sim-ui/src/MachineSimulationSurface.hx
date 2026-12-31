package materia.machine.sim.ui;

import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import haxeon.ui.core.View;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.component.extensions.ExtensionCapability;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.robot.world.RobotWorld;
import materia.sim.runtime.SessionMembers;
import materia.sim.ui.SimulationControlSurface;
import std.collections.ReadonlyArray;

/**
 * The simulation controls plus the robots and toolpaths the machine panels drive.
 * Implemented directly by `ApplicationSimulation` without adapter wrappers.
 */
interface MachineSimulationSurface extends SimulationControlSurface {
  public final world:RobotWorld;
  public function restartToolpath(line:Int):Bool;
  public function simulatedRobotIds():ReadonlyArray<String>;
}

/**
 * Minimal document surface read by machine control, CNC, mission, sensor, and guard panels.
 * Implemented directly by `app.project.ProjectDocumentSession` without adapter wrappers.
 */
interface MachineDocumentSurface {
  public var generation:Int {
    get;
  }
  public var missions:Null<Array<SceneArtifactMission>> {
    get;
  }
  public var machineMotion:Null<SceneArtifactMachineMotion> {
    get;
  }
  public var robotSensors:Array<SceneArtifactRobotSensor> {
    get;
  }
  public var controllers:Array<SceneArtifactCellController> {
    get;
  }
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get;
  }
  public var liveAssemblyState:Null<AssemblyStateRecord> {
    get;
  }

  public function attachedPayloads():Array<ExtensionCapability>;
  public function hasScriptOwnership():Bool;
  public function assemblyUnitMetres():Float;
  public function assemblySceneId(occurrenceId:String):String;
  public function saveCurrentPoseAsInitial():Bool;
  public function initialJointCoordinate(id:String, fallback:Float):Float;
  public function assemblyJointIsDependent(jointId:String):Bool;
  public function setAssemblyJointCoordinate(jointId:String, value:Float):Bool;
  public function previewAssemblyJoints(values:Map<String, Float>):Void;
  public function beginAssemblyJointEdit(jointId:String):JointEditHandle;
}

/**
 * Optional machine-specific process report (e.g. gear hobbing inspection) that plugs into `CncPanel`
 * without coupling `materia-machine-ui` to concrete machine packages.
 */
interface MachineProcessReport {
  /** Sample live session members; return true when this report is active for the current session. */
  public function update(members:SessionMembers):Bool;

  /** Build the report view when active. */
  public function build():View;
}
