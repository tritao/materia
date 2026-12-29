package materia.framing;

import materia.bim.core.Layer;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution.WallComponent;
import materia.framing.SteelFraming.CutMember;
import materia.framing.WallSheathing.SheathingPiece;

/** Sweep between framing edges, subtracting occupied intervals in each vertical strip. */
class WallInfill {
  public static function append(out:Array<SheathingPiece>, wall:Wall, layer:Layer, height:Float,
      members:Array<CutMember>, joints:Array<Float>, ?head:SteelRoofHead):Void {
    final edges:Array<Float> = [0, wall.span()];
    final cuts:Array<{left:Float, right:Float, low:Float, high:Float}> = [];
    function block(left:Float, right:Float, low:Float, high:Float):Void {
      if (right <= 0 || left >= wall.span()) return;
      edges.push(Math.max(0, left));
      edges.push(Math.min(wall.span(), right));
      cuts.push({left: left, right: right, low: low, high: high});
    }
    if (!wall.independent()) {
      for (p in out) {
        if (p.face == "wrap-face") {
          final c = p.component;
          if (c.along + c.width <= wall.assembly.exteriorFinish) block(0, c.along + c.width, 0, height);
          else block(c.along, wall.span(), 0, height);
        }
      }
    }
    for (m in members) {
      final c = m.component;
      if (m.role == "top-track" && head != null) continue;
      block(c.along, c.along + c.width, c.base, c.base + c.height);
    }
    final liner = wall.assembly.openingLiner?.thickness ?? 0;
    for (opening in wall.openings) {
      final o = opening.framingCut();
      final start = o.along - wall.startTrim;
      block(start - liner, start + o.width + liner, o.cutBase() - liner, o.sill + o.height + liner);
    }
    for (x in joints) {
      for (stop in [x - layer.jointSetback, x + layer.jointSetback]) {
        if (stop > 0 && stop < wall.span()) edges.push(stop);
      }
    }
    edges.sort((a, b) -> std.Comparison.compare(a, b));
    cuts.sort((a, b) -> std.Comparison.compare(a.low, b.low));
    final flange = SteelFraming.track(wall).flange;
    for (i in 1...edges.length) {
      final x = edges[i - 1];
      final end = edges[i];
      if (end - x < 0.000001) continue;
      var bottom = 0.0;
      function fill(top:Float):Void {
        var left = x;
        while (left < end - 0.000001) {
          final width = Math.min(600, end - left);
          var z = bottom;
          while (z < top - 0.000001) {
            var h = Math.min(2400, top - z);
            for (stop in [layer.workshopBase, layer.workshopTop]) {
              if (stop > z) h = Math.min(h, stop - z);
            }
            final c = WallComponent(PieceIdentity.boardComponentId(layer.id, left, z, width, h), layer.material,
              left, z, width, h, layer.thickness);
            final piece = SheathingPiece(c, layer.material, layer.thickness, "cavity", source: layer,
              closing: layer.waits(joints, left + width / 2, z + h / 2));
            final roof = head;
            if (roof == null) out.push(piece);
            else WallSheathing.clip(out, piece, roof, flange);
            z += h;
          }
          left += width;
        }
      }
      for (cut in cuts) {
        if (cut.left >= end || cut.right <= x) continue;
        if (cut.low > bottom) fill(Math.min(height, cut.low));
        bottom = Math.max(bottom, cut.high);
      }
      fill(height);
    }
  }
}
