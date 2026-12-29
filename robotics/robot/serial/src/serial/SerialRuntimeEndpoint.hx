package materia.robot.serial;
import RobotKitRuntime;
import materia.robot.core.HexDigits;
import materia.robot.device.DeviceBinding;
import materia.robot.runtime.NativeRuntimeEndpoint;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RuntimeEndpoint;
/** Optional serial link baud rate and timeout/clock-sync bounds. */
typedef SerialLinkOptions = {
  ?baud:Int,
  ?linkLossTimeoutNs:Int64,
  ?clockSyncBoundNs:Int64
}

/** Factory for a serial generation-6 endpoint; transport selection stays outside RobotRuntime. */
class SerialRuntimeEndpoint {
  /**
   * Creates a serial runtime for the board `controllerHex` (its 32-digit unique id) wired as
   * `binding` says, within an SI-unit error budget. The blueprint should be compiled from the
   * binding's model so its limits are the device's. The board must be that controller and agree
   * with the configuration, or this throws with the device's reason on stderr.
   */
  public static function create(blueprint:RobotRuntimeBlueprint,
      devicePath:String,
      controllerHex:String,
      binding:DeviceBinding,
      maxTargetError:Float,
      ?options:SerialLinkOptions):RuntimeEndpoint {
    final baud = options?.baud ?? 115200;
    final linkLossTimeoutNs = options?.linkLossTimeoutNs ?? std.Int64.ofInt(500000000);
    final clockSyncBoundNs = options?.clockSyncBoundNs ?? std.Int64.ofInt(30000000);
    if (blueprint == null) throw "Serial runtime requires a compiled blueprint";
    if (devicePath == null || devicePath.trim() == "") throw "Serial runtime requires a device path";
    if (binding == null) throw "Serial runtime requires a device binding";
    if (controllerHex == null || !HexDigits.matches(controllerHex, 32)
      || controllerHex.toLowerCase()
      == "00000000000000000000000000000000") {
      throw "Serial runtime requires a nonzero 32-digit controller id";
    }
    if (!Math.isFinite(maxTargetError)
      || maxTargetError < 0.0) {
      throw "Serial runtime requires a finite nonnegative target error budget";
    }
    final device = new rk_serial_device_desc();
    device.set_struct_size(rk_serial_device_desc.byteSize());
    device.set_actuator_count(binding.channels.length);
    device.set_feedback_count(binding.channels.length);
    final controllerBytes = controllerHex.utf8Bytes();
    for (i in 0...16) {
      final pair = controllerHex.slice(controllerBytes.textIndex(i * 2), controllerBytes.textIndex(i * 2 + 2));
      final byteValue = (switch Int.parse(pair.trim(), 16) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (byteValue == null) throw "Serial runtime requires a valid hex controller id";
      device.set_controller(i, byteValue);
    }
    for (i in 0...binding.channels.length) {
      final channel = binding.channels[i];
      device.set_actuator_joint(i, channel.jointIndex);
      device.set_actuator_ratio(i, channel.ratio);
      device.set_actuator_offset(i, channel.offset);
      device.set_feedback_joint(i, channel.feedbackJointIndex);
      device.set_feedback_ratio(i, channel.feedbackRatio);
      device.set_feedback_offset(i, channel.feedbackOffset);
      device.set_actuator_steps_per_unit(i, channel.stepsPerUnit);
      device.set_actuator_min_step_ticks(i, channel.minStepTicks);
      device.set_actuator_direction_setup_ticks(i, channel.directionSetupTicks);
      device.set_actuator_skew_bound(i, channel.skewBound);
      final actuatorIdBytes = channel.actuatorId.utf8Bytes();
      if (actuatorIdBytes.length > 63) throw "Serial actuator ID is longer than 63 characters";
      for (byte in 0...actuatorIdBytes.length) {
        device.set_actuator_ids(i * 64 + byte,
          actuatorIdBytes.get(byte));
      }
    }
    device.set_input_count(binding.inputs.length);
    for (i in 0...binding.inputs.length) {
      final input = binding.inputs[i];
      device.set_input_actuator(i, input.actuatorChannel);
      device.set_input_active_high(i, input.wiring.activeHigh ? 1 : 0);
      final idBytes = input.wiring.switchId.utf8Bytes();
      if (idBytes.length > 63) throw "Serial switch ID is longer than 63 characters";
      for (byte in 0...idBytes.length) device.set_input_switch_ids(i * 64 + byte, idBytes.get(byte));
    }
    final result = RobotKitRuntime.rk_robot_runtime_create_serial6(blueprint.nativeValue(),
      devicePath,
      baud,
      device,
      maxTargetError,
      binding.stepTickHz,
      linkLossTimeoutNs,
      clockSyncBoundNs,
      std.Int64.ofInt(100000));
    RobotRuntime.check(result.status, "serialEndpoint.create");
    return NativeRuntimeEndpoint(result.out_runtime,
      materia.robot.time.SourceClock("robotkit.device." + controllerHex.toLowerCase()));
  }

  /** Create a runtime with its physical device switches published during observation. */
  public static function createRuntime(blueprint:RobotRuntimeBlueprint,
      devicePath:String,
      controllerHex:String,
      binding:DeviceBinding,
      maxTargetError:Float,
      ?options:SerialLinkOptions):RobotRuntime {
    final endpoint = create(blueprint,
      devicePath,
      controllerHex,
      binding,
      maxTargetError,
      options);
    final runtime = RobotRuntime.create(blueprint, endpoint);
    try {
      final switches = materia.robot.device.DeviceSwitchSensorAdapter(blueprint, runtime, binding);
      runtime.installSensorPoller(snapshot -> switches.poll(snapshot));
      return runtime;
    } catch (error:Exception) {
      runtime.dispose();
      throw error;
    }
  }

  /** Reads the unique id (32 lowercase hex digits) of the board on a serial port. */
  public static function identify(devicePath:String, baud:Int):String {
    if (devicePath == null
      || devicePath.trim() == "") {
      throw "Identifying a serial device requires a device path";
    }
    final result = RobotKitRuntime.rk_serial_device_identify(devicePath, baud);
    RobotRuntime.check(result.status, "serialEndpoint.identify");
    var text = "";
    for (i in 0...16) text += std.text.Format.hex(result.out_controller.get_bytes(i), 2);
    return text;
  }

}
