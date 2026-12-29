import materia.assembly.AssemblyFrames as F;
import materia.casting.InsertHole;
import materia.machine.assembly.AxisBuilder;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.standard.SocketSetScrew;
import materia.machine.structural.InsertHoles;
import materia.machine.structural.LinearMountNutCassette;
import materia.machine.structural.LinearMountReplication;
import materia.machine.structural.LinearMountSteel;
import materia.machine.structural.MountDrilledPlate;
import materia.machine.structural.RectTubeMember;

/** One screw engaged in one tapped hole, with the lengths its acceptance rests on. */
typedef ThreadFit = {
  host:String,
  screw:String,
  hole:String,
  diameterMm:Float,
  pitchMm:Float,
  engagementMm:Float,
  minEngagementMm:Float,
  fullThreadTipGapMm:Float,
  drillTipGapMm:Float,
  policy:String
};

/** A thread exception is a checked coaxial mating thread, never an occurrence
 * name exemption. Head/plain shank/tip constraints remain part of the check. */
class RackMountInterfaces {
  static final checked:Map<String, Bool> = [];
  /** These exact bounded/deforming interfaces are verified by RadialPinionTests;
   * they are not generic clearance exemptions for an entire moving body. */
  public static function boundedMotionFit(machine:AxisBuilder, a:String, b:String):Null<String> {
    function pair(x:String, y:String):Bool return (a == x && b == y) || (a == y && b == x);
    for (suffix in ["X", "YLeft", "YRight"]) {
      final p = "pinion" + suffix;
      if (pair(p + "Preload", p + "UpperStop") || pair(p + "Preload",
        p + "LowerStop")) {
        return "monotone hard-stop contact; native stroke bounds";
      }
      if (pair(p + "Preload", p + "PivotThrustFront") || pair(p + "Preload",
        p + "PivotThrustRear")) {
        return "coaxial planar thrust fit; native bounds and selected axial endplay";
      }
      if (pair(p + "PivotBush", p + "PivotThrustFront") || pair(p + "PivotBush", p + "PivotThrustRear")) {
        final bush = cast(machine.component(p + "PivotBush"), materia.machine.standard.Bushing);
        final thrustId = a == p + "PivotBush" ? b : a;
        final thrust = cast(machine.component(thrustId), materia.machine.standard.Bushing);
        final relative = F.compose(F.inverse(machine.zeroPose(p + "PivotBush")), machine.zeroPose(thrustId));
        final axis = F.transformVector(relative, 0, 0, 1);
        if (Math.abs(relative.x) + Math.abs(relative.y) + Math.abs(axis.x) + Math.abs(axis.y) + Math.abs(axis.z - 1)
          > 1e-6) {
          throw "Thrust shim is not coaxial with its pivot bush";
        }
        final gap = relative.z < 0 ? -relative.z - thrust.length : relative.z - bush.length;
        if (gap < 0.005 || gap > 0.02) throw "Pivot bush/thrust axial clearance outside selected fit";
        return "rotation-invariant coaxial annular faces; positive selected axial clearance";
      }
      if (pair(p + "PivotBush",
        p + "PivotPin")) {
        return "coaxial circular journal; native stroke bounds and positive diametral clearance";
      }
      if (pair(p + "SpringCup",
        p + "SpringPack")) {
        return "deforming pack; monotone loaded-height bounds including cup tilt";
      }
      if (pair(p + "SpringCup",
        p + "SpringAdjuster")) {
        return "guide/bore fit; analytic whole-stroke eccentricity bound plus native bounds";
      }
    }
    if (!sameFitAssembly(machine, a, b)) return null;
    var reducerId:String;
    var shaftId:String;
    if ((machine.component(a) is materia.machine.motion.PlanetaryReducer)
      && (machine.component(b) is materia.machine.motion.SteppedShaft)) {
      reducerId = a;
      shaftId = b;
    } else if ((machine.component(b) is materia.machine.motion.PlanetaryReducer)
      && (machine.component(a) is materia.machine.motion.SteppedShaft)) {
      reducerId = b;
      shaftId = a;
    } else {
      return null;
    }
    final reducer = cast(machine.component(reducerId), materia.machine.motion.PlanetaryReducer);
    final shaft = cast(machine.component(shaftId), materia.machine.motion.SteppedShaft);
    final relative = F.compose(F.inverse(machine.zeroPose(reducerId)),
      machine.zeroPose(shaftId));
    final axis = F.transformVector(relative,
      0,
      0,
      1);
    if (Math.abs(relative.x) + Math.abs(relative.y) + Math.abs(axis.x) + Math.abs(axis.y) > 1e-6) return null;
    var z = relative.z;
    var overlap = false;
    for (section in shaft.sections) {
      final end = z + axis.z * section.length;
      // The output journal may begin exactly at the housing's output plane.
      // A face-seated, bore-sized shaft is also an intentional circular fit.
      if (Math.min(Math.max(z, end), reducer.n("length")) >= Math.max(Math.min(z, end), 0) - 1e-6) {
        overlap = true;
        if (section.diameter
          > reducer.n("bore") + 1e-6) {
          throw "Rotary shaft shoulder does not fit the declared reducer bore";
        }
      }
      z = end;
    }
    return overlap ? "coaxial circular shaft/reducer seating; all seated or overlapping diameters checked" : null;
  }
  /** These groups select their own fit tolerances; they never exempt solid
   * intersections. Independent groups retain the 1.5 mm installation envelope. */
  public static function sameFitAssembly(_machine:AxisBuilder, a:String, b:String):Bool {
    final section = std.regex.Regex.compile("^(rackMount(?:X|YLeft|YRight)Section[0-9]+)").unwrap();
    final firstMatch = section.find(a);
    final secondMatch = section.find(b);
    final first:Null<String> = firstMatch?.group(1);
    final second:Null<String> = secondMatch?.group(1);
    if (first != null && first == second) return true;
    for (suffix in ["X", "YLeft", "YRight"]) {
      final prefix = "pinion" + suffix;
      final inA = a.startsWith(prefix) || a == "motor" + suffix;
      final inB = b.startsWith(prefix) || b == "motor" + suffix;
      if (inA && inB) return true;
      if ((a == "rack" + suffix && b.startsWith("rackMount" + suffix + "Section"))
        || (b == "rack" + suffix && a.startsWith("rackMount" + suffix + "Section"))) {
        return true;
      }
    }
    return false;
  }
  public static function clearanceBore(machine:AxisBuilder, hostId:String, screwId:String):Bool {
    final host = machine.component(hostId);
    final screw = machine.component(screwId);
    var holes:Array<InsertHole>;
    if (!(screw is SocketHeadCapScrew)) return false;
    final bolt = cast(screw, SocketHeadCapScrew);
    if ((host is MountDrilledPlate)) holes = cast(host, MountDrilledPlate).holes();
    else if ((host is RectTubeMember)) holes = cast(host, RectTubeMember).drilling;
    else if ((host is LinearMountReplication)) holes = InsertHoles.records(host.values().token("holes"));
    else return false;
    final relative = F.compose(F.inverse(machine.zeroPose(hostId)), machine.zeroPose(screwId));
    for (h in holes) {
      if (h.thread == null && h.diameter >= bolt.diameter + 0.2) {
        final p = F.compose(F.inverse(h.frame), relative);
        final axis = F.transformVector(p, 0, 0, 1);
        if (Math.abs(p.x) + Math.abs(p.y) > 1e-6
          || Math.abs(axis.x) + Math.abs(axis.y) > 1e-6 || Math.abs(axis.z + 1) > 1e-6) {
          continue;
        }
        if (Math.min(p.z + bolt.length, h.depth) > Math.max(p.z, 0) + 1e-6) return true;
      }
    }
    return false;
  }
  public static function validateThreadSolid(machine:AxisBuilder,
      cache:materia.machine.assembly.PosedParts, fit:ThreadFit):Void {
    final hostId = fit.host;
    final screwId = fit.screw;
    final holeId = fit.hole;
    final host = machine.component(hostId);
    final screw = machine.component(screwId);
    final holes = if (host is MountDrilledPlate) cast(host,
      MountDrilledPlate).holes() else if (host is LinearMountNutCassette) cast(host,
      LinearMountNutCassette).serviceThreads() else InsertHoles.records(host.values().token("holes"));
    final matches = [for (h in holes) if (h.id == holeId) h];
    if (matches.length != 1) throw "Thread identity lost";
    final h = matches[0];
    final relative = F.compose(F.inverse(machine.zeroPose(hostId)), machine.zeroPose(screwId));
    final key = host.geometryKey(Preview)
      + "|" + screw.geometryKey(Preview) + "|" + materia.project.CanonicalJson.write(relative) + "|" + h.id;
    if (checked.exists(key)) return;
    // Remove only the declared thread's major-diameter envelope. Any interference
    // left over is a head, plain-shank, blind-tip or unrelated-stock clash.
    final thread = h.thread;
    if (thread == null) throw "Thread exception lost its thread";
    final resolvedThread = thread;
    final tool =
      materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.cylinder(resolvedThread.majorDiameter
      / 2 + 0.0001, h.depth + 0.0002), F.compose(h.frame, F.translation(0, 0, -0.0001))));
    final relieved = cache.local(host).subtract(tool);
    tool.close();
    final bolt = cache.posed(screw, relative);
    final common = relieved.intersect(bolt);
    final volume = common.volume();
    common.close();
    bolt.close();
    relieved.close();
    if (volume > 0.001) throw 'Interference outside declared thread: ${fit.host} / ${fit.screw}: $volume mm3';
    checked.set(key, true);
  }
  public static function threadFit(machine:AxisBuilder, hostId:String, screwId:String):Null<ThreadFit> {
    final host = machine.component(hostId);
    final screw = machine.component(screwId);
    var holes:Array<InsertHole>;
    if ((host is MountDrilledPlate)) holes = cast(host, MountDrilledPlate).holes();
    else if ((host is LinearMountNutCassette)) holes = cast(host, LinearMountNutCassette).serviceThreads();
    else if ((host is LinearMountSteel)) holes = InsertHoles.records(host.values().token("holes"));
    else return null;
    var diameter:Float;
    var pitch:Float;
    var length:Float;
    var threadLength:Float;
    if ((screw is SocketHeadCapScrew)) {
      final s = cast(screw, SocketHeadCapScrew);
      diameter = s.diameter;
      pitch = s.pitch;
      length = s.length;
      threadLength = s.threadLength;
    } else if ((screw is SocketSetScrew)) {
      final s = cast(screw, SocketSetScrew);
      diameter = s.thread.majorDiameter;
      pitch = s.thread.pitch;
      length = s.length;
      threadLength = length;
    } else {
      return null;
    }
    final relative = F.compose(F.inverse(machine.zeroPose(hostId)), machine.zeroPose(screwId));
    for (h in holes) {
      final thread = h.thread;
      if (thread == null
        || Math.abs(thread.majorDiameter - diameter) >= 1e-9 || Math.abs(thread.pitch - pitch) >= 1e-9) {
        continue;
      }
      final p = F.compose(F.inverse(h.frame), relative);
      final axis = F.transformVector(p, 0, 0, 1);
      if (Math.abs(p.x) + Math.abs(p.y) > 1e-6
        || Math.abs(axis.x) + Math.abs(axis.y) > 1e-6 || Math.abs(axis.z + 1) > 1e-6) {
        continue;
      }
      final counterbore = h.counterbore;
      final tip = p.z + length;
      final plainEnd = tip - threadLength;
      final threadStart = counterbore?.depth ?? 0.0;
      final fullEnd:Float = h.threadDepth ?? throw Exception("Missing thread depth");
      final rules = materia.casting.InsertHole.InsertHoleCodec.threadLimits(h);
      final engagement = Math.min(tip, fullEnd) - Math.max(plainEnd, Math.max(0, threadStart));
      if (engagement + 1e-6 < rules.minEngagement
        || plainEnd > threadStart + 1e-6) {
        throw 'Insufficient thread engagement / plain shank: $hostId / $screwId';
      }
      if (h.extent == Blind && tip
        > fullEnd - rules.minTipGap + 1e-6) {
        throw 'Insufficient free usable thread beyond tip: $hostId / $screwId';
      }
      return {
        host: hostId,
        screw: screwId,
        hole: h.id,
        diameterMm: diameter,
        pitchMm: pitch,
        engagementMm: engagement,
        minEngagementMm: rules.minEngagement,
        fullThreadTipGapMm: fullEnd - tip,
        drillTipGapMm: h.depth - tip,
        policy: h.limits.policyId
      };
    }
    return null;
  }
}
