package materia.sim.ui;

import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import haxeon.ui.core.View;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.component.extensions.ExtensionCapability;
import materia.process.session.SessionMembers;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.robot.world.RobotWorld;
import materia.sim.SimSession;
import materia.sim.SimulationFidelity;
import std.Int64;
import std.collections.ReadonlyArray;

/** Minimal simulation presentation frame summary read by telemetry panels. */
interface SimulationFrameSummary {
  public final revision:Int;
  public final fidelity:SimulationFidelity;
  public final simulationTime:Float;
}

/**
 * Minimal simulation lifecycle and control surface read by machine runtime panels.
 * Implemented directly by `app.simulation.ApplicationSimulation` without adapter wrappers.
 */
interface SimulationControlSurface extends SessionMembers {
  public final world:RobotWorld;
  public private(set) var appliedRevision:Int;
  public private(set) var backend:Int;
  public private(set) var appliedFidelity:SimulationFidelity;
  public private(set) var error:Null<String>;
  public private(set) var collisionWarnings:Array<String>;

  public function isActive():Bool;
  public function isRunning():Bool;
  public function start():Void;
  public function stop():Void;
  public function step(?timestampNs:Int64):Void;
  public function reset():Bool;
  public function emergencyStop():Bool;
  public function setFidelity(value:SimulationFidelity):Bool;
  public function setBackend(value:Int):Bool;
  public function userBackendName():String;
  public function fidelityLabel():String;
  @:borrowed public function activeSession():Null<SimSession>;
  public function control(action:() -> Void):Void;
  public function canRetryFailedStep():Bool;
  public function retryFailedStep():Bool;
  public function restartToolpath(line:Int):Bool;
  public function simulatedRobotIds():ReadonlyArray<String>;
}

/**
 * Live joint-coordinate preview handle that records only the final position on commit.
 * Implemented directly by `app.project.ProjectJointEdit` without adapter wrappers.
 */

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
  public var hobbingScenario:Null<String> {
    get;
    set;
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
