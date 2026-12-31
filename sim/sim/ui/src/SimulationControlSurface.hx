package materia.sim.ui;

import materia.sim.SimSession;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SessionMembers;
import std.Int64;

/** Minimal simulation presentation frame summary read by telemetry panels. */
interface SimulationFrameSummary {
  public final revision:Int;
  public final fidelity:SimulationFidelity;
  public final simulationTime:Float;
}

/** The simulation lifecycle and controls read by the transport commands and the simulation panels. */
interface SimulationControlSurface extends SessionMembers {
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
}
