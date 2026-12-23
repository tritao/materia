package machinekit.assembly;

import machinekit.motion.MotorFlange;
import machinekit.standard.FastenerThreads;
import machinekit.standard.FlatWasher;
import machinekit.standard.HexNut;
import machinekit.standard.ScrewFastener;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;

/** A motor bolt hole of a plate that takes a socket head cap screw into the mounted motor's tapped flange. */
typedef MotorScrewSeat = {
  var connector:String;
  /** The flange's thread, the only size the seat takes. */
  var size:String;
  /** ISO 4762 preferred lengths, mm, that pass `MotorMountChecks` at this seat; never empty. */
  var lengths:Array<Float>;
  /** The member already in the seat, or null. */
  var occupant:Null<String>;
};

/** A motor bolt hole of a plate that takes a through bolt and nut through the mounted motor's drilled flange. */
typedef MotorBoltSeat = {
  var connector:String;
  /** The seat behind the flange on the same axis, for the nut's washer. */
  var nutConnector:String;
  var hardware:MotorBoltStack.MotorBoltHardware;
  /** A member already on the bolt axis, or null. */
  var occupant:Null<String>;
};

/** Nominal checks for direct, fixed motor-to-plate and plate-to-screw mates.
    Unoccupied holes are allowed during assembly authoring. */
class MotorMountChecks {
  static inline final tolerance = 1e-6;

  public static function check(assembly:MachineAssembly):Diagnostics {
    final out = new Diagnostics();
    final flat = assembly.flat();
    final plates = new Map<String, MotorPlate>();
    for (member in flat.members) if (member.component is MotorPlate)
      plates.set(member.id, cast(member.component, MotorPlate));
    if (!plates.keys().hasNext()) return out;

    final mounts = new Map<String, MotorFlange>();
    final joints = flat.definition.joints;
    // Normalize endpoint order. A fixed mate may use either member as its parent.
    final links = [for (joint in joints) if (joint.type == "fixed"
      && (plates.exists(joint.parent) || plates.exists(joint.child))) {
        final first = plates.exists(joint.parent);
        {
          id: joint.id,
          plate: first ? joint.parent : joint.child,
          seat: first ? joint.parentConnector : joint.childConnector,
          member: first ? joint.child : joint.parent,
          connector: first ? joint.childConnector : joint.parentConnector
        };
      }];
    for (link in links) {
      final motor = flat.member(link.member).axisMotor();
      if (motor == null) continue;
      if (link.seat != "motor" || link.connector != "mountFace") {
        out.error("mount.connector", link.id, "Mate the motor mountFace to the plate motor connector");
        continue;
      }
      if (mounts.exists(link.plate)) {
        out.error("mount.occupied", link.id, "Plate " + link.plate + " already has a motor");
        continue;
      }
      mounts.set(link.plate, motor.flange);
      final plate = plates.get(link.plate) ?? throw new Exception("Missing plate");
      if (!samePattern(plate.flange, motor.flange))
        out.error("mount.pattern", link.id,
          "Motor " + link.member + " and plate " + link.plate + " have different hole patterns");
      if (motor.flange.pilotDiameter > plate.pilotBoreDiameter() + tolerance)
        out.error("mount.pilot", link.id, "Motor pilot exceeds the plate bore");
    }
    final occupied = new Map<String, String>();
    for (link in links) {
      final flange = mounts.get(link.plate);
      if (flange == null) continue;
      final part = flat.member(link.member);
      final plate = plates.get(link.plate) ?? throw new Exception("Missing plate");
      if ((part is FlatWasher) && MotorBoltStack.drilled(flange) && link.seat.startsWith("bolt")) {
        // The head washer of a through bolt: its screw must still reach a nut after any later edit.
        for (joint in joints) if (joint.type == "fixed" && joint.parent == link.member
          && joint.parentConnector == "back" && joint.childConnector == "head") {
          final screw = flat.member(joint.child);
          if (screw is ScrewFastener)
            checkBolt(out, joint.child, cast(screw, machinekit.standard.SocketHeadCapScrew), plate);
        }
      }
      if (!(part is ScrewFastener)) continue;
      // Profile mounting holes belong to the rail attachment.
      if (link.seat.startsWith("profileBolt")) continue;
      if (link.connector != "head" || !link.seat.startsWith("bolt")) {
        out.error("mount.seat", link.id, "Seat the screw head on a motor bolt hole");
        continue;
      }
      final key = link.plate + "/" + link.seat;
      if (occupied.exists(key)) {
        out.error("mount.occupied", link.id, key + " already holds screw " + occupied.get(key));
        continue;
      }
      occupied.set(key, link.member);
      checkScrew(out, link.member, cast(part, machinekit.standard.SocketHeadCapScrew), plate, flange);
    }
    return out;
  }

  /**
   * The screw seats of plate `plateId`, or the reason it has none. Only the motor bolt holes (`bolt1`...) of a plate
   * mounted on a tapped motor are seats; lengths come from the same checks that validate a placed screw.
   */
  public static function screwSeats(assembly:MachineAssembly,
      plateId:String):Result<Array<MotorScrewSeat>, String> {
    final flat = assembly.flat();
    final members = [for (member in flat.members) member.id => member.component];
    final part = members.get(plateId);
    if (part == null || !(part is MotorPlate)) return Err("Screw placement supports motor plates only");
    final plate = cast(part, MotorPlate);
    final joints = flat.definition.joints.filter(joint -> joint.type == "fixed");
    final flange = mountedFlange(assembly, plateId);
    if (flange == null) return Err("Mate the plate to its motor before placing screws");
    final size = flange.thread;
    if (size == null || flange.threadDepth == null)
      return Err("This motor flange is not tapped. It takes through bolts and nuts");
    final lengths = SocketHeadCapScrew.standardLengths().filter(length -> {
      final out = new Diagnostics();
      checkScrew(out, plateId, SocketHeadCapScrew.metric(size, length), plate, flange);
      return !out.hasErrors();
    });
    if (lengths.length == 0) return Err('No standard $size screw length fits this plate thickness');
    final poses = assembly.solvedPoses();
    final screws = [for (member in flat.members) if (member.component is ScrewFastener) member.id];
    final count = plate.flange.holes.length;
    return Ok([for (i in 1...count + 1) {
      final connector = 'bolt$i';
      var occupant:Null<String> = null;
      for (joint in joints) {
        if (joint.parent == plateId && joint.parentConnector == connector) occupant = joint.child;
        if (joint.child == plateId && joint.childConnector == connector) occupant = joint.parent;
      }
      // A screw positioned over the hole by a placement or another mate occupies it too.
      final seat = AssemblyFrames.compose(poses.get(plateId) ?? throw new Exception("Missing plate pose"),
        assembly.memberConnectorFrame(plateId, connector));
      if (occupant == null) for (id in screws) {
        final head = AssemblyFrames.compose(poses.get(id) ?? throw new Exception("Missing screw pose"),
          assembly.memberConnectorFrame(id, "head"));
        final dx = head.x - seat.x, dy = head.y - seat.y, dz = head.z - seat.z;
        if (dx * dx + dy * dy + dz * dz < 0.01) occupant = id;
      }
      {
        connector: connector, size: size, lengths: lengths, occupant: occupant
      };
    }]);
  }

  /** The flange of the motor mated to the plate's `motor` connector, or null. */
  static function mountedFlange(assembly:MachineAssembly, plateId:String):Null<MotorFlange> {
    final flat = assembly.flat();
    var flange:Null<MotorFlange> = null;
    for (joint in flat.definition.joints) if (joint.type == "fixed") {
      final other = joint.parent == plateId && joint.parentConnector == "motor" && joint.childConnector == "mountFace"
        ? joint.child : joint.child == plateId && joint.childConnector == "motor"
        && joint.parentConnector == "mountFace" ? joint.parent : null;
      if (other != null) flange = flat.member(other).axisMotor()?.flange ?? flange;
    }
    return flange;
  }

  /** Whether plate `plateId` is mounted on a drilled flange, which takes through bolts. */
  public static function throughBolted(assembly:MachineAssembly, plateId:String):Bool {
    final flange = mountedFlange(assembly, plateId);
    return flange != null && MotorBoltStack.drilled(flange);
  }

  /** The through bolt seats of plate `plateId`, or the reason it has none. */
  public static function boltSeats(assembly:MachineAssembly, plateId:String):Result<Array<MotorBoltSeat>, String> {
    final flat = assembly.flat();
    final members = [for (member in flat.members) member.id => member.component];
    final part = members.get(plateId);
    if (part == null || !(part is MotorPlate)) return Err("Fastener placement supports motor plates only");
    final plate = cast(part, MotorPlate);
    if (mountedFlange(assembly, plateId) == null) return Err("Mate the plate to its motor before placing bolts");
    final hardware = switch MotorBoltStack.derive(plate) {
      case Ok(value): value;
      case Err(reason): return Err(reason);
    };
    final poses = assembly.solvedPoses();
    final platePose = poses.get(plateId) ?? throw new Exception("Missing plate pose");
    final inverse = AssemblyFrames.inverse(platePose);
    // Hardware positioned on a bolt axis occupies the hole even without a mate to the plate.
    final loose = [for (member in flat.members) if ((member.component is ScrewFastener)
      || (member.component is FlatWasher) || (member.component is HexNut)) {
        final pose = poses.get(member.id) ?? throw new Exception("Missing hardware pose");
        final local = AssemblyFrames.compose(inverse, pose);
        {id: member.id, x: local.x, y: local.y, z: local.z};
      }];
    final reach = 25.0;
    return Ok([for (i => hole in plate.flange.holes) {
      final connector = 'bolt${i + 1}', nutConnector = 'nutSeat${i + 1}';
      var occupant:Null<String> = null;
      for (joint in flat.definition.joints) {
        if (joint.parent == plateId && (joint.parentConnector == connector || joint.parentConnector == nutConnector))
          occupant = joint.child;
        if (joint.child == plateId && (joint.childConnector == connector || joint.childConnector == nutConnector))
          occupant = joint.parent;
      }
      if (occupant == null) for (item in loose) {
        final dx = item.x - hole.x, dy = item.y - hole.y;
        if (dx * dx + dy * dy < 0.01 && item.z >= -plate.flange.flangeThickness - reach
          && item.z <= plate.thickness + reach) occupant = item.id;
      }
      {
        connector: connector, nutConnector: nutConnector, hardware: hardware, occupant: occupant
      };
    }]);
  }

  static function checkBolt(out:Diagnostics, id:String, screw:machinekit.standard.SocketHeadCapScrew,
      plate:MotorPlate):Void {
    final hardware = switch MotorBoltStack.derive(plate) {
      case Ok(value): value;
      case Err(reason):
        out.error("mount.bolt", id, reason);
        return;
    };
    if (screw.spec.size != hardware.size) out.error("mount.thread", id,
      'Expected an ${hardware.size} through bolt, got ${screw.spec.size}');
    else if (screw.length + tolerance < hardware.length) out.error("mount.bolt-length", id,
      'The through bolt needs at least ${hardware.length} mm, got ${screw.length} mm');
    else if (screw.length - screw.threadedLength() > hardware.stack + tolerance) out.error("mount.shank", id,
      "Unthreaded shank enters the nut");
  }

  static function samePattern(a:MotorFlange, b:MotorFlange):Bool {
    if (a.holes.length != b.holes.length) return false;
    final remaining = b.holes.copy();
    for (hole in a.holes) {
      final match = remaining.find(p -> Math.abs(hole.x - p.x) <= tolerance && Math.abs(hole.y - p.y) <= tolerance);
      if (match == null) return false;
      remaining.remove(match);
    }
    return true;
  }

  static function checkScrew(out:Diagnostics, id:String, screw:ScrewFastener, plate:MotorPlate,
      flange:MotorFlange):Void {
    final size = flange.thread;
    final depth = flange.threadDepth;
    if (size == null || depth == null) {
      out.error("mount.untapped", id, "Direct screw fastening requires a tapped flange with known thread depth");
      return;
    }
    final thread = screw.threadSpec();
    final spec = SocketHeadCapScrew.catalog().get(size);
    final expected = FastenerThreads.metric(spec.diameter, spec.pitch);
    if (thread.internal || !expected.matches(thread)) {
      out.error("mount.thread", id, 'Expected ${expected.designation}, got ${thread.designation}');
      return;
    }
    if (thread.majorDiameter > plate.boltBoreDiameter() + tolerance)
      out.error("mount.clearance", id, "Screw does not fit the plate hole");
    final penetration = screw.shankLength() - plate.thickness;
    final minimum = MotorPlate.MINIMUM_ENGAGEMENT_DIAMETERS * thread.majorDiameter;
    if (penetration > screw.threadedLength() + tolerance)
      out.error("mount.shank", id, "Unthreaded shank enters the motor flange");
    if (penetration + tolerance < minimum)
      out.error("mount.engagement", id, 'Engagement $penetration mm is below $minimum mm');
    final maximum = depth - MotorPlate.TIP_CLEARANCE;
    if (penetration > maximum + tolerance)
      out.error("mount.depth", id, 'Penetration $penetration mm exceeds $maximum mm including tip clearance');
  }
}
