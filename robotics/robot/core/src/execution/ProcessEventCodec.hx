package materia.robot.execution;

import RobotKitRuntime;
import std.text.StringBuilder;

/** ASCII ABI encoding shared by plan submission, blueprint and event polling. */
class ProcessEventCodec {
  public static function validateId(value:String):Void {
    if (value == null) throw "Process channel ID must fit the runtime ABI";
    final bytes = value.utf8Bytes();
    if (bytes.length == 0
      || bytes.length >= RobotKitRuntimeConstants.RK_PROCESS_CHANNEL_ID_BYTES) {
      throw "Process channel ID must fit the runtime ABI";
    }
    for (i in 0...bytes.length) {
      final code = bytes.get(i);
      if (code <= ' '.code || code > '~'.code) throw "Process channel ID must be printable ASCII";
    }
  }

  public static function validateValue(value:ProcessEventValue):Void {
    if (value == null) throw "Process event needs a value";
    switch value {
      case Digital(_):
      case Analog(number):
        if (!Math.isFinite(number)) throw "Process analog value must be finite";
      case Process(command, argument):
        if (command == null || !Math.isFinite(argument)) throw "Invalid process command";
        final bytes = command.utf8Bytes();
        if (bytes.length == 0 || bytes.length >= RobotKitRuntimeConstants.RK_PROCESS_COMMAND_BYTES)
          throw "Invalid process command";
        for (i in 0...bytes.length) {
          final code = bytes.get(i);
          if (code <= ' '.code || code > '~'.code) throw "Process command must be printable ASCII";
        }
    }
  }

  public static function encode(value:ProcessEventValue):rk_event_value {
    validateValue(value);
    final result = new rk_event_value();
    switch value {
      case Digital(enabled):
        result.set_kind(RobotKitRuntimeConstants.RK_EVENT_DIGITAL);
        result.set_digital(enabled ? 1 : 0);
      case Analog(number):
        result.set_kind(RobotKitRuntimeConstants.RK_EVENT_ANALOG);
        result.set_analog(number);
      case Process(command, argument):
        result.set_kind(RobotKitRuntimeConstants.RK_EVENT_PROCESS);
        final bytes = command.utf8Bytes();
        for (i in 0...bytes.length) result.set_command(i, bytes.get(i));
        result.set_argument(argument);
    }
    return result;
  }

  public static function decode(value:rk_event_value):ProcessEventValue {
    return switch value.get_kind() {
      case RobotKitRuntimeConstants.RK_EVENT_DIGITAL:
        ProcessEventValue.Digital(value.get_digital() != 0);
      case RobotKitRuntimeConstants.RK_EVENT_ANALOG:
        ProcessEventValue.Analog(value.get_analog());
      case RobotKitRuntimeConstants.RK_EVENT_PROCESS:
        ProcessEventValue.Process(readCommand(value), value.get_argument());
      default:
        throw "Unknown runtime process value";
    };
  }

  public static function readChannel(value:rk_event_record):String {
    final result = StringBuilder();
    for (i in 0...RobotKitRuntimeConstants.RK_PROCESS_CHANNEL_ID_BYTES) {
      final code = value.get_channel(i);
      if (code == 0) break;
      result.appendChar(code);
    }
    return result.toString();
  }

  static function readCommand(value:rk_event_value):String {
    final result = StringBuilder();
    for (i in 0...RobotKitRuntimeConstants.RK_PROCESS_COMMAND_BYTES) {
      final code = value.get_command(i);
      if (code == 0) break;
      result.appendChar(code);
    }
    return result.toString();
  }
}
