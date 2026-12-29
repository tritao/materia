package materia.framing;

import materia.bim.core.RoofOpening;
import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.SteelFraming.CutMember;
import std.text.StringBuilder;

/** Developed clearance for a vertical roof opening including its flashing. */
class CassetteOpening {
  public static function report(units:Array<RoofCassette>):String {
    final csv = StringBuilder();
    csv.append("cassette,opening,clear_left_mm,clear_right_mm,clear_low_mm,clear_high_mm,left_header_outer_mm,right_header_outer_mm\n");
    for (unit in units) {
      for (cut in unit.cuts)
        csv.append('${SteelFraming.quote(unit.id)},${SteelFraming.quote(cut.id)},${cut.left},${cut.right},${cut.low},${cut.high},${cut.start},${cut.end}\n');
    }
    return csv.toString();
  }

  public final left:Float;
  public final right:Float;
  public final low:Float;
  public final high:Float;
  // Outer edges of the two channels below the interrupted lower chords.
  public private(set) var start:Float;
  public private(set) var end:Float;

  function new(public final id:String, l:Float, r:Float, b:Float, h:Float) {
    left = l;
    right = r;
    low = b;
    high = h;
    start = l;
    end = r;
  }

  public static function project(unit:RoofCassette, cut:RoofOpening):Null<CassetteOpening> {
    final c = unit.normal.z;
    final s = unit.y.z;
    final dx = cut.x - unit.origin.x;
    final dy = cut.y - unit.origin.y;
    final x = dx * unit.x.x + dy * unit.x.y;
    final y = (dx * unit.y.x + dy * unit.y.y) / (c * c);
    if (y < 0 || y > unit.width) return null;
    var halfX = 0.0;
    var halfY = 0.0;
    for (p in cut.envelope()) {
      halfX = Math.max(halfX, Math.abs((p.x - cut.x) * unit.x.x + (p.y - cut.y) * unit.x.y));
      halfY = Math.max(halfY, Math.abs((p.x - cut.x) * unit.y.x + (p.y - cut.y) * unit.y.y) / (c * c));
    }
    // World uphill distance is c*v - s*w. Sweep from below the lower
    // chord to the top of the tapered insulation, with 10 mm clearance.
    final below = unit.roof.spec.thickness + SteelPreset.DEFAULT.flange;
    final above = 20 + 0.015 * unit.width;
    return CassetteOpening(cut.id, x - halfX - 10, x + halfX + 10, y - halfY - below * s / c - 10,
      y + halfY + above * s / c + 10);
  }

  public static function frame(u:RoofCassette, first:Float, last:Float):Array<MemberSchedule> {
    final system = SteelPreset.DEFAULT;
    final web = system.web;
    final t = system.thickness;
    final pitch = u.roof.spec.cassetteSpacing;
    final rows:Array<MemberSchedule> = [];
    final gap = 10.0;
    final step = web + gap;
    if (pitch < step) throw Exception("Leave clearance between opening joists");
    function row(name:String, y:Float, x:Float, length:Float):MemberSchedule {
      final entries = LatticeJoist.resolve(system, length, u.roof.spec.thickness, 600, u.roof.spec.cassettePattern, {
        slot: name,
        offset: y,
        ridge: u.neighbor != 0 && name == "end"
      });
      var chord:Null<MemberSchedule> = null;
      for (entry in entries) {
        final m = entry.member;
        final placed = x == 0
          ? entry : entry.with(member: m.with(component: m.component.with(along: m.component.along + x)));
        rows.push(placed);
        if (m.role == "bottom-track") chord = placed;
      }
      return chord ?? throw Exception("Missing opening chord");
    }
    var number = 0;
    function infill(a:Float, b:Float):Void {
      final count = Math.ceil((b - a) / pitch);
      if (count < 1 || (b - a) / count < step)
        throw Exception("Insufficient clearance between opening trimmers and roof supports");
      for (i in 1...count) row("infill" + (++number), a + (b - a) * i / count, 0, u.length);
    }
    row("start", first, 0, u.length);
    var previous = first;
    final sorted = u.cuts.copy();
    sorted.sort((a, b) -> std.Comparison.compare(a.low, b.low));
    while (sorted.length > 0) {
      final cut = sorted.shift() ?? throw Exception("Missing roof opening");
      final group = [cut];
      while (sorted.length > 0 && Math.abs(sorted[0].low - cut.low) < 0.001
        && Math.abs(sorted[0].high - cut.high) < 0.001) {
        group.push(sorted.shift() ?? throw Exception("Missing roof opening"));
      }
      group.sort((a, b) -> std.Comparison.compare(a.left, b.left));
      final bottom = cut.low - web - step;
      final top = cut.high + step;
      if (bottom < previous + step || top > last - step)
        throw Exception('Move opening #${cut.id} clear of eaves, ridge and adjacent trimmer rows');
      infill(previous, bottom);
      final trimmers:Array<MemberSchedule> = [];
      final base = rows.length;
      for (i in 0...4) {
        final y = [bottom, bottom + step, top - step, top][i];
        trimmers.push(row("trimmer/" + cut.id + "/" + (i + 1), y, 0, u.length));
      }
      final fullRows = rows.slice(base);
      final tips = LatticeConnections.lowerTips(fullRows, t);
      final posts = [for (e in fullRows) if (e.member.role == "stud")
        e.member.component.along + (e.member.flipped ? e.member.component.width : 0)];
      final overlap = 30.0;
      final segments:Array<{x:Float, length:Float}> = [];
      var from = 0.0;
      for (o in group) {
        function edge(left:Bool):Float {
          for (i in 0...121) {
            final x = left ? o.left - web - i * 2 : o.right + i * 2;
            if (tips.exists(p -> p.left <= x + web + 4 && p.right >= x - 4)) continue;
            final pin = x + (left ? overlap / 2 : web - overlap / 2);
            if (posts.exists(p -> Math.abs(p - pin) < 10)) continue;
            return left ? x : x + web;
          }
          throw Exception('No clear header at #${o.id}');
        }
        o.start = edge(true);
        o.end = edge(false);
        segments.push({x: from, length: o.start + overlap - from});
        from = o.end - overlap;
      }
      segments.push({x: from, length: u.length - from});
      for (segment in segments) {
        if (segment.length < 300)
          throw Exception('Insufficient joist length beside opening #${cut.id}');
      }
      final count = Math.ceil((cut.high - cut.low + web) / pitch);
      final shortened:Array<Array<MemberSchedule>> = [for (_ in segments) []];
      for (i in 1...count) {
        final y = cut.low - web + (cut.high - cut.low + web) * i / count;
        if (y < cut.low + gap
          || y + web > cut.high - gap) {
          throw Exception('Insufficient row clearance at #${cut.id}');
        }
        for (j in 0...segments.length) {
          final a = segments[j];
          shortened[j].push(row("short/" + cut.id + "/" + i + "/" + j, y, a.x, a.length));
        }
      }
      for (j in 0...group.length) {
        for (side in 0...2) {
          final o = group[j];
          final left = side == 0;
          final x = left ? o.start : o.end - web;
          rows.push(o.header(u, left, x, bottom, top + web - bottom, overlap, trimmers.concat(shortened[j + side])));
        }
      }
      previous = top;
    }
    infill(previous, last);
    row("end", last, 0, u.length);
    return rows;
  }

  // The downturned C section runs uphill under the chord webs. Header stations
  // are measured from its downhill end, chord stations from the local cut end.
  function header(u:RoofCassette, left:Bool, x:Float, bottom:Float, length:Float, overlap:Float,
      chords:Array<MemberSchedule>):MemberSchedule {
    final system = SteelPreset.DEFAULT;
    final web = system.web;
    final t = system.thickness;
    final name = "opening-header/" + id + (left ? "/left" : "/right");
    final item = WallComponent(name, "Opening header #" + id, x, -system.flange, web, system.flange, length,
      WallSection(t, system.lip, true, true), bottom + length / 2);
    final entry = MemberSchedule(CutMember(item, system.profile, length, "opening-header", -system.flange,
      true,
      "opening", id, lattice: true), []);

    for (e in chords) {
      final chord = e.member;
      final c = chord.component;
      final pos = x + (left ? overlap / 2 : web - overlap / 2);
      final pin = u.id + "/fastener/" + name + "/" + chord.panel;
      final station = pos - c.along;
      if (station < 10
        || station > chord.length - 10) {
        throw Exception('Insufficient header overlap at #${id}');
      }
      u.rivets.push(Rivet(pin, pos, c.offset, 0, 0, -1, t, t, name, c.id));
      entry.operations.push(MachiningOperation(ConnectionHole, c.offset - bottom,
        diameter: ConnectionPattern.hole,
        bore: Bore(pin, 0, system.flange / 2, 0, -1, x: pos - x - web / 2)));
      e.operations.push(MachiningOperation(ConnectionHole, station, diameter: ConnectionPattern.hole,
        bore: Bore(pin, 0, -chord.centerZ(), 0, -1)));
    }
    return entry;
  }
}
