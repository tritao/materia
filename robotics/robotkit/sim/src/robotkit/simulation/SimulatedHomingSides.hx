package robotkit.simulation;

import robotkit.runtime.HomingSideControl;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.SwitchDriveBinding;

/** Resolve home switches to distinct shaft holds in one simulation-owned runtime. */
class SimulatedHomingSides implements HomingSideControl {
  final drives:Map<String, SwitchDriveBinding> = Map();
  final held:Map<Int, Float> = Map();
  final leaders:Map<String, Int> = Map();
  var squaring:Array<String> = [];

  @:allow(robotkit.simulation.Simulation) private function new(final simulation:Simulation,
      final robotIndex:Int,
      final runtime:RobotRuntime,
      blueprint:RobotRuntimeBlueprint) {
    if (blueprint == null) throw "Homing sides require a compiled blueprint";
    for (contact in blueprint.switches) {
      if (contact.role == "home" && contact.driveJoint != null) {
        if (drives.exists(contact.id)) throw "Duplicate side home switch";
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
      }
    }
  }

  public function beginSquaring(switchIds:Array<String>):Void {
    if (squaring.length > 0
      || switchIds == null || switchIds.length < 2) {
      throw "Squaring requires an idle controller and multiple sides";
    }
    final shafts:Array<Int> = [];
    for (id in switchIds) {
      final drive = drives.get(id);
      if (drive == null || shafts.contains(drive.joint)) throw "Squaring requires distinct known side shafts";
      shafts.push(drive.joint);
    }
    squaring = switchIds.copy();
  }

  public function endSquaring():Void {
    releaseAll();
    squaring = [];
  }

  public function hold(switchId:String):Void {
    if (!squaring.contains(switchId)) throw "Side holds require an explicit squaring move";
    final drive = drives.get(switchId);
    if (drive == null) throw 'Home switch "$switchId" has no motor-side binding';
    if (held.exists(drive.joint)) return;
    final positions = runtime.physicalPositions();
    if (drive.joint >= positions.length) throw "Homing shaft snapshot is incomplete";
    final position = positions[drive.joint];
    simulation.setSquaringHold(robotIndex, drive.joint, true, position);
    held.set(drive.joint, position);
  }

  public function leaderCapture(switchId:String, sideCapture:Float):Float {
    if (!squaring.contains(switchId) || !Math.isFinite(sideCapture)) throw "Leader capture requires active squaring";
    final drive = drives.get(switchId);
    final leader = leaders.get(switchId);
    if (drive == null || leader == null) throw "Missing side-to-leader binding";
    final q = runtime.snapshot().q.toArray();
    final side = drive.position(q[drive.joint] - runtime.referenceOffset(drive.joint));
    final axis = q[leader] - runtime.referenceOffset(leader);
    final capture = sideCapture - (side - axis);
    if (!Math.isFinite(capture)) throw "Invalid compensated leader capture";
    return capture;
  }

  public function calibrate(switchIds:Array<String>):Void {
    if (switchIds == null || switchIds.length != squaring.length
      || squaring.length == 0) {
      throw "Calibrate the complete active squaring group";
    }
    final seen = Map<String, Bool>();
    for (id in switchIds) {
      if (!squaring.contains(id) || seen.exists(id)) throw "Calibration does not match the squaring group";
      seen.set(id, true);
    }
    for (_ in held.keys()) throw "Release all shaft holds before motor calibration";
    runtime.calibrateHomeDrives(switchIds);
  }

  public function releaseAll():Void {
    final joints = [for (joint in held.keys()) joint];
    var failure:Null<String> = null;
    for (joint in joints) {
      try {
        simulation.setSquaringHold(robotIndex, joint, false, held.get(joint));
        held.remove(joint);
      } catch (error:Exception) {
        if (failure == null) failure = '$error';
      }
    }
    if (failure != null) throw failure;
  }
}
