package materia.framing;

import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedWallFraming;
import materia.framing.SheetPiece.SectionPoint;
import materia.framing.SteelFraming.CutMember;

/** Developed strip centreline in wall elevation. Stations start at the left cut. */
struct StrapLine {
  public final x:Float;
  public final z:Float;
  public final dx:Float;
  public final dz:Float;
  public final width:Float;
  public final targets:Array<String>;

  public function along(s:Float, offset:Float = 0):Float return x + dx * s - dz * offset;
  public function height(s:Float, offset:Float = 0):Float return z + dz * s + dx * offset;
}

class WallStraps {
  public static function apply(run:ResolvedWallFraming):Void {
    final w = run.wall;
    final spec = w.bracing;
    if (spec == null || (spec.pattern == "none" && spec.bridge == 0)) return;
    function fail(reason:String):Void throw Exception('Bracing on #${w.id}: $reason');
    if (w.panelBreak != null) fail("Use separate walls for independently braced panels");
    if (w.steelRoofHead || run.schedule.exists(e -> e.member.trackSlope != 0)) fail("Straps require a level head");
    final rule = w.fastening ?? materia.bim.core.WallFastening.defaults;
    final edge = rule.edgeDistance;
    final width = spec.width;
    final t = spec.gauge;
    if (width < 2 * edge) fail("Strap width must cover both edge distances");
    final studs = run.schedule.filter(e -> e.member.role == "stud");
    final first = studs.find(e -> e.member.component.id == "end-start");
    final last = studs.find(e -> e.member.component.id == "end-end");
    if (first == null || last == null) throw Exception('Missing strap end stud on #${w.id}');
    final panel = first.member.panel;
    final inset = Math.min(7, first.member.component.width / 2 - edge);
    final left = first.member.centerX() + inset;
    final right = last.member.centerX() - inset;
    final track = run.schedule.find(e -> e.member.role == "top-track")
      ?? throw Exception('Missing wall top track on #${w.id}');
    final wallHeight = track.member.elevation;
    final low = 150.0;
    final high = wallHeight - low;
    if (right - left < 2 * edge || high <= low) fail("Insufficient span or height");
    final system = SteelFraming.preset(w);
    function add(name:String, side:Float, a:Float, b:Float):Void {
      final id = "wall-strap/" + name;
      final span = right - left;
      final rise = b - a;
      final distance = Math.sqrt(span * span + rise * rise);
      final length = distance + 2 * edge;
      final dx = span / distance;
      final dz = rise / distance;
      final line = StrapLine(left - edge * dx, a - edge * dz, dx, dz, width, []);
      final x = line.x - Math.abs(dz) * width / 2;
      final z = Math.min(line.z, line.height(length)) - dx * width / 2;
      final extent = dx * length + Math.abs(dz) * width;
      final height = Math.abs(dz) * length + dx * width;
      if (x < 0 || x + extent > w.span() || z < 50 || z + height > wallHeight - 50)
        fail("Strip exceeds the clear wall face");
      if (run.sheathing.exists(p -> p.component.offset * side > 0)) fail("Selected face is covered by sheathing");
      for (o in w.openings) {
        final start = o.along - w.startTrim;
        final za = a + (start - left) * dz / dx;
        final zb = za + o.width * dz / dx;
        if (Math.max(za, zb) + width / (2 * dx) >= o.cutBase()
          && Math.min(za, zb) - width / (2 * dx) <= o.sill + o.height) {
          fail('Strip crosses opening #${o.id}');
        }
      }
      final y = side * system.web / 2;
      final item = WallComponent(id, "Wall strap " + name, x, z, extent, height, t,
        WallSection(t, 0, true, false), y + side * t / 2);
      final piece = SheetPiece([
        SectionPoint(0.0, 0.0),
        SectionPoint(t, 0.0),
        SectionPoint(t, width * 1.0),
        SectionPoint(0.0, width * 1.0)
      ],
        0, width);
      final entry = MemberSchedule(CutMember(item, 'Strap ${width}x$t', length, "wall-strap", line.z, false,
        panel, sheetPiece: piece, strap: line), []);
      for (e in studs) {
        final m = e.member;
        final c = m.component;
        final at = if (c.id == "end-start") left else if (c.id == "end-end") right else m.centerX();
        final station = edge + (at - left) / dx;
        final h = line.height(station);
        final s = h - c.base;
        if (s < 0 || s > m.length) {
          if (c.id == "end-start" || c.id == "end-end") fail("Unsupported strap end");
          continue;
        }
        if (station < edge - 0.001 || station > length - edge + 0.001 || s < edge || s > m.length - edge
          || c.offset != 0) {
          fail('Insufficient bearing on ${c.id}');
        }
        for (op in e.operations) {
          if (op.kind == ConnectionHole && op.bore?.dy == -side) continue;
          final margin = Math.max(12, edge) + (op.diameter ?? 0) / 2;
          if (s >= op.station - margin && s <= op.station + (op.length ?? 0) + margin)
            fail('Fixing conflicts with ${op.kind} on ${c.id}');
        }
        final key = w.id + "/fastener/" + id + "/" + c.id;
        final pin = Rivet(key, at, y, h, side, 0, t, system.thickness, id, c.id, code: rule.rivet);
        entry.operations.push(MachiningOperation(ConnectionHole, station, diameter: pin.spec().hole,
          bore: Bore(key, -side * t / 2, 0, side, 0), mate: c.id));
        e.operations.push(MachiningOperation(ConnectionHole, s, diameter: pin.spec().hole,
          bore: Bore(key, y, 0, side, 0, x: at - m.centerX()), mate: id));
        line.targets.push(c.id);
        run.rivets.push(pin);
      }
      run.schedule.push(entry);
    }
    final face = rule.flangeSide == "positive" ? 1.0 : -1.0;
    if (spec.pattern == "rising" || spec.pattern == "cross") add("rising", face, low, high);
    if (spec.pattern == "falling" || spec.pattern == "cross") {
      add("falling", spec.pattern == "cross" ? -face : face,
        high, low);
    }
    if (spec.bridge > 0) add("bridge", spec.pattern == "none" ? face : -face, spec.bridge, spec.bridge);
  }
}
