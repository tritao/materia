package materia.robot.control;

import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeBlueprint;
import std.Int64;

/**
 * The controller logic of a pneumatic parallel gripper: its logical close command becomes short
 * pulses on the jaw cylinder's double-solenoid valve, which latches between them.
 */
class PneumaticGripperController {
  /** Coil pulse that shifts the latched spool. */
  public static inline final VALVE_PULSE_NS:Int = 40_000_000;

  final driver:DoubleSolenoidDriver;

  public function new(public final runtime:RobotRuntime, blueprint:RobotRuntimeBlueprint,
      public final commandChannel:String,
      graspSensor:String) {
    if (runtime == null || blueprint == null || commandChannel == null || commandChannel == "")
      throw "A pneumatic gripper controller needs a runtime and a logical command";
    final sensor = blueprint.sensorById(graspSensor);
    if (sensor == null || sensor.kind != "joint_switch" || sensor.joint < 0)
      throw 'Gripper feedback "$graspSensor" must be a joint switch';
    final drives =
      [for (drive in blueprint.cylinderDrives) if (drive.isPneumatic() && drive.joint == sensor.joint) drive];
    final retract = drives.length == 1 ? drives[0].channelB : null;
    if (retract == null) throw 'Gripper switch "$graspSensor" needs one double-solenoid cylinder on its jaw joint';
    driver = DoubleSolenoidDriver(drives[0].channelA, retract, VALVE_PULSE_NS);
  }

  /** Follow the logical command at owner time `nowNs`. */
  public function update(nowNs:Int64):Void {
    final close = switch runtime.channelValue(commandChannel) {
      case Digital(value): value;
      case _: throw 'Gripper command "$commandChannel" is not digital';
    };
    driver.update(runtime, close, nowNs);
  }

  /** The valve de-energized and latched where it is, nothing commanded. */
  public function reset():Void driver.reset(runtime);
}
