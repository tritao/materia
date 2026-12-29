package materia.bim.core;

import materia.bim.core.RoofSurface.RoofVertex;

private typedef Rect = {l:Float, b:Float, r:Float, t:Float}
private typedef Front = {horizontal:Bool, side:Int, at:Float, start:Float, end:Float}

/** Orthogonal footprint in mm. The union of maximal contained rectangles
    eroded by d is the footprint eroded by a square of radius d: every
    contained square belongs to at least one maximal rectangle. */
internal class RoofFootprint {
  final margin:Int;
  final xs:Array<Float>;
  final ys:Array<Float>;
  final rows:Array<Array<Bool>>;
  public final area:Float;

  static function sorted(values:Array<Float>):Array<Float> {
    values.sort((a, b) -> std.Comparison.compare(a, b));
    return [for (i in 0...values.length) if (i == 0 || values[i] != values[i - 1]) values[i]];
  }

  public function new(level:Storey, overhang:Int, ?adjusted:Array<Rect>) {
    margin = overhang;
    final boxes:Array<Rect> = adjusted ?? [];
    function include(l:Float, b:Float, r:Float, t:Float):Void {
      boxes.push({l: l - overhang, b: b - overhang, r: r + overhang, t: t + overhang});
    }
    if (adjusted == null) {
      for (space in level.spaces) {
        for (p in space.parts) include(p.x, p.y, p.east(), p.north());
      }
      for (w in level.walls) {
        if (!w.independent()) include(w.left(), w.bottom(), w.right(), w.top());
      }
    }
    final lines = [for (box in boxes) box.b];
    for (box in boxes) lines.push(box.t);
    final cuts = sorted(lines);
    // Coalesce room seams before computing the rectangle decomposition.
    final strips:Array<Array<Rect>> = [];
    final horizontal:Array<Float> = [];
    ys = [];
    for (i in 1...cuts.length) {
      final y = cuts[i - 1];
      final active = boxes.filter(box -> box.b <= y && box.t > y);
      active.sort((a, b) -> std.Comparison.compare(a.l, b.l));
      final spans:Array<Rect> = [];
      for (box in active) {
        if (spans.length == 0 || spans[spans.length - 1].r < box.l) {
          spans.push({l: box.l, r: box.r, b: y, t: cuts[i]});
        }
        else {
          final last = spans[spans.length - 1];
          spans[spans.length - 1] = {l: last.l, r: Math.max(last.r, box.r), b: last.b, t: last.t};
        }
      }
      if (strips.length > 0) {
        final prev = strips[strips.length - 1];
        var same = prev.length == spans.length;
        if (same) {
          for (j in 0...prev.length) {
            if (prev[j].l != spans[j].l || prev[j].r != spans[j].r) same = false;
          }
        }
        if (same) continue;
      }
      for (span in spans) {
        horizontal.push(span.l);
        horizontal.push(span.r);
      }
      ys.push(y);
      strips.push(spans);
    }
    ys.push(cuts[cuts.length - 1]);
    xs = sorted(horizontal);
    rows = [];
    var sum = 0.0;
    for (i in 0...strips.length) {
      final row:Array<Bool> = [];
      for (j in 1...xs.length) {
        final x = xs[j - 1];
        final inside = strips[i].exists(span -> span.l <= x && span.r > x);
        row.push(inside);
        if (inside) sum += (xs[j] - x) * (ys[i + 1] - ys[i]);
      }
      rows.push(row);
    }
    area = sum;
  }

  /** Disjoint strips of the roof envelope outside finished wall faces. */
  public function outside(left:Float, bottom:Float, right:Float, top:Float):Array<Rect> {
    final cuts = sorted([bottom, top].concat(ys.filter(y -> y > bottom && y < top)));
    final gaps:Array<Rect> = [];
    for (i in 1...cuts.length) {
      final b = cuts[i - 1];
      final t = cuts[i];
      var cursor = left;
      for (j in 0...rows.length) {
        if (ys[j] <= b && b < ys[j + 1]) {
          for (k in 0...rows[j].length) {
            if (rows[j][k]) {
              if (xs[k] > cursor) gaps.push({l: cursor, b: b, r: Math.min(right, xs[k]), t: t});
              cursor = Math.max(cursor, xs[k + 1]);
              if (cursor >= right) break;
            }
          }
        }
      }
      if (cursor < right) gaps.push({l: cursor, b: b, r: right, t: t});
    }
    return gaps;
  }

  public function rectangular():Bool return xs.length == 2 && ys.length == 2;

  function maximal():Array<Rect> {
    final result:Array<Rect> = [];
    function contains(i:Int, from:Int, to:Int):Bool {
      if (i < 0 || i >= rows.length) return false;
      for (x in from...to) {
        if (!rows[i][x]) return false;
      }
      return true;
    }
    for (i in 0...rows.length) {
      final mask = rows[i].copy();
      for (j in i...rows.length) {
        var start = 0;
        var any = false;
        for (x in 0...xs.length) {
          if (x < mask.length && mask[x] && rows[j][x]) {
            any = true;
            continue;
          }
          if (x < mask.length) mask[x] = false;
          if (start < x && !contains(i - 1, start, x) && !contains(j + 1, start, x))
            result.push({l: xs[start], r: xs[x], b: ys[i], t: ys[j + 1]});
          start = x + 1;
        }
        if (!any) break;
      }
    }
    return result;
  }

  /** Trace exposed horizontal and vertical spans of the inset union. */
  static function fronts(active:Array<Rect>):Array<Front> {
    final result:Array<Front> = [];
    for (horizontal in [true, false]) {
      final rects = [for (q in active) horizontal
        ? q
        : {l: q.b, r: q.t, b: q.l, t: q.r}];
      final lines = [for (q in rects) q.b];
      for (q in rects) lines.push(q.t);
      for (at in sorted(lines)) {
        final crossing = rects.filter(q -> q.b <= at && q.t >= at);
        final ends = [for (q in crossing) q.l];
        for (q in crossing) ends.push(q.r);
        final stops = sorted(ends);
        for (i in 1...stops.length) {
          final x = stops[i - 1];
          var below = false;
          var above = false;
          for (q in crossing) {
            if (q.l <= x && q.r > x) {
              if (q.b < at) below = true;
              if (q.t > at) above = true;
            }
          }
          if (below == above) continue;
          final side = above ? 1 : -1;
          final last = result.length == 0 ? null : result[result.length - 1];
          if (last != null && last.horizontal == horizontal && last.at == at && last.side == side && last.end == x) {
            result[result.length - 1] = {
              horizontal: last.horizontal,
              side: last.side,
              at: last.at,
              start: last.start,
              end: stops[i]
            };
          }
          else {
            result.push({horizontal: horizontal, side: side, at: at, start: x, end: stops[i]});
          }
        }
      }
    }
    return result;
  }

  /** A stationary gable end is allowed only where both adjoining runs turn
      inward. Fixing a re-entrant side would require a vertical step. */
  public function ends(level:Storey, overrides:Array<RoofEnd.GableSpec>, slopes:Array<RoofEnd.SlopeSpec>,
      eaves:Array<RoofEnd.EaveSpec>):Result<Array<RoofEnd>, String> {
    final result:Array<RoofEnd> = [];
    final outline = fronts(maximal());
    final matched = Map<String, Bool>();
    for (edge in outline) {
      function convex(u:Float, side:Int):Bool {
        return outline.exists(e -> e.horizontal != edge.horizontal && e.at == u && e.side == side
          && (edge.side > 0 ? e.start : e.end) == edge.at);
      }
      if (!convex(edge.start, 1) || !convex(edge.end, -1)) continue;
      final face = if (edge.horizontal)(if (edge.side > 0) "south" else "north") else if (edge.side > 0) "west"
        else "east";
      final owners:Array<String> = [];
      for (span in level.boundaries) {
        if (span.neighbor != null || '${span.face}'.toLowerCase() != face) continue;
        final at = edge.horizontal ? span.y1 : span.x1;
        final a = edge.horizontal ? span.x1 : span.y1;
        final b = edge.horizontal ? span.x2 : span.y2;
        if (b <= edge.start || a >= edge.end) continue;
        // Match the projected wall face, or the bare room edge on an open side.
        var outer = at * 1.0;
        for (wall in level.walls) {
          if (wall.owner == span.owner && wall.face == face
            && wall.x == span.x1 && wall.y == span.y1) {
            outer -= edge.side * wall.assembly.thickness / 2;
          }
        }
        if (outer - edge.side * margin == edge.at && !owners.contains(span.owner)) owners.push(span.owner);
      }
      if (owners.length == 0) continue;
      owners.sort((a, b) -> std.Comparison.compare(a, b));
      var owner = owners[0];
      var id:Null<String> = null;
      for (g in overrides) {
        if (g.face == face && owners.contains(g.owner)) {
          if (id != null || matched.exists(g.id)) return Err("Duplicate or ambiguous gable on " + face);
          id = g.id;
          owner = g.owner;
          matched.set(g.id, true);
        }
      }
      var slope:Null<RoofEnd.SlopeSpec> = null;
      for (s in slopes) {
        if (s.face == face && owners.contains(s.owner)) {
          if (slope != null || matched.exists(s.id)) return Err("Duplicate or ambiguous slope on " + face);
          slope = s;
          if (id == null) owner = s.owner;
          matched.set(s.id, true);
        }
      }
      var eave:Null<RoofEnd.EaveSpec> = null;
      for (e in eaves) {
        if (e.face == face && owners.contains(e.owner)) {
          if (eave != null || matched.exists(e.id)) return Err("Duplicate or ambiguous overhang on " + face);
          if (e.overhang < 0) return Err("Edge overhang must be non-negative");
          eave = e;
          if (id == null && slope == null) owner = e.owner;
          matched.set(e.id, true);
        }
      }
      result.push(RoofEnd(owner, face, edge.horizontal, edge.at, edge.start, edge.end, id, slope, eave));
    }
    for (g in overrides) {
      if (!matched.exists(g.id)) return Err('No outer roof end for #${g.owner} ${g.face}');
    }
    for (s in slopes) {
      if (!matched.exists(s.id)) return Err('No outer roof end for #${s.owner} ${s.face}');
    }
    for (e in eaves) {
      if (!matched.exists(e.id)) return Err('No outer roof end for #${e.owner} ${e.face}');
    }
    return Ok(result);
  }

  /** Move the sides of the maximal rectangles that share the selected eave.
      Rebuild the union before the roof sweep, keeping anchors on the original
      perimeter. A merge or split would invalidate those anchors. */
  public function adjusted(level:Storey, ends:Array<RoofEnd>):Result<RoofFootprint, String> {
    final boxes = maximal();
    function shift(face:String, at:Float, a:Float, b:Float):Float {
      for (e in ends) {
        if (e.face == face && e.at == at && e.start <= a && e.end >= b)
          return (e.eave?.overhang ?? margin) - margin;
      }
      return 0;
    }
    final moved:Array<Rect> = [];
    for (q in boxes) {
      final l = q.l - shift("west", q.l, q.b, q.t);
      final r = q.r + shift("east", q.r, q.b, q.t);
      final b = q.b - shift("south", q.b, q.l, q.r);
      final t = q.t + shift("north", q.t, q.l, q.r);
      if (r <= l || t <= b) return Err("Overhang collapses a roof wing");
      moved.push({l: l, r: r, b: b, t: t});
    }
    final outline = fronts(moved);
    if (outline.length != fronts(boxes).length) return Err("Overhang changes the roof perimeter");
    for (i in 0...ends.length) {
      final e = ends[i];
      final side = e.face == "west" || e.face == "south" ? 1 : -1;
      final at = e.at - side * ((e.eave?.overhang ?? margin) - margin);
      final span = outline.find(f -> f.horizontal == e.horizontal && f.at == at && f.side == side
        && f.start < e.end && f.end > e.start);
      if (span == null) return Err("Overhang would remove a roof end");
      ends[i] = RoofEnd(e.owner, e.face, e.horizontal, at, span.start, span.end, e.gableId, e.slope, e.eave);
    }
    return Ok(RoofFootprint(level, margin, moved));
  }

  public function west():Float return xs[0];
  public function east():Float return xs[xs.length - 1];
  public function south():Float return ys[0];
  public function north():Float return ys[ys.length - 1];

  function hip(low:Float, slope:Float, ends:Array<RoofEnd>):Array<Array<RoofVertex>> {
    final boxes = maximal();
    // Parameterize the sweep by default run. All fronts gain equal height.
    function speed(face:String, at:Float, a:Float, b:Float):Float {
      for (e in ends) {
        if (e.face == face && e.at == at && e.start <= a && e.end >= b) {
          if (e.gableId != null) return 0;
          final custom = e.slope;
          if (custom != null) return slope / (custom.pitch / 100);
        }
      }
      return 1;
    }
    final speeds = [for (q in boxes) {
      l: speed("west", q.l, q.b, q.t), r: speed("east", q.r, q.b, q.t),
      b: speed("south", q.b, q.l, q.r), t: speed("north", q.t, q.l, q.r)
    }];
    function inset(d:Float):Array<Front> {
      final active:Array<Rect> = [];
      for (i in 0...boxes.length) {
        final q = boxes[i];
        final v = speeds[i];
        final l = q.l + v.l * d;
        final r = q.r - v.r * d;
        final b = q.b + v.b * d;
        final t = q.t - v.t * d;
        if (r > l && t > b) active.push({l: l, r: r, b: b, t: t});
      }
      return fronts(active);
    }
    final events = [0.0];
    // Include overtaking as well as collisions between opposite fronts.
    for (horizontal in [true, false]) {
      final lines:Array<{at:Float, velocity:Float}> = [];
      for (i in 0...boxes.length) {
        final q = boxes[i];
        final v = speeds[i];
        lines.push({at: horizontal ? q.b : q.l, velocity: horizontal ? v.b : v.l});
        lines.push({at: horizontal ? q.t : q.r, velocity: horizontal ? -v.t : -v.r});
      }
      for (a in lines) {
        for (b in lines) {
          if (a.at < b.at && a.velocity > b.velocity)
            events.push((b.at - a.at) / (a.velocity - b.velocity));
        }
      }
    }
    // Weld shared event vertices despite roundoff in fractional intersections.
    function snap(n:Float):Float {
      final whole = Math.floor(n);
      return whole + (n - whole).roundTo(8);
    }
    final times = sorted(events);
    final panels:Array<Array<RoofVertex>> = [];
    for (i in 1...times.length) {
      final a = times[i - 1];
      final b = times[i];
      final step = (b - a) / 4;
      if (step < 1e-9) continue;
      final first = inset(a + step);
      if (first.length == 0) break;
      final last = inset(b - step);
      for (j in 0...first.length) {
        final p = first[j];
        final q = last[j];
        if (p.at == q.at) continue;
        function point(end:Bool, outer:Bool):RoofVertex {
          final u = end ? p.end : p.start;
          final v = end ? q.end : q.start;
          final along = outer ? u - (v - u) / 2 : v + (v - u) / 2;
          final line = outer ? p.at - (q.at - p.at) / 2 : q.at + (q.at - p.at) / 2;
          return {
            x: snap(p.horizontal ? along : line),
            y: snap(p.horizontal ? line : along),
            z: low + slope * (outer ? a : b)
          };
        }
        final panel = (p.side > 0) != p.horizontal
          ? [point(false, false), point(true, false), point(true, true), point(false, true)]
          : [point(false, true), point(true, true), point(true, false), point(false, false)];
        panels.push(panel);
      }
    }
    return panels;
  }

  public function panels(spec:Roof.RoofSpec, low:Float, ends:Array<RoofEnd>):Array<Array<RoofVertex>> {
    final slope = Math.abs(spec.pitch) / 100;
    if (spec.form == "hip") return hip(low, slope, ends);
    final alongX = spec.ridge == "x";
    final axis = alongX ? ys : xs;
    final start = axis[0];
    final end = axis[axis.length - 1];
    final middle = (start + end) / 2;
    final result:Array<Array<RoofVertex>> = [];
    function point(x:Float, y:Float):RoofVertex {
      final u = alongX ? y : x;
      final run = if (spec.form == "gable") Math.min(u - start,
        end - u) else if (spec.pitch < 0) end - u else u - start;
      return {x: x, y: y, z: low + run * slope};
    }
    function add(l:Float, b:Float, r:Float, t:Float):Void {
      result.push([point(l, b), point(r, b), point(r, t), point(l, t)]);
    }
    for (i in 0...rows.length) {
      for (j in 0...rows[i].length) {
        if (rows[i][j]) {
          final l = xs[j];
          final r = xs[j + 1];
          final b = ys[i];
          final t = ys[i + 1];
          if (spec.form == "gable" && alongX && b < middle && middle < t) {
            add(l, b, r, middle);
            add(l, middle, r, t);
          } else if (spec.form == "gable" && !alongX && l < middle && middle < r) {
            add(l, b, middle, t);
            add(middle, b, r, t);
          } else {
            add(l, b, r, t);
          }
        }
      }
    }
    return result;
  }
}
