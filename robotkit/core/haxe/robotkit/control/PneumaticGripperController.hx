package robotkit.control;

import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import std.Int64;

/**
 * The controller logic of a pneumatic parallel gripper: its logical close command becomes short
 * pulses on the jaw cylinder's double-solenoid valve, which latches between them.
 */
class PneumaticGripperController {
  /** Coil pulse that shifts the latched spool. */
  public static inline var VALVE_PULSE_NS:Int = 40_000_000;

  public final runtime:RobotRuntime;
  public final commandChannel:String;
  final driver:DoubleSolenoidDriver;

  public function new(runtime:RobotRuntime, blueprint:RobotRuntimeBlueprint, commandChannel:String,
      graspSensor:String) {
    if (runtime == null || blueprint == null || commandChannel == null || commandChannel.length == 0)
      throw "A pneumatic gripper controller needs a runtime and a logical command";
    var sensor = blueprint.sensorById(graspSensor);
    if (sensor == null || sensor.kind != "joint_switch" || sensor.joint < 0)
      throw 'Gripper feedback "$graspSensor" must be a joint switch';
    var drives =
      [for (drive in blueprint.cylinderDrives) if (drive.isPneumatic() && drive.joint == sensor.joint) drive];
    var retract = drives.length == 1 ? drives[0].channelB : null;
    if (retract == null) throw 'Gripper switch "$graspSensor" needs one double-solenoid cylinder on its jaw joint';
    this.runtime = runtime;
    this.commandChannel = commandChannel;
    driver = new DoubleSolenoidDriver(drives[0].channelA, retract, VALVE_PULSE_NS);
  }

  /** Follow the logical command at owner time `nowNs`. */
  public function update(nowNs:Int64):Void {
    var close = switch runtime.channelValue(commandChannel) {
      case Digital(value): value;
      case _: throw 'Gripper command "$commandChannel" is not digital';
    };
    driver.update(runtime, close, nowNs);
  }

  /** The valve de-energized and latched where it is, nothing commanded. */
  public function reset():Void driver.reset(runtime);
}
