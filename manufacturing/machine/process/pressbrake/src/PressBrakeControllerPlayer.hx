package materia.machine.process.pressbrake;

import materia.motion.event.EventValue;
import materia.process.pressbrake.PressBrakeInput;
import materia.process.pressbrake.PressBrakeOutputs;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionMember;
import materia.project.SceneArtifact.SceneArtifactPressBrake;
import nativekit.sim.SimSession;

/** The press cabinet's hosted controller program on the simulation clock, reading its wired request inputs. */
class PressBrakeControllerPlayer implements SessionMember {
  final machine:AssemblyPressBrakeMachine;
  final host:PressBrakeHost;
  public private(set) var outputs:Null<PressBrakeOutputs> = null;
  /** Last complete measured image submitted to the controller logic. */
  public private(set) var inputs:Null<PressBrakeInput> = null;
  public private(set) var failure:Null<String> = null;

  public function new(authored:SceneArtifactPressBrake,
      robot:AssemblyRobot,
      session:SimSession,
      requests:(String) -> Null<EventValue>) {
    machine = AssemblyPressBrakeMachine(authored, robot, session);
    host = PressBrakeHost(authored, machine, requests);
  }

  function observe():Void {
    outputs = host.outputs;
    inputs = host.inputs;
    failure = host.failure;
  }

  public function robotId():String return machine.assemblyRobot().robot.id();

  /** The assembly whose drives and measured switches this cabinet owns. */
  public function assemblyRobot():AssemblyRobot return machine.assemblyRobot();

  public function feed():Void {
    host.feed();
    observe();
  }

  public function beforeReset():Void host.beforeReset();

  public function reset():Void {
    machine.reset();
    host.reset();
    observe();
  }

  public function present():Void {}

  /** Retiring stops what runs, as before a reset. */
  public function dispose(?releases:Array<() -> Void>):Void beforeReset();
}
