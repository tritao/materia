package machinekit.ui;

import haxeon.ui.core.View;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactPrinting;
import nativekit.sim.SimulationFidelity;
import processkit.foam.WireCutJob;
import processkit.session.SessionMembers;
import robotkit.world.RobotWorld;
import std.collections.ReadonlyArray;
import toolpathkit.motion.CncJob;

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
  public function isActive():Bool;
  public function isRunning():Bool;
  public function start():Void;
  public function reset():Bool;
  public function control(action:() -> Void):Void;
  public function retryFailedStep():Bool;
  public function restartToolpath(line:Int):Bool;
  public function simulatedRobotIds():ReadonlyArray<String>;
}

/**
 * Minimal document surface read by machine control, CNC, mission, and guard panels.
 * Implemented directly by `app.project.ProjectDocumentSession` without adapter wrappers.
 */
interface MachineDocumentSurface {
  public private(set) var generation:Int;
  public private(set) var cncJob:Null<CncJob>;
  public private(set) var printJob:Null<SceneArtifactPrinting>;
  public private(set) var wireJob:Null<WireCutJob>;
  public private(set) var missions:Null<Array<SceneArtifactMission>>;
  public private(set) var machineMotion:Null<SceneArtifactMachineMotion>;
  public var hobbingScenario:Null<String>;
  public private(set) var projectAssemblyDefinition:Null<AssemblyDefinition>;
  public private(set) var projectAssemblyState:Null<AssemblyStateRecord>;
  public var liveAssemblyState:Null<AssemblyStateRecord> {
    get;
  }

  public function hasScriptOwnership():Bool;
  public function assemblyUnitMetres():Float;
  public function initialJointCoordinate(id:String, fallback:Float):Float;
  public function assemblyJointIsDependent(jointId:String):Bool;
  public function setAssemblyJointCoordinate(jointId:String, value:Float):Bool;
  public function previewAssemblyJoints(values:Map<String, Float>):Void;
}

/**
 * Optional machine-specific process report (e.g. gear hobbing inspection) that plugs into `CncPanel`
 * without coupling `machinekit-ui` to concrete machine packages.
 */
interface MachineProcessReport {
  /** Sample live session members; return true when this report is active for the current session. */
  public function update(members:SessionMembers):Bool;

  /** Build the report view when active. */
  public function build():View;
}
