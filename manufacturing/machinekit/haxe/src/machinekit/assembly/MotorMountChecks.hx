package machinekit.assembly;

import machinekit.motion.MotorFlange;
import machinekit.standard.FastenerThreads;
import machinekit.standard.ScrewFastener;
import machinekit.standard.SocketHeadCapScrew;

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
          id:joint.id,
            plate:first ? joint.parent : joint.child,
            seat:first ? joint.parentConnector : joint.childConnector,
            member:first ? joint.child : joint.parent,
            connector:first ? joint.childConnector : joint.parentConnector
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
      if (!(part is ScrewFastener)) continue;
      final plate = plates.get(link.plate) ?? throw new Exception("Missing plate");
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
