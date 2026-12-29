package materia.framing;

import materia.bim.core.Slab;
import materia.bim.core.WallContribution.WallComponent;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.WallSheathing.SheathingPiece;

/** XY stock rectangles. Offset is the centre height relative to the frame underside. */
class CeilingLining {
  public static function pieces(panel:Slab, schedule:Array<MemberSchedule>):Array<SheathingPiece> {
    final result:Array<SheathingPiece> = [];
    final spec = panel.ceiling;
    if (spec == null) return result;
    final w = panel.across();
    final d = panel.span();
    function tile(role:String, material:String, x:Float, y:Float, width:Float, depth:Float,
        thickness:Float, z:Float, maxX:Float, maxY:Float):Void {
      var left = x;
      while (left < x + width - 0.000001) {
        final dx = Math.min(maxX, x + width - left);
        var bottom = y;
        while (bottom < y + depth - 0.000001) {
          final dy = Math.min(maxY, y + depth - bottom);
          final c = WallComponent(PieceIdentity.ceilingComponentId(role, left, bottom, dx, dy), material, left,
            bottom, dx, dy, thickness, offset: z);
          result.push(SheathingPiece(c, material, thickness, role));
          bottom += dy;
        }
        left += dx;
      }
    }
    final t = spec.board();
    if (t > 0) {
      tile("lining", spec.lining == "mgo" ? "MGO" : "Gypsum", 0, 0, w, d, t, -t / 2,
        (spec.direction == "x") != panel.turned ? 2400 : 1200, (spec.direction == "x") != panel.turned ? 1200 : 2400);
    }
    if (spec.insulation > 0) {
      final joists = schedule.filter(e -> e.member.role == "joist");
      joists.sort((a, b) -> std.Comparison.compare(a.member.component.along, b.member.component.along));
      final edge = joists[0].member.component.width;
      for (i in 1...joists.length) {
        final left = joists[i - 1].member.component.along + edge;
        tile("insulation", "Rock wool", left, edge, joists[i].member.component.along - left, d - 2 * edge,
          spec.insulation, panel.thickness / 2, 600, 2400);
      }
    }
    return result;
  }
}
