package materia.framing;

import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedWallFraming;

/** Bore offsets from the member centre. Studs use X/Y and vertical stations. Tracks use Y/Z. */
struct Bore {
  public final id:String;
  public final y:Float;
  public final z:Float;
  public final dy:Float;
  public final dz:Float;

  public final seat:Float = 0;
  public final x:Float = 0;
  public final dx:Float = 0;
  public final seatRadius:Float = 4.5;

  public function key():String return [y, z, dy, dz, seat, x, dx, seatRadius].join("/");
}

/** The mating point (x,y,z) is in the host frame. Cassette Z starts at its underside.
    The axis points from the backing sheet into the first sheet. */
struct Rivet {
  public final id:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final dy:Float;
  public final dz:Float;
  public final front:Float;
  public final back:Float;
  public final first:String = "";
  public final second:String = "";
  public final spacer:Float = 0;
  public final dx:Float = 0;

  /** Only populated for a second member in a different host frame. */
  public final secondHost:String = "";
  public final code:String = "R48";
  /** Signed offset to the receiving stud along the installed pin axis. */
  public final jointOffset:Float = 0;
  /** Installed collar thickness, independent of the measured joint gap. */
  public final junctionShim:Float = 0;
  /** A flush head can also seat directly against a nested stud without a collar. */
  public final recessed:Bool = false;

  public function spec():WallFasteners.RivetSpec return WallFasteners.spec(code);

  public function grip():Float return front + back;
  public function key():String return "rivet/" + code + "/" + front + "/" + back + "/" + spacer + ((recessed
    && spacer == 0) ? "/flush" : "") + (jointOffset == 0 ? "" : "/joint/" + jointOffset + "/" + junctionShim);
}

private struct EaveFixing {
  public final support:MemberSchedule;
  public final along:Float;
  public final x:Float;
}

class ConnectionPattern {
  /** Nearest first, including both exact limits even for a fractional bay. */
  static function stations(mid:Float, reach:Float):Array<Float> {
    final result = [mid];
    for (i in 0...Math.ceil(reach / 5)) {
      final offset = Math.min(reach, (i + 1) * 5);
      result.push(mid - offset);
      result.push(mid + offset);
    }
    return result;
  }

  public static inline final diameter = 4.8;
  public static inline final hole = 5.1;
  public static inline final headRadius = 4.5;
  public static inline final headHeight = 1.5;

  static function member(unit:RoofCassette, id:String):MemberSchedule
    return unit.schedule.find(e -> e.member.component.id == id) ?? throw Exception('Missing connection member $id');

  static function drill(entry:MemberSchedule, id:String, x:Float, y:Float, z:Float, dy:Float, dz:Float):Void {
    final m = entry.member;
    final station = x - m.component.along;
    if (station < 8 || station > m.length - 8) throw Exception('Insufficient end clearance for $id');
    final bore = Bore(id, y - m.component.offset, z - m.centerZ(), dy, dz);
    entry.operations.push(MachiningOperation(ConnectionHole, station, diameter: hole, bore:));
  }

  public static function apply(unit:RoofCassette, other:Null<RoofCassette>, walls:Array<ResolvedWallFraming>,
      preferCentredFeet:Bool = false):Void {
    final joint = unit.joint;
    final t = joint.gauge;
    final depth = unit.roof.spec.thickness;
    final c = unit.normal.z;
    final s = unit.y.z;
    function attach(name:String, first:MemberSchedule, x:Float, y:Float, z:Float, dy:Float, dz:Float,
        back:Float):String {
      final id = unit.id + "/fastener/" + name;
      unit.rivets.push(Rivet(id, x, y, z, dy, dz, t, back));
      drill(first, id, x, y, z, dy, dz);
      return id;
    }
    if (other != null) {
      final track = member(unit, "ridge-track");
      final chord = member(unit, "lattice/end/top-track");
      final posts = [for (e in unit.schedule) if (e.member.panel == "lattice/end" && e.member.role == "stud")
        e.member.component.along];
      posts.sort((a, b) -> std.Comparison.compare(a, b));
      for (i in 1...posts.length) {
        final gap = posts[i] - posts[i - 1] - joint.leg;
        if (gap < 24) continue;
        final x = posts[i] - gap / 2;
        final y = unit.width - joint.setback;
        final z = depth - joint.leg / 2;
        final id = attach("return/" + i, track, x, y, z, 1, 0, t);
        drill(chord, id, x, y, z, 1, 0);
      }
      // One owner for the shared seam. The opposite eave runs in reverse.
      if (unit.index == 1) {
        final count = Math.ceil(unit.length / 600);
        final y = unit.width - joint.leg * s / 2;
        final z = depth - joint.leg * c / 2;
        for (i in 0...count) {
          final x = (i + 0.5) * unit.length / count;
          final id = unit.id + "/fastener/seam/" + (i + 1);
          unit.rivets.push(Rivet(id, x, y, z, -c, s, 2 * t, 2 * t));
          for (face in [unit, other]) {
            final station = face.index == 1 ? x : face.length - x;
            final line = face.width - joint.leg * s / 2;
            drill(member(face, "ridge-closure"), id, station, line, z, -c, s);
            drill(member(face, "ridge-track"), id, station, line - t * c, z + t * s, -c, s);
          }
        }
      }
    }
    for (seat in unit.bearings) {
      final wall = seat.wall;
      final run = walls.find(w -> w.wall.id == wall.id) ?? throw Exception("Missing seat support");
      final points = seat.section.points;
      final upper = (Math.max(seat.row, points[7].y) + Math.min(seat.row + SteelPreset.DEFAULT.web, points[6].y)) / 2;
      final y = (points[0].y + points[1].y) / 2;
      final z = (points[0].z + points[1].z) / 2;
      final radius = EaveBearing.clipLength / 2;
      function footAt(x:Float):Null<EaveFixing> {
        // Keep the entire bearing footprint clear of the service opening.
        final center = unit.point(x, y, z - depth);
        final datum = wall.vertical ? center.y - wall.bottom() : center.x - wall.left();
        for (rail in run.schedule) {
          if (rail.member.role == "top-track"
            && rail.operations.exists(op -> op.kind == ServiceHole
            && Math.abs(rail.member.component.along + op.station - datum) < (op.diameter ?? 0) / 2 + radius)) {
            return null;
          }
        }
        for (shift in [0, -10, 10]) {
          final p = unit.point(x + shift, y, z - depth);
          final along = wall.vertical ? p.y - wall.bottom() : p.x - wall.left();
          final support = run.schedule.find(e -> e.member.role == "top-track"
            && along >= e.member.component.along + 8 && along <= e.member.component.along + e.member.length - 8);
          if (support == null) continue;
          if (run.schedule.exists(e -> e.member.role == "stud" && Math.abs(along - e.member.component.along
            - (e.member.flipped ? e.member.component.width : 0)) < 7)) {
            continue;
          }
          return EaveFixing(support, along, x + shift);
        }
        return null;
      }
      final system = SteelFraming.track(wall);
      final half = EaveBearing.tieWidth / 2;
      final dir = seat.high ? -1 : 1;
      final side = -dir * (unit.x.x + unit.x.y);
      final chord = member(unit, seat.panel() + "/bottom-track");
      final tieHole = seat.row + (seat.high ? SteelPreset.DEFAULT.web - 20 : 20);
      final edge = seat.tie.points[1];
      final down = EaveBearing.drop - system.flange / 2;
      final wallY = edge.y + down * s;
      final wallZ = edge.z + down * c;
      final separation = radius + half + 2;
      for (j in 0...seat.bays.length) {
        final bay = seat.bays[j];
        final entry = unit.schedule[bay.slot];
        final mid = (bay.lo + bay.hi) / 2;
        final seatName = entry.member.component.id;
        final ties:Array<EaveFixing> = [];
        for (x in stations(mid, bay.hi - mid - half)) {
          final p = unit.point(x, wallY, wallZ - depth);
          final along = wall.vertical ? p.y - wall.bottom() : p.x - wall.left();
          final support = run.schedule.find(e -> e.member.role == "top-track"
            && along >= e.member.component.along + half && along <= e.member.component.along + e.member.length - half);
          if (support == null || run.schedule.exists(e -> e.member.role == "stud"
            && along >= e.member.component.along - 7
            && along <= e.member.component.along + e.member.component.width + 7)) {
            continue;
          }
          if (support.operations.exists(op -> op.kind == FlangeDimple
            && Math.abs(along - support.member.component.along - op.station) < 10)) {
            continue;
          }
          ties.push(EaveFixing(support, along, x));
        }
        // Try the existing seat first. Include exact seat/tie contact limits
        // so rounding to the search grid cannot lose a close-fitting pair.
        final centers = stations(mid, bay.hi - mid - radius);
        for (tie in ties) {
          for (limit in [tie.x - separation, tie.x + separation]) {
            if (limit >= bay.lo + radius && limit <= bay.hi - radius) centers.push(limit);
          }
        }
        centers.sort((a, b) -> {
          final delta = Math.abs(a - mid) - Math.abs(b - mid);
          return if (delta == 0) std.Comparison.compare(a, b) else if (delta < 0) -1 else 1;
        });
        var center = mid;
        var chosen:Null<EaveFixing> = null;
        var matched:Null<EaveFixing> = null;
        for (candidate in centers) {
          final holeAt = footAt(candidate);
          if (holeAt == null) continue;
          final tie = ties.find(f -> Math.abs(f.x - candidate) >= separation - 0.000001);
          // During a standardisation trial, retain the first feasible pair as
          // fallback. Only a centred foot with its tie can displace that pair.
          final centred = holeAt.x == candidate;
          if (chosen == null || (tie != null && (matched == null || centred))) {
            center = candidate;
            chosen = holeAt;
            matched = tie;
          }
          if (tie != null && (!preferCentredFeet || centred)) break;
        }
        final foot = chosen ?? throw Exception('No clear top-track hole for $seatName');
        if (matched != null) {
          final x = matched.x;
          final support = matched.support;
          final along = matched.along;
          final name = "uplift-tie/" + wall.id + "/" + bay.index;
          final tie = seat.addTie(name, x, t);
          unit.schedule.push(tie);
          final upperId = attach(name + "/upper", tie, x, tieHole, 0, 0, -1, t);
          drill(chord, upperId, x, tieHole, 0, 0, -1);
          final lowerId = attach(name + "/wall", tie, x, wallY, wallZ, -dir * c, dir * s, system.thickness);
          drill(support, lowerId, along, side * system.web / 2, support.member.elevation - system.flange / 2, side, 0);
        }
        seat.stations[j] = center - radius;
        final shifted =
          entry.with(member: entry.member.with(component: entry.member.component.with(along: center - radius)));
        unit.schedule[bay.slot] = shifted;
        final id = attach(seatName + "/upper", shifted, center, upper, 0, 0, -1, t);
        drill(chord, id, center, upper, 0, 0, -1);
        final lower = attach(seatName + "/foot", shifted, foot.x, y, z, s, c, system.thickness);
        drill(foot.support, lower, foot.along, 0, foot.support.member.elevation, 0, 1);
      }
      if (seat.tieStations.length == 0) throw Exception('No clear uplift tie location on wall #${wall.id}');
    }
  }
}
