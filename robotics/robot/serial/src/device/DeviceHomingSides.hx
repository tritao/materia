package materia.robot.device;

import RobotKitRuntime;
import materia.robot.runtime.HomingCancellation;
import materia.robot.runtime.HomingControlReadiness;
import materia.robot.runtime.HomingSideControl;
import materia.robot.runtime.HomingStopControl;
import materia.robot.runtime.NativeRuntimeEndpoint;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.SwitchDriveBinding;
import std.Int64;

/** One owner serializes acknowledged physical side controls for a wired device. */
class DeviceHomingSides implements HomingSideControl implements HomingControlReadiness implements HomingCancellation implements HomingStopControl {
  final channels:Map<String, Int> = Map();
  final drives:Map<String, SwitchDriveBinding> = Map();
  final leaders:Map<String, Int> = Map();
  final held:Map<String, Bool> = Map();
  final pending:Array<rk_device_homing_control> = [];
  final normalBounds:Array<Float>;
  var sequence:Int64 = Int64.ofInt(0);
  var scope:Int64 = Int64.ofInt(0);
  var outstanding:Int64 = Int64.ofInt(0);
  var squaring:Array<String> = [];
  var calibrating:Null<Array<String>> = null;
  var ending:Bool = false;

  public function new(final runtime:RobotRuntime,
      final endpoint:NativeRuntimeEndpoint,
      blueprint:RobotRuntimeBlueprint,
      binding:DeviceBinding,
      final skewBound:Float) {
    if (runtime == null
      || endpoint == null || blueprint == null || binding == null || !Math.isFinite(skewBound) || skewBound <= 0
      || skewBound > 3.4028234663852886e38) {
      throw "Device homing requires explicit wiring and a finite skew bound";
    }
    normalBounds = [for (value in binding.channels) value.skewBound];
    for (contact in blueprint.switches) {
      if (contact.role == "home" && contact.driveJoint != null) {
        drives.set(contact.id, SwitchDriveBinding.resolve(blueprint, contact));
        final identity = blueprint.identity;
        if (identity != null) {
          for (i in 0...blueprint.jointCount) {
            if (identity.jointId(i) == contact.joint) {
              leaders.set(contact.id,
                i);
            }
          }
        }
        for (input in binding.inputs) {
          if (input.wiring.switchId == contact.id) {
            channels.set(contact.id,
              input.actuatorChannel);
          }
        }
      }
    }
  }

  /** Bind protocol-backed input sensors and side control to a serial or virtual runtime. */
  public static function install(runtime:RobotRuntime,
      blueprint:RobotRuntimeBlueprint,
      binding:DeviceBinding,
      skewBound:Float):DeviceHomingSides {
    final endpoint = runtime.endpoint as? NativeRuntimeEndpoint
      ?? throw "Device homing requires a native device runtime";
    final sides = DeviceHomingSides(runtime, endpoint, blueprint, binding, skewBound);
    final switches = DeviceSwitchSensorAdapter(blueprint, runtime, binding);
    runtime.installSensorPoller(snapshot -> switches.poll(snapshot));
    return sides;
  }

  function enqueue(action:Int, first:Int, second:Int):Void {
    if (sequence == Int64.make(0x7fffffff, -1)) throw "Device homing sequence exhausted";
    sequence = sequence + Int64.ofInt(1);
    final control = new rk_device_homing_control();
    control.set_struct_size(rk_device_homing_control.byteSize());
    control.set_action(action);
    control.set_sequence(sequence);
    control.set_scope(scope);
    control.set_first(first);
    control.set_second(second);
    control.set_skew_bound(skewBound);
    pending.push(control);
  }

  function bindingSkew(index:Int):Float return normalBounds[index];

  function channel(id:String):Int {
    final value = channels.get(id);
    if (value == null) throw "Home switch has no physical input actuator: " + id;
    return value;
  }

  public function beginSquaring(switchIds:Array<String>):Void {
    if (squaring.length != 0
      || ending || switchIds == null || switchIds.length != 2) {
      throw "Device squaring requires one idle two-side group";
    }
    final first = channel(switchIds[0]);
    final second = channel(switchIds[1]);
    final a = drives.get(switchIds[0]);
    final b = drives.get(switchIds[1]);
    final firstLeader = leaders.get(switchIds[0]);
    final secondLeader = leaders.get(switchIds[1]);
    if (firstLeader == null || secondLeader == null) throw "Squaring pair has no leader axis";
    if (first == second
      || a == null || b == null || a.joint == b.joint || firstLeader != secondLeader || skewBound < bindingSkew(first)
      || skewBound < bindingSkew(second)) {
      throw "Device squaring requires distinct shafts on one axis";
    }
    scope = sequence + Int64.ofInt(1);
    squaring = switchIds.copy();
    enqueue(0, first, second);
  }

  public function hold(switchId:String):Void {
    if (!squaring.contains(switchId) || ending) throw "Side hold requires an active squaring group";
    if (held.exists(switchId)) return;
    enqueue(2, channel(switchId), channel(switchId));
    held.set(switchId, true);
  }

  public function releaseAll():Void {
    for (id in squaring) {
      if (held.exists(id)) {
        enqueue(3, channel(id), channel(id));
        held.remove(id);
      }
    }
  }

  /** Return false when ordinary stopping applies outside a physical pair scope. */
  public function controlledStop():Bool {
    if (squaring.length == 0 || ending) return false;
    enqueue(4, channel(squaring[0]), channel(squaring[1]));
    return true;
  }

  public function cancelSquaring():Void {
    pending.truncate(0);
    calibrating = null;
    outstanding = Int64.ofInt(0);
    ending = false;
    final group = squaring.copy();
    squaring = [];
    held.clear();
    if (group.length == 0) return;
    RobotRuntime.check(endpoint.deviceHomingControl(5, sequence, scope, channel(group[0]), channel(group[1]),
      skewBound),
      "cancel device homing");
  }

  public function endSquaring():Void {
    if (squaring.length == 0 || ending) return;
    releaseAll();
    enqueue(1, channel(squaring[0]), channel(squaring[1]));
    ending = true;
  }

  public function leaderCapture(switchId:String, sideCapture:Float):Float {
    if (!squaring.contains(switchId) || !Math.isFinite(sideCapture)) throw "Leader capture requires active squaring";
    final drive = drives.get(switchId);
    final leader = leaders.get(switchId);
    if (drive == null || leader == null) throw "Missing physical side mapping";
    final q = runtime.snapshot().q.toArray();
    final side = drive.position(q[drive.joint] - runtime.referenceOffset(drive.joint));
    final axis = q[leader] - runtime.referenceOffset(leader);
    final capture = sideCapture - (side - axis);
    if (!Math.isFinite(capture)) throw "Invalid compensated leader capture";
    return capture;
  }

  public function calibrate(switchIds:Array<String>):Void {
    if (ending || calibrating != null || switchIds == null || switchIds.length != 2
      || squaring.length != 2 || switchIds[0] == switchIds[1]) {
      throw "Calibrate the complete active device pair";
    }
    for (id in switchIds) {
      if (!squaring.contains(id)
        || held.exists(id)) {
        throw "Release both physical sides before calibration";
      }
    }
    calibrating = switchIds.copy();
  }

  public function controlsReady():Bool {
    if (outstanding != Int64.ofInt(0)) {
      final status = endpoint.deviceHomingStatus(outstanding);
      if (status == RobotKitRuntimeConstants.RK_ERROR_STALE_STATE) return false;
      RobotRuntime.check(status, "device homing acknowledgment");
      outstanding = Int64.ofInt(0);
    }
    if (pending.length > 0) {
      final control = pending[0];
      RobotRuntime.check(RobotKitRuntime.rk_robot_runtime_device_homing_control(endpoint.nativeHandle(), control),
        "device homing control");
      outstanding = control.get_sequence();
      pending.shift();
      return false;
    }
    final ids = calibrating;
    if (ids != null) {
      if (!runtime.tryCalibrateHomeDrives(ids)) return false;
      calibrating = null;
      // Native counter calibration consumes the next sequence in this stream.
      sequence = sequence + Int64.ofInt(1);
    }
    if (ending) {
      squaring = [];
      ending = false;
    }
    return true;
  }
}
