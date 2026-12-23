package machinekit.process.pressbrake;

import materia.project.SceneArtifact.SceneArtifactPressBrake;
import motionkit.event.EventValue;
import nativekit.sim.SimSession;
import processkit.pressbrake.PressBrakeInput;
import processkit.pressbrake.PressBrakeOutputs;
import processkit.session.AssemblyRobot;
import processkit.session.SessionMember;

/** The press cabinet's hosted controller program on the simulation clock, reading its wired request inputs. */
class PressBrakeControllerPlayer implements SessionMember {
  final machine:AssemblyPressBrakeMachine;
  final host:PressBrakeHost;
  public var outputs(default, null):Null<PressBrakeOutputs> = null;
  /** Last complete measured image submitted to the controller logic. */
  public var inputs(default, null):Null<PressBrakeInput> = null;
  public var failure(default, null):Null<String> = null;

  public function new(authored:SceneArtifactPressBrake,
      robot:AssemblyRobot,
      session:SimSession,
      requests:String->Null<EventValue>) {
    machine = new AssemblyPressBrakeMachine(authored, robot, session);
    host = new PressBrakeHost(authored, machine, requests);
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
  public function dispose(?releases:Array<Void->Void>):Void beforeReset();
}
