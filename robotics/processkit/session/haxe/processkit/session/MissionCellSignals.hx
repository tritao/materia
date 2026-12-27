package processkit.session;

import cnckit.controller.RobotCellAlarm;
import cnckit.controller.RobotInterfaceAlarm;
import cnckit.controller.RobotInterfaceAlarm.RobotInterfaceAlarms;
import cnckit.controller.RobotInterfaceChannels;
import cnckit.controller.RobotInterfaceClient;
import motionkit.event.EventValue;

/**
 * A mission robot's view of the cell's wires: the outputs it owns (all switched off together when the mission
 * stops), the inputs wired to it from other cabinets, its own field sensors, and the machine alarm a CNC reports.
 */
class MissionCellSignals {
  final robot:AssemblyRobot;
  final wiredInput:Null<(String) -> Null<EventValue>>;
  final output:Null<(String, Bool) -> Void>;
  final valueOutput:Null<(String, EventValue) -> Void>;
  var energized = new Map<String, Bool>();

  public function new(robot:AssemblyRobot,
      ?wiredInput:(String) -> Null<EventValue>,
      ?output:(String, Bool) -> Void,
      ?valueOutput:(String, EventValue) -> Void) {
    this.robot = robot;
    this.wiredInput = wiredInput;
    this.output = output;
    this.valueOutput = valueOutput;
  }

  /** Typed cell-output writer when the cell has a wired signal bus. */
  public function valueWriter():Null<(String, EventValue) -> Void> return valueOutput;

  /** Whether this robot has a wired cell-input bus. */
  public function hasWiredInput():Bool return wiredInput != null;

  /** Writes an output the robot's cabinet owns. */
  public function write(name:String, value:Bool):Void {
    var writer = output;
    if (writer == null) throw "Signal mission step has no cell output bus";
    writer(name, value);
    if (value) energized.set(name, true) else energized.remove(name);
  }

  /** A wire from another cabinet, or null when none carries `name`. */
  public function wired(name:String):Null<EventValue> {
    var read = wiredInput;
    return read == null ? null : read(name);
  }

  /** A wire from another cabinet first, then this robot's own field sensors. */
  public function read(name:String):Null<EventValue> {
    var value = wired(name);
    if (value != null) return value;
    var sensors = robot.runtime.snapshot().sensors;
    for (index in 0...sensors.length) {
      var frame = sensors.get(index);
      if (frame.sensorId == name && frame.values.length > 0) return EventValue.Digital(frame.values.get(0) >= 0.5);
    }
    return null;
  }

  /** Switches off every output the mission energized. */
  public function deenergize():Void {
    var writer = output;
    if (writer != null) {
      for (name in energized.keys()) {
        try writer(name, false) catch (_:Exception) {
          // Best-effort de-energize for each output so remaining outputs still turn off.
        }
      }
    }
    energized = new Map<String, Bool>();
  }

  /** Whether a CNC wired to this robot reports an alarm. */
  public function machineAlarmed():Bool return switch wired(RobotInterfaceChannels.ALARM) {
    case Digital(on): on;
    case _: false;
  };

  /**
   * The CNC's alarm as the robot's cell alarm, read from its four alarm-code wires, or null when it reports none. A code
   * that names no alarm is a CNC alarm.
   */
  public function machineAlarm():Null<{alarm:RobotCellAlarm, name:String}> {
    if (!machineAlarmed()) return null;
    var code = 0, valid = true;
    var bits = RobotInterfaceChannels.alarmCodeBits();
    for (index in 0...bits.length) {
      switch wired(bits[index]) {
        case Digital(on): if (on) code |= 1 << index;
        case _: valid = false;
      }
    }
    if (!valid || !RobotInterfaceAlarms.known(code))
      return {alarm: RobotCellAlarm.CncAlarm, name: "with an invalid code"};
    var alarm:RobotInterfaceAlarm = code;
    var partPresent = switch wired(RobotInterfaceChannels.PART_PRESENT) {
      case Digital(on): on;
      case _: false;
    };
    return {alarm: RobotInterfaceClient.alarmFor(alarm, partPresent), name: '$alarm'};
  }
}
