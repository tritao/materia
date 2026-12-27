package toolpathkit.motion;

import RobotKitRuntime;
import cnckit.controller.RobotInterface;
import cnckit.controller.RobotInterfaceAlarm;
import cnckit.controller.RobotInterfaceChannels;
import cnckit.controller.RobotInterfaceInput;
import cnckit.controller.RobotInterfaceOutputs;
import cnckit.controller.RobotInterfaceRole;
import motionkit.event.EventValue;
import processkit.session.AssemblyRobot;
import robotkit.control.DoubleSolenoidDriver;
import robotkit.execution.ProcessEventValue;
import std.Int64;

private typedef InterfaceSensorIds = {
  doorOpen:String,
  doorClosed:String,
  viseOpen:String,
  viseClamped:String,
  presence:String,
  robotZone:String,
  airPressure:String
};

/**
 * Owns the robot-tended CNC machine's interlock PLC state, solenoid valve
 * drivers, and cell-signal I/O handshakes.
 */
@:allow(toolpathkit.motion)
class CncRobotInterfaceBridge {
  static final INTERFACE_ALARM_CODE_BITS = RobotInterfaceChannels.alarmCodeBits();

  var robotInterface:RobotInterface;
  final alarmCodeChannel:String;
  final doorValve:DoubleSolenoidDriver;
  final viseValve:DoubleSolenoidDriver;
  final sensorIds:InterfaceSensorIds;
  var lastOutputs:Null<RobotInterfaceOutputs> = null;
  var lastSafety:Int = RobotKitRuntimeConstants.RK_SAFETY_READY;
  var alarm:RobotInterfaceAlarm = RobotInterfaceAlarm.None;
  var robotInZone:Bool = false;
  var startRequested = false;
  var pendingToolChange = false;

  function new(alarmCodeChannel:String,
      doorValve:DoubleSolenoidDriver,
      viseValve:DoubleSolenoidDriver,
      sensorIds:InterfaceSensorIds) {
    this.robotInterface = new RobotInterface();
    this.alarmCodeChannel = alarmCodeChannel;
    this.doorValve = doorValve;
    this.viseValve = viseValve;
    this.sensorIds = sensorIds;
  }

  static function bind(robot:AssemblyRobot,
      job:CncJob,
      cellInput:Null<(String) -> Null<EventValue>>):CncRobotInterfaceBridge {
    if (job.controllerId == null
      || cellInput == null) {
      throw "A robot-tended CNC job needs controller ownership and cell signals";
    }
    function hasSensor(id:String):Bool {
      for (candidate in robot.blueprint.sensors) {
        if (candidate.id == id) return true;
      }
      return false;
    }
    function sensor(role:RobotInterfaceRole):robotkit.model.Sensor {
      var found = [for (candidate in robot.model.sensors) if (candidate.role == role) candidate];
      if (found.length != 1)
        throw 'Robot-tended CNC machine needs one "$role" interlock sensor, found ${found.length}';
      if (!hasSensor(found[0].id)) throw 'Robot-tended CNC machine has no live "$role" sensor';
      return found[0];
    }
    function observed(role:RobotInterfaceRole):String {
      var joint = sensor(role).joint;
      if (joint == null) throw 'The "$role" switch observes no joint';
      return joint;
    }
    var door = CncProgramCompilerSupport.pneumaticDriveFor(robot, observed(DoorOpen));
    var vise = CncProgramCompilerSupport.pneumaticDriveFor(robot, observed(ViseClamped));
    if (observed(DoorClosed) != observed(DoorOpen)
      || observed(ViseOpen) != observed(ViseClamped)) {
      throw "Each drive's two switches must observe its one joint";
    }
    var doorB = door.channelB, viseB = vise.channelB;
    if (doorB == null || viseB == null) throw "The door and vise need double-solenoid cylinder outputs";
    return new CncRobotInterfaceBridge(RobotInterfaceChannels.alarmCodeChannel(job.channelScope),
      new DoubleSolenoidDriver(door.channelA, doorB),
      new DoubleSolenoidDriver(vise.channelA, viseB),
      {
        doorOpen: sensor(DoorOpen).id,
        doorClosed: sensor(DoorClosed).id,
        viseOpen: sensor(ViseOpen).id,
        viseClamped: sensor(ViseClamped).id,
        presence: sensor(PartPresent).id,
        robotZone: sensor(RobotZone).id,
        airPressure: sensor(AirPressureOk).id
      });
  }

  function update(robot:AssemblyRobot,
      cellInput:Null<(String) -> Null<EventValue>>,
      fixedTimestep:Float,
      simulationTime:Float,
      spindleStopped:Bool,
      axesAtLoad:Bool,
      passFinished:Bool,
      motionRunning:Bool,
      holdMotion:() -> Void):Void {
    var state = robot.robot.snapshot();
    // A safety stop clears native outputs independently of this cabinet's
    // cached logic image. Republish the current image once reset is ready.
    if (state.safety == RobotKitRuntimeConstants.RK_SAFETY_READY
      && lastSafety != state.safety) {
      lastOutputs = null;
    }
    lastSafety = state.safety;
    var sensors = state.sensors;
    function readSensor(id:String):Bool {
      for (index in 0...sensors.length) {
        var frame = sensors.get(index);
        if (frame.sensorId == id) return frame.values.length > 0 && frame.values.get(0) >= 0.5;
      }
      return false;
    }
    robotInZone = readSensor(sensorIds.robotZone);
    var input = new RobotInterfaceInput(
      cellDigital(cellInput, RobotInterfaceChannels.REQUEST_DOOR_OPEN),
      cellDigital(cellInput, RobotInterfaceChannels.REQUEST_DOOR_CLOSE),
      cellDigital(cellInput, RobotInterfaceChannels.REQUEST_CLAMP),
      cellDigital(cellInput, RobotInterfaceChannels.REQUEST_UNCLAMP),
      cellDigital(cellInput, RobotInterfaceChannels.CYCLE_START),
      // The robot is clear when the machine's own zone scanner sees no robot body in its zone.
      !robotInZone,
      cellDigital(cellInput, RobotInterfaceChannels.FAULT_RESET),
      readSensor(sensorIds.doorOpen),
      readSensor(sensorIds.doorClosed),
      readSensor(sensorIds.viseClamped),
      readSensor(sensorIds.viseOpen),
      readSensor(sensorIds.presence),
      spindleStopped,
      axesAtLoad,
      passFinished,
      pendingToolChange,
      readSensor(sensorIds.airPressure)
    );
    var outputs = robotInterface.update(input, fixedTimestep);
    alarm = outputs.alarm;
    if (outputs.startCycle) startRequested = true;
    if (outputs.holdCycle && motionRunning) holdMotion();
    // Native safety owns the safe output image until it is ready again.
    if (state.safety == RobotKitRuntimeConstants.RK_SAFETY_READY) {
      writeDigital(robot.runtime, RobotInterfaceChannels.CNC_READY, outputs.ready);
      writeDigital(robot.runtime, RobotInterfaceChannels.DOOR_OPEN, outputs.doorOpen);
      writeDigital(robot.runtime, RobotInterfaceChannels.DOOR_CLOSED, outputs.doorClosed);
      writeDigital(robot.runtime, RobotInterfaceChannels.CLAMPED, outputs.clamped);
      writeDigital(robot.runtime, RobotInterfaceChannels.UNCLAMPED, outputs.unclamped);
      writeDigital(robot.runtime, RobotInterfaceChannels.PART_PRESENT, outputs.partPresent);
      writeDigital(robot.runtime, RobotInterfaceChannels.IN_CYCLE, outputs.inCycle);
      writeDigital(robot.runtime, RobotInterfaceChannels.CYCLE_COMPLETE, outputs.cycleComplete);
      writeDigital(robot.runtime, RobotInterfaceChannels.ALARM, outputs.alarm != RobotInterfaceAlarm.None);
      var alarmCode:Int = outputs.alarm;
      var previousAlarmCode:Int = lastOutputs?.alarm ?? -1;
      for (index in 0...INTERFACE_ALARM_CODE_BITS.length) {
        var mask = 1 << index;
        if (previousAlarmCode < 0 || (previousAlarmCode & mask) != (alarmCode & mask))
          robot.runtime.writeDigitalOutput(INTERFACE_ALARM_CODE_BITS[index], (alarmCode & mask) != 0);
      }
      robot.runtime.writeOutput(alarmCodeChannel, ProcessEventValue.Analog(outputs.alarm));
    }
    var now = Int64.fromFloat(simulationTime * 1e9);
    doorValve.update(robot.runtime, outputs.doorCoilA ? true : outputs.doorCoilB ? false : null, now);
    viseValve.update(robot.runtime, outputs.viseCoilA ? true : outputs.viseCoilB ? false : null, now);
    lastOutputs = outputs;
  }

  function writeDigital(runtime:robotkit.runtime.RobotRuntime, channel:String, value:Bool):Void {
    var prior = lastOutputs;
    var unchanged = if (prior == null) false else switch channel {
      case RobotInterfaceChannels.CNC_READY:
        prior.ready == value;
      case RobotInterfaceChannels.DOOR_OPEN:
        prior.doorOpen == value;
      case RobotInterfaceChannels.DOOR_CLOSED:
        prior.doorClosed == value;
      case RobotInterfaceChannels.CLAMPED:
        prior.clamped == value;
      case RobotInterfaceChannels.UNCLAMPED:
        prior.unclamped == value;
      case RobotInterfaceChannels.PART_PRESENT:
        prior.partPresent == value;
      case RobotInterfaceChannels.IN_CYCLE:
        prior.inCycle == value;
      case RobotInterfaceChannels.CYCLE_COMPLETE:
        prior.cycleComplete == value;
      case RobotInterfaceChannels.ALARM:
        (prior.alarm != RobotInterfaceAlarm.None) == value;
      default:
        false;
    };
    if (!unchanged) runtime.writeDigitalOutput(channel, value);
  }

  static function cellDigital(cellInput:Null<(String) -> Null<EventValue>>, channel:String):Bool {
    if (cellInput == null) return false;
    return switch cellInput(channel) {
      case Digital(value):
        value;
      case _:
        false;
    };
  }

  /** A held cut may restart inside the enclosure, with the work still clamped. */
  function restartInterlocksReady(robot:AssemblyRobot):Bool {
    var sensors = robot.robot.snapshot().sensors;
    function matches(id:String, expected:Bool):Bool {
      for (index in 0...sensors.length) {
        var frame = sensors.get(index);
        if (frame.sensorId == id && frame.values.length > 0
          && Int64.compare(frame.sequence, Int64.ofInt(0)) > 0) {
          return frame.values.get(0) == (expected ? 1.0 : 0.0);
        }
      }
      return false;
    }
    return matches(sensorIds.doorClosed, true) && matches(sensorIds.viseClamped, true)
      && matches(sensorIds.presence, true) && matches(sensorIds.airPressure, true)
      && matches(sensorIds.robotZone, false);
  }

  function reset(runtime:robotkit.runtime.RobotRuntime):Void {
    startRequested = false;
    pendingToolChange = false;
    lastOutputs = null;
    doorValve.reset(runtime);
    viseValve.reset(runtime);
    robotInterface = new RobotInterface();
    alarm = RobotInterfaceAlarm.None;
  }
}
