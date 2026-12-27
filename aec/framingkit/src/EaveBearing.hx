package framingkit;

import bimkit.core.Wall;
import bimkit.core.WallContribution.WallComponent;
import bimkit.core.WallContribution.WallSection;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.SheetPiece.SectionPoint;
import framingkit.SteelFraming.CutMember;

/** Section in horizontal uphill distance and height above the wall top track. */
class EaveBearing {
  public final wall:Wall;
  public final start:Float;
  public final end:Float;
  public final center:Float;
  public final row:Float;
  public final high:Bool;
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

  public function new(unit:RoofCassette, wall:Wall, center:Float, ?extension:{start:Float, end:Float},
      high:Bool = false) {
    this.high = high;
    this.wall = wall;
    this.center = center;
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
    if (run > 130 || h <= t + t / c) throw new Exception('Increase roof overhang for bearing on #${wall.id}');
    final top = h + run * s / c;
    final points = [
      new SectionPoint(foot, 0.0), new SectionPoint(foot + 40, 0.0), new SectionPoint(foot + 40, t),
      new SectionPoint(foot + t, t),
      new SectionPoint(foot + t, h + t * s / c - t / c), new SectionPoint(foot + run + t * s, top - t * c),
      new SectionPoint(foot + run, top), new SectionPoint(foot, h)
    ];
    // Inverse rotation into cassette coordinates relative to the underside datum.
    final z0 = rise(0);
    function local(v:SectionPoint):SectionPoint {
      final dx = v.y - d * s, dz = v.z - z0 - d * s * s / c;
      return new SectionPoint(c * dx + s * dz, c * dz - s * dx);
    }
    section = new SheetPiece(points.map(local), 0, 40 + h + run / c - t - t * (1 - s) / c);
    // The vertical leg wraps the exterior flange of the wall top track.
    final dir = high ? -1 : 1;
    final out = center - dir * SteelFraming.track(wall).web / 2;
    final tip = (row + (high ? SteelPreset.DEFAULT.web - 40 : 40)) * c + d * s;
    tie = new SheetPiece([
      local(new SectionPoint(out - dir * t, -drop)), local(new SectionPoint(out, -drop)),
      local(new SectionPoint(out, rise(out) - t / c)), local(new SectionPoint(tip + t * s, rise(tip) - t * c)),
      local(new SectionPoint(tip, rise(tip))), local(new SectionPoint(out - dir * t, rise(out - dir * t)))
    ], 0, 0, 90 + dir * unit.joint.angle, t);
  }

  public function addTie(id:String, x:Float, gauge:Float):MemberSchedule {
    final base = tie.centerZ - tie.height / 2;
    tieStations.push(x - tieWidth / 2);
    final item = new WallComponent(id, "Folded uplift tie", x - tieWidth / 2, base, tieWidth,
      tie.height, tie.width, new WallSection(gauge, 0, true, false), tie.centerY);
    return new MemberSchedule(new CutMember(item, "Uplift tie", tieWidth, "uplift-tie", base, false,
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
      final item = new WallComponent("eave-seat/" + wall.id + "/" + i, "Folded eave seat", x, base,
        clipLength, section.height, section.width, new WallSection(gauge, 0, true, false), section.centerY);
      schedule.push(new MemberSchedule(new CutMember(item, "Eave seat", clipLength, "eave-seat", base, false,
        "eave", wall.id, lattice: true, sheetPiece: section), []));
    }
    if (stations.length == 0) throw new Exception('No clear seat location on wall #${wall.id}');
  }
}
