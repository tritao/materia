package materia.framing;

import materia.bim.core.Wall;
import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.SheetPiece.SectionPoint;
import materia.framing.SteelFraming.CutMember;

/** Section in horizontal uphill distance and height above the wall top track. */
class EaveBearing {
  public final start:Float;
  public final end:Float;
  public final row:Float;
  public function panel():String return high ? "lattice/end" : "lattice/start";
  public final section:SheetPiece;
  public final tie:SheetPiece;
  public final tieStations:Array<Float> = [];
  public static inline final tieWidth = 30.0;
  public static inline final drop = 36.0;
  public final stations:Array<Float> = [];
  public final bays:Array<{index:Int, lo:Float, hi:Float, slot:Int}> = [];
  public static inline final clipLength = 40.0;
  public static inline final clearance = 25.0;

  public function new(unit:RoofCassette, public final wall:Wall, public final center:Float, ?extension:{
    start:Float,
    end:Float
  },
      public final high:Bool = false) {
    // Project the steel run, including corner returns, onto the signed cassette axis.
    final origin = (wall.left() - unit.origin.x) * unit.x.x + (wall.bottom() - unit.origin.y) * unit.x.y;
    final direction = wall.vertical ? unit.x.y : unit.x.x;
    final a = origin - (extension?.start ?? 0.0) * direction;
    final b = origin + (wall.span() + (extension?.end ?? 0.0)) * direction;
    start = Math.max(0, Math.min(a, b));
    end = Math.min(unit.length, Math.max(a, b));
    final spec = unit.roof.spec;
    final c = unit.normal.z, s = unit.y.z, d = spec.thickness;
    final t = unit.joint.gauge;
    row = Math.min(unit.width - SteelPreset.DEFAULT.web,
      Math.max(0, (center - d * s) / c - SteelPreset.DEFAULT.web / 2));
    final wallTop = high ? SteelRoofHead.highTop(unit.roof, wall) - unit.origin.z + d : spec.overhang * s / c;
    function rise(y:Float):Float return (clearance + y * s) / c - wallTop;
    // Folded channel with a horizontal foot and a parallel-to-roof upper leg.
    final foot = center - 20;
    final h = rise(foot);
    final run = Math.max(40, row * c + d * s + 30 - foot);
    if (run > 130 || h <= t + t / c) throw Exception('Increase roof overhang for bearing on #${wall.id}');
    final top = h + run * s / c;
    final points = [
      SectionPoint(foot, 0.0), SectionPoint(foot + 40, 0.0), SectionPoint(foot + 40, t),
      SectionPoint(foot + t, t),
      SectionPoint(foot + t, h + t * s / c - t / c), SectionPoint(foot + run + t * s, top - t * c),
      SectionPoint(foot + run, top), SectionPoint(foot, h)
    ];
    // Inverse rotation into cassette coordinates relative to the underside datum.
    final z0 = rise(0);
    function local(v:SectionPoint):SectionPoint {
      final dx = v.y - d * s;
      final dz = v.z - z0 - d * s * s / c;
      return SectionPoint(c * dx + s * dz, c * dz - s * dx);
    }
    section = SheetPiece(points.map(local), 0, 40 + h + run / c - t - t * (1 - s) / c);
    // The vertical leg wraps the exterior flange of the wall top track.
    final dir = high ? -1 : 1;
    final out = center - dir * SteelFraming.track(wall).web / 2;
    final tip = (row + (high ? SteelPreset.DEFAULT.web - 40 : 40)) * c + d * s;
    tie = SheetPiece([
      local(SectionPoint(out - dir * t, -drop)), local(SectionPoint(out, -drop)),
      local(SectionPoint(out, rise(out) - t / c)), local(SectionPoint(tip + t * s, rise(tip) - t * c)),
      local(SectionPoint(tip, rise(tip))), local(SectionPoint(out - dir * t, rise(out - dir * t)))
    ], 0, 0, 90 + dir * unit.joint.angle, t);
  }

  public function addTie(id:String, x:Float, gauge:Float):MemberSchedule {
    final base = tie.centerZ - tie.height / 2;
    tieStations.push(x - tieWidth / 2);
    final item = WallComponent(id, "Folded uplift tie", x - tieWidth / 2, base, tieWidth,
      tie.height, tie.width, WallSection(gauge, 0, true, false), tie.centerY);
    return MemberSchedule(CutMember(item, "Uplift tie", tieWidth, "uplift-tie", base, false,
      "eave", wall.id, lattice: true, sheetPiece: tie), []);
  }

  public function append(schedule:Array<MemberSchedule>, gauge:Float):Void {
    final posts = [for (e in schedule) if (e.member.panel == panel() && e.member.role == "stud")
      e.member.component.along];
    posts.sort((a, b) -> std.Comparison.compare(a, b));
    for (i in 1...posts.length) {
      final lo = Math.max(start, posts[i - 1] + SteelPreset.DEFAULT.flange + 40);
      final hi = Math.min(end, posts[i] - 40);
      if (hi - lo < clipLength) continue;
      final x = (lo + hi - clipLength) / 2;
      bays.push({index: i, lo: lo, hi: hi, slot: schedule.length});
      stations.push(x);
      final base = section.centerZ - section.height / 2;
      final item = WallComponent("eave-seat/" + wall.id + "/" + i, "Folded eave seat", x, base,
        clipLength, section.height, section.width, WallSection(gauge, 0, true, false), section.centerY);
      schedule.push(MemberSchedule(CutMember(item, "Eave seat", clipLength, "eave-seat", base, false,
        "eave", wall.id, lattice: true, sheetPiece: section), []));
    }
    if (stations.length == 0) throw Exception('No clear seat location on wall #${wall.id}');
  }
}
