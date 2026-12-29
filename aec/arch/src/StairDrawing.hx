package materia.arch;

import materia.bim.core.Stair;

/** Same plan strokes for the editor and paper output. Arrows point away from this level. */
class StairDrawing {
  public static function lines(s:Stair, upper:Bool, draw:(Float, Float, Float, Float, Bool) -> Void):Void {
    final last = s.strips.length - 1;
    final w = s.spec.width;
    final first = s.strips[0];
    final firstVisible = upper && first.start == first.run ? last : 0;
    for (i in 0...s.strips.length) {
      final f = s.strips[i];
      final p = f.part;
      final start = upper ? f.start : 0;
      if (start >= f.run) continue;
      final cross = f.vertical ? p.x : p.y;
      function segment(a:Float, b:Float, c:Float, d:Float, heavy:Bool):Void {
        if (f.vertical) draw(cross + b, f.at(a), cross + d, f.at(c), heavy);
        else draw(f.at(a), cross + b, f.at(c), cross + d, heavy);
      }
      if (i == 1 && f.regions.length > 1) {
        final lead = f.run - w;
        final back = s.spec.layout.startsWith("u-");
        final flip = (s.spec.layout.endsWith("left") != f.vertical) != (f.sign > 0);
        function edge(a:Float, b:Float, c:Float, d:Float):Void
          segment(a, flip ? f.width - b : b, c, flip ? f.width - d : d, true);
        edge(0, 0, f.run, 0);
        edge(f.run, 0, f.run, f.width);
        edge(f.run, f.width, back ? 0 : lead, f.width);
        edge(0, w, lead, w);
        edge(lead, w, lead, back ? f.width - w : f.width);
        if (back) edge(lead, f.width - w, 0, f.width - w);
      } else {
        for (edge in [0, f.width]) segment(start, edge, f.run, edge, true);
        for (edge in [start, f.run]) segment(edge, 0, edge, f.width, true);
      }
      if (i == 1) {
        for (piece in s.pieces) {
          if (piece.role == "winder") {
            final path = piece.path;
            for (j in [0, path.length - 1]) {
              final a = path[j];
              final b = path[(j + 1) % path.length];
              if (a.u != b.u && a.z != b.z) draw(a.u, a.z, b.u, b.z, false);
            }
          }
        }
        final middle = f.run - w / 2;
        if (s.spec.layout.startsWith("u-")) {
          segment(middle, w / 2, middle, f.width - w / 2, true);
          if (s.spec.winders > 0) segment(f.run - w, f.width / 2, f.run, f.width / 2, false);
        }
        continue;
      }
      if (s.spec.stringerWidth > 0) {
        for (edge in [s.spec.stringerWidth, w - s.spec.stringerWidth])
          segment(start, edge, f.run, edge, false);
      }
      for (j in 1...f.steps) {
        final pos = j * f.going;
        if (pos > start + 1) segment(pos, 0, pos, w, false);
      }
      final centre = w / 2;
      final inset = (f.run - start) * 0.12;
      final join = last > 0 && (!upper || s.strips[1].start == 0);
      final reach = join ? s.strips[1].run - centre : 0;
      final exit = join && !s.spec.layout.startsWith("u-") ? s.strips[1].width - centre : reach;
      final a = i == 0 || !join ? start + inset : -exit;
      final b = i == last ? f.run - inset : f.run + reach;
      segment(a, centre, b, centre, true);
      if (i == (upper ? firstVisible : last)) {
        final tip = Math.min(w * 0.2, inset);
        final end = upper ? Math.max(a, start + inset) : b;
        for (side in [-1, 1]) segment(end, centre, end + (upper ? tip : -tip), centre + side * tip * 0.65, true);
      }
    }
    for (p in s.pieces) {
      if (p.role == "rail") {
        if (p.strip < 0) {
          if (upper) {
            final a = p.path[0].u;
            final b = p.path[1].u;
            for (cross in [p.low, p.high]) {
              if (p.vertical) draw(cross, a, cross, b, true);
              else draw(a, cross, b, cross, true);
            }
          }
          continue;
        }
        final f = s.strips[p.strip];
        if (upper && f.start == f.run) continue;
        final a = upper && p.strip != 1 ? f.at(f.start) : p.path[0].u;
        final b = p.path[1].u;
        final cross = (p.low + p.high) / 2;
        if (p.vertical) draw(cross, a, cross, b, true);
        else draw(a, cross, b, cross, true);
      }
    }
  }
}
