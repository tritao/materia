package materia.machine.process.pressbrake;

import RobotKitRuntime;
import materia.machine.process.pressbrake.PressBrakeMachine.PressAxis;
import materia.machine.process.pressbrake.PressBrakeMachine.PressAxisTarget;
import materia.machine.process.program.MachineProgramPlayer;
import materia.motion.event.EventValue;
import materia.process.session.AssemblyRobot;
import materia.project.SceneArtifact.SceneArtifactPressBrake;
import materia.robot.execution.ProcessEventValue;
import materia.robot.runtime.RobotRuntimeCylinderDriveBlueprint;
import nativekit.sim.SimSession;
import std.Int64;

/** A simulated assembly's press through its joints, measured switches, hydraulic ram and axis drives. */
class AssemblyPressBrakeMachine implements PressBrakeMachine {
  final ram:Int;
  final axes:Map<PressAxis, String> = [];
  final cylinders:Array<RobotRuntimeCylinderDriveBlueprint> = [];
  var move:Null<MachineProgramPlayer> = null;
  var measured:Null<materia.robot.core.RobotSnapshot> = null;

  public function new(authored:SceneArtifactPressBrake, final robot:AssemblyRobot, final session:SimSession) {
    ram = joint(authored.ramJoint);
    axes.set(Depth, authored.depthAxis);
    axes.set(GaugeX, authored.gaugeX);
    final gaugeR = authored.gaugeR;
    if (gaugeR != null) axes.set(GaugeR, gaugeR);
    for (id in axes) {
      joint(id);
    }
    for (drive in robot.blueprint.cylinderDrives) {
      final followsRam = [
        for (coupling in robot.blueprint.couplings) if (coupling.leader == ram && coupling.follower == drive.joint)
          coupling
      ].length > 0;
      if (drive.control == materia.robot.runtime.CylinderControl.FlowLimited && (drive.joint == ram || followsRam))
        cylinders.push(drive);
    }
    if (cylinders.length == 0 || [for (drive in cylinders) if (drive.joint == ram) drive].length != 1)
      throw "Press controller needs its hydraulic ram binding";
    for (drive in cylinders) {
      if (drive.channelB == null || drive.channelA != cylinders[0].channelA || drive.channelB != cylinders[0].channelB
        || drive.extendSign != 1) {
        throw "Press controller needs one shared closed-centre valve and downward-positive ram travel";
      }
      if (drive.joint != ram && [
        for (coupling in robot.blueprint.couplings) if (coupling.leader == ram && coupling.follower == drive.joint
          && coupling.ratio == 1 && coupling.offset == 0) coupling
      ].length != 1) {
        throw "Stop-controlled press cylinders must follow the measured ram";
      }
    }
    for (id in [authored.topSwitch].concat(authored.fingerSwitches)) {
      if ([for (sensor in robot.blueprint.sensors) if (sensor.id == id && sensor.kind == "joint_switch") sensor].length
        != 1) {
        throw 'Press controller lost measured switch "$id"';
      }
    }
  }

  function joint(id:String):Int {
    for (i in 0...robot.model.joints.length) {
      if (robot.model.joints[i].id == id) return i;
    }
    throw 'Press controller lost joint "$id"';
  }

  function axisJoint(axis:PressAxis):Int {
    final id = axes.get(axis);
    if (id == null) throw 'Press has no $axis axis';
    return joint(id);
  }

  /** The assembly whose drives and measured switches this cabinet owns. */
  public function assemblyRobot():AssemblyRobot return robot;

  public function sample():Void measured = robot.robot.snapshot();

  function snapshot():materia.robot.core.RobotSnapshot {
    final value = measured;
    if (value == null) throw "Press machine has no measured sample";
    return value;
  }

  public function runtimeFault():Null<String> {
    final current = snapshot();
    return current.faultCode != 0 || current.safety != RobotKitRuntimeConstants.RK_SAFETY_READY
      ? 'fault ${current.faultCode}, safety ${current.safety}' : null;
  }

  public function hasGaugeR():Bool return axes.exists(GaugeR);
  public function ramTravelMm():Float return snapshot().positions.get(ram) * 1000;
  public function ramVelocityMmPerSecond():Float return snapshot().velocities.get(ram) * 1000;

  public function ramReturnSpeedMmPerSecond():Float {
    for (drive in cylinders) {
      if (drive.joint == ram) return drive.returnSpeed * 1000;
    }
    throw "Press machine lost its primary ram cylinder";
  }

  public function sampleSequence():Int64 return snapshot().sourceSequence;
  public function axisMm(axis:PressAxis):Float return snapshot().positions.get(axisJoint(axis)) * 1000;
  public function axisLowerMm(axis:PressAxis):Float return robot.model.joints[axisJoint(axis)].limits.lower * 1000;
  public function axisUpperMm(axis:PressAxis):Float return robot.model.joints[axisJoint(axis)].limits.upper * 1000;
  public function strokeMm():Float return cylinders[0].stroke * 1000;

  public function switchClosed(id:String):Null<Bool> {
    final current = snapshot();
    for (i in 0...current.sensors.length) {
      final frame = current.sensors.get(i);
      if (frame.sensorId == id)
        return frame.values.length == 1 && Math.isFinite(frame.values.get(0)) ? frame.values.get(0) >= 0.5 : null;
    }
    return null;
  }

  public function closingForceN():Float {
    final current = snapshot();
    var force = 0.0;
    for (cylinder in cylinders) force += current.efforts.get(cylinder.joint) * cylinder.extendSign;
    return force;
  }

  public function drainEvents():Bool return !robot.runtime.pollEvents().overflow;

  public function moveAxes(targets:Array<PressAxisTarget>, toleranceMm:Float):Void {
    final axisIds:Array<String> = [];
    for (target in targets) {
      final id = axes.get(target.axis);
      if (id == null) throw 'Press has no ${target.axis} axis';
      axisIds.push(id);
    }
    move = MachineProgramPlayer({
      axes: axisIds,
      waypoints: [[for (target in targets) target.mm * 0.001]],
      loop: false,
      positionTolerance: toleranceMm * 0.001
    }, robot, session);
  }

  public function feedAxes():Null<String> {
    final active = move;
    if (active == null) return null;
    active.feed();
    return active.failure;
  }

  public function axesReached():Bool {
    final active = move;
    return active != null && active.passes > 0;
  }

  public function axesRunning():Bool {
    final active = move;
    return active != null && active.motion.running;
  }

  public function stop():Void {
    final active = move;
    active?.beforeReset();
    robot.robot.stop(materia.robot.core.StopMode.Normal);
  }

  public function setValves(extend:Bool, retract:Bool):Void {
    robot.runtime.writeDigitalOutput(cylinders[0].channelA, extend);
    final channelB = cylinders[0].channelB;
    if (channelB == null) throw "Press return coil disappeared";
    robot.runtime.writeDigitalOutput(channelB, retract);
  }

  public function writeOutput(channel:String, value:EventValue):Void {
    switch value {
      case Digital(on):
        robot.runtime.writeDigitalOutput(channel, on);
      case Analog(number):
        robot.runtime.writeOutput(channel, ProcessEventValue.Analog(number));
      case Process(_, _):
        throw 'Press output "$channel" must be digital or analog';
    }
  }

  public function simulationTime():Float return session.simulationTime();
  public function timestep():Float return session.fixedTimestep();

  /** Forget the axis move after a session reset. */
  public function reset():Void {
    move = null;
    measured = null;
  }
}
