package materia.framing;

import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.SheetPiece.SectionPoint;
import materia.framing.SteelFraming.CutMember;

/** Lattice X/Z elevations. Rivet coordinates are relative to the host underside. */
class LatticeConnections {
  public static function braces(host:String, schedule:Array<MemberSchedule>, pins:Array<Rivet>):Void {
    final chords:Map<String, MemberSchedule> = [];
    for (e in schedule) {
      if (e.member.lattice && e.member.role.endsWith("-track"))
        chords.set(e.member.component.id, e);
    }
    for (entry in schedule) {
      final m = entry.member;
      if (m.braceRise == 0) continue;
      final c = m.component;
      final section = c.section ?? throw Exception("Missing brace section");
      final t = section.thickness;
      final f = c.width;
      final dx = m.braceRun() / m.length;
      final dz = m.braceRise / m.length;
      final y = c.offset - c.depth / 2 + t;
      for (start in [true, false]) {
        final low = start == (dz > 0);
        final chord = chords.get(m.panel + (low ? "/bottom-track" : "/top-track"))
          ?? throw Exception("Missing lattice chord");
        final track = chord.member;
        // Search the overlap of the two flat flange faces, clear of the web,
        // lip, 45 degree tip cuts, post dimples and other fasteners.
        var found = false;
        for (i in 0...45) {
          final distance = 10.0 + i;
          if (distance > m.length / 2 - 5) break;
          final s = start ? distance : m.length - distance;
          for (h in [20, 16, 24, 12, 28, 10, 30]) {
            if (distance + Math.min(h, f - h) < f / 3 + 10) continue;
            final x = c.along + dx * s + dz * h;
            final z = c.base + dz * s - dx * h;
            final height = z - track.component.base;
            final station = x - track.component.along;
            if (height < 9 || height > f - 9 || station < 9 || station > track.length - 9) continue;
            if (chord.operations.exists(op -> (op.kind == FlangeDimple || op.kind == ConnectionHole)
              && Math.abs(op.station - station) < 12)) {
              continue;
            }
            final id = host + "/fastener/" + c.id + (start ? "/start" : "/end");
            pins.push(Rivet(id, x, y, z, 1, 0, t, t, c.id, track.component.id));
            entry.operations.push(MachiningOperation(ConnectionHole, s, diameter: ConnectionPattern.hole,
              bore: Bore(id, y - c.offset, h - f / 2, 1, 0)));
            chord.operations.push(MachiningOperation(ConnectionHole, station, diameter: ConnectionPattern.hole,
              bore: Bore(id, y - track.component.offset, z - track.centerZ(), 1, 0)));
            found = true;
            break;
          }
          if (found) break;
        }
        // Leave an unresolved end visible to the audit when there is no clear seat.
        if (found) {
          final length = Math.min(65.0, m.length / 2 - 2);
          entry.operations.push(MachiningOperation(Swage, start ? 0 : m.length - length,
            length:, step: t, lead: 2, reversed: !start));
        }
      }
    }
  }

  public static function straps(unit:RoofCassette):Void {
    final chords = unit.schedule.filter(e -> e.member.role == "bottom-track");
    chords.sort((a, b) -> std.Comparison.compare(a.member.component.offset, b.member.component.offset));
    final first = chords[0].member.component;
    final last = chords[chords.length - 1].member.component;
    final lo = first.offset - first.depth / 2;
    final hi = last.offset + last.depth / 2;
    final t = unit.joint.gauge;
    final width = 30.0;
    final tips = lowerTips(unit.schedule, t);
    // Each strap runs on one side of every opening and only drills the segments it meets.
    final piece = SheetPiece([
      SectionPoint(lo, -t),
      SectionPoint(hi, -t),
      SectionPoint(hi, 0.0),
      SectionPoint(lo, 0.0)
    ], 0, hi - lo);
    for (side in ["start", "end"]) {
      for (i in 0...Math.floor(unit.length / 10)) {
        final distance = 65 + 5 * i;
        if (distance > unit.length / 2 - 20) break;
        final x = side == "start" ? distance : unit.length - distance;
        if (unit.cuts.exists(cut -> side == "start" ? x + width / 2 + 8 >= cut.start : x - width / 2 - 8 <= cut.end))
          continue;
        final covered = chords.filter(e -> x >= e.member.component.along + width / 2
          && x <= e.member.component.along + e.member.length - width / 2);
        if (tips.exists(tip -> x + width / 2 >= tip.left && x - width / 2 <= tip.right)) continue;
        if (unit.schedule.exists(e -> e.member.panel == "eave"
          && Math.abs(e.member.centerX() - x) < (e.member.length + width) / 2 + 6)) {
          continue;
        }
        if (covered.exists(e -> e.operations.exists(op -> op.kind == FlangeDimple
          && Math.abs(e.member.component.along + op.station - x) < 32))) {
          continue;
        }
        final name = "transverse-strap/" + side;
        final item = WallComponent(name, "Transverse strap", x - width / 2, -t, width, t, hi - lo,
          WallSection(t, 0, true, false), piece.centerY);
        final strap = MemberSchedule(CutMember(item, "Flat strap", width,
          "transverse-strap", -t, false, "transverse", lattice: true, sheetPiece: piece), []);
        unit.schedule.push(strap);
        for (e in covered) {
          final m = e.member;
          final y = m.component.offset;
          final id = unit.id + "/fastener/" + name + "/" + m.panel;
          unit.rivets.push(Rivet(id, x, y, 0, 0, -1, t, t, name, m.component.id));
          strap.operations.push(MachiningOperation(ConnectionHole, width / 2, diameter: ConnectionPattern.hole,
            bore: Bore(id, y - piece.centerY, t / 2, 0, -1)));
          e.operations.push(MachiningOperation(ConnectionHole, x - m.component.along,
            diameter: ConnectionPattern.hole,
            bore: Bore(id, 0, -m.centerZ(), 0, -1)));
        }
        break;
      }
    }
  }

  public static function lowerTips(schedule:Array<MemberSchedule>, t:Float):Array<{left:Float, right:Float}> {
    // The lower diagonal tip can project below the chord. Bound its full
    // unchamfered footprint up to the rivet head, for either brace direction.
    final tips:Array<{left:Float, right:Float}> = [];
    for (entry in schedule) {
      final m = entry.member;
      if (m.braceRise == 0) continue;
      final up = m.braceRise > 0;
      final dx = m.braceRun() / m.length, dz = Math.abs(m.braceRise) / m.length;
      final low = m.component.base + (up ? 0 : m.braceRise);
      final reach = m.component.width * dx - low + t + ConnectionPattern.headHeight + 2;
      if (reach <= 0) continue;
      final extent = m.component.width * dz + dx * reach / dz;
      final x = m.component.along + (up ? 0 : m.braceRun());
      tips.push({left: x - (up ? 0 : extent), right: x + (up ? extent : 0)});
    }
    return tips;
  }
}
