package materia.bim.core;

import materia.bim.core.Roof.ProfilePoint;
import materia.bim.core.Roof.RoofSpec;
import materia.bim.core.RoofSurface.RoofEdge;
import materia.bim.core.RoofTrim.RoofPrism;

import materia.bim.core.PolygonRoom.Corner;
import materia.terrain.Drainage.FlowNode;
import materia.terrain.Terrain.Vertex;

struct DownpipeEnd {
  public final foot:Vertex;
  public final surveyed:Bool;
  public final route:Array<FlowNode>;

  public function destination():String {
    if (!surveyed) return "Outside survey";
    if (route.length == 0) return "No clear route";
    final end = route[route.length - 1];
    final label = if (!end.outlet) "Low point" else if (end.assigned) "Outlet" else "Site boundary";
    return (route.exists(n -> n.channel) ? "Channel → " : "") + label
      + (end.name == "" ? "" : " " + end.name);
  }
}

struct GutterRun {
  public final horizontal:Bool;
  public final centre:Float;
  public final start:Float;
  public final end:Float;
  public final outlet:Null<Float>;
  public final edge:String = "";
  public final discharge:Null<DownpipeEnd> = null;
}

private typedef Run = {
  horizontal:Bool, sign:Int, at:Float, first:Float, last:Float, wall:Float
}

typedef DrainageContext = {
  final spec:RoofSpec;
  final surface:RoofSurface;
  final low:Float;
  final level:Storey;
  final levels:Array<Storey>;
  final ends:Array<RoofEnd>;
  final ?ground:materia.terrain.Earthworks;
  final ?flow:materia.terrain.Drainage;
  final ?exposure:Int;
}

/** Level channels and hollow square drops. Work in a local section with U
    positive outwards and Z zero at the channel rim. */
struct RoofDrainage {
  public final gutter:Layer;
  public final pipe:Layer;
  public final round:Bool;
  public final width:Int;
  public final depth:Int;
  public final position:String;
  public final size:Int;
  public final inset:Int;
  public final scupperEdge:String = "";
  /** Clear distance between the finished wall and the lower leg. */
  public final wallGap:Int = 25;

  static function areaPath(points:Array<ProfilePoint>, run:Run, centre:Float, rim:Float,
      first:Float, last:Float):RoofPrism {
    final path = [for (p in points) {u: centre + run.sign * p.u, z: rim + p.z}];
    return RoofPrism(run.horizontal, first, last, path);
  }

  function runs(s:RoofSpec, surface:RoofSurface, low:Float, ends:Array<RoofEnd>):Array<Run> {
    final result:Array<Run> = [];
    final vertices = surface.vertices;
    final edges = surface.edges.filter(e -> e.kind == Perimeter);
    final fascia = s.trim?.fascia?.thickness ?? 0.0;
    for (edge in edges) {
      final a = vertices[edge.a];
      final b = vertices[edge.b];
      if (Math.abs(a.z - low) > 0.0001 || Math.abs(b.z - low) > 0.0001) continue;
      final horizontal = a.y == b.y;
      final u = horizontal ? a.x : a.y;
      final v = horizontal ? b.x : b.y;
      if (u == v) continue;
      final sign = (v > u ? 1 : -1) * (horizontal ? -1 : 1);
      final at = horizontal ? a.y : a.x;
      final end = ends.find(e -> e.horizontal == horizontal && e.at == at
        && e.start <= (u + v) / 2 && e.end >= (u + v) / 2);
      final overhang = end?.eave?.overhang ?? s.overhang;
      // Independent, capped runs stop short at a re-entrant corner.
      function extension(other:Null<RoofEdge>, start:Bool):Float {
        if (other == null) return 0;
        final p = vertices[other.a];
        final q = vertices[other.b];
        final turn = (start ? -1 : 1) * ((b.x - a.x) * (q.y - p.y) - (b.y - a.y) * (q.x - p.x));
        return if (turn == 0) 0 else if (turn > 0) fascia else -fascia - width;
      }
      final l = extension(edges.find(e -> e.b == edge.a), true);
      final h = extension(edges.find(e -> e.a == edge.b), false);
      var line:Run = {
        horizontal: horizontal,
        sign: sign,
        at: at + sign * fascia,
        wall: at - sign * overhang,
        first: Math.min(u, v) - (u < v ? l : h),
        last: Math.max(u, v) + (u < v ? h : l)
      };
      // Panel seams can split a single straight eave into several edges.
      for (other in result.copy()) {
        if (other.horizontal == horizontal && other.sign == sign && other.at == line.at
          && (other.last == line.first || other.first == line.last)) {
          line = {
            horizontal: line.horizontal,
            sign: line.sign,
            at: line.at,
            wall: line.wall,
            first: Math.min(line.first, other.first),
            last: Math.max(line.last, other.last)
          };
          result.remove(other);
        }
      }
      result.push(line);
    }
    return result;
  }

  /** Search the wall span in increasing world X or Y. Preserve an explicit
      inset exactly, and try the other end and jambs only in automatic mode. */
  function outlet(r:Run, level:Storey, levels:Array<Storey>, clearance:Float):Null<Float> {
    final margin = size / 2 + 25;
    var start = r.first;
    var end = r.last;
    final avoid:Array<{l:Float, h:Float}> = [];
    var found = false;
    for (l in levels) {
      if (l.elevation <= level.elevation) {
        for (w in l.walls) {
          if (w.vertical == r.horizontal || w.neighbor != "") continue;
          final face = if (r.horizontal)(if (r.sign > 0) w.top() else w.bottom()) else if (r.sign > 0) w.right()
            else w.left();
          if (Math.abs(face - r.wall) > 1) continue;
          final a = r.horizontal ? w.left() : w.bottom();
          final b = r.horizontal ? w.right() : w.top();
          if (b <= r.first || a >= r.last) continue;
          if (l.id == level.id) {
            start = found ? Math.min(start, a) : a;
            end = found ? Math.max(end, b) : b;
            found = true;
          }
          for (o in w.openings) {
            final u = (r.horizontal ? w.x : w.y) * 1.0 + o.along;
            final gap = margin + (o.trim?.overhang(o) ?? 0.0);
            avoid.push({l: u - gap, h: u + o.width + gap});
          }
        }
      }
    }
    start = Math.max(start, r.first);
    end = Math.min(end, r.last);
    final lo = Math.max(start + margin, r.first + clearance);
    final hi = Math.min(end - margin, r.last - clearance);
    final candidates = [position == "end" ? end - inset : start + inset];
    if (position == "auto") {
      candidates.push(end - inset);
      candidates.push((start + end) / 2);
      for (span in avoid) {
        candidates.push(span.l);
        candidates.push(span.h);
      }
      candidates.push(lo);
      candidates.push(hi);
    }
    for (u in candidates) {
      if (u >= lo && u <= hi && !avoid.exists(span -> u > span.l && u < span.h))
        return u;
    }
    return null;
  }

  // Lower half of the section, in increasing U. Use identical chords on
  // both sides of the sheet and at each cut through the outlet.
  function curve(t:Float):Array<ProfilePoint> {
    final radius = width / 2 - t;
    if (!round) return [{u: -radius, z: -depth + t}, {u: radius, z: -depth + t}];
    return [for (i in 0...25) {u: -radius * Math.cos(i * Math.PI / 24), z: -radius * Math.sin(i * Math.PI / 24)}];
  }

  static function slice(path:Array<ProfilePoint>, l:Float, h:Float):Array<ProfilePoint> {
    final result:Array<ProfilePoint> = [];
    var a = path[0];
    for (b in path) {
      for (x in [l, h]) {
        if (x > a.u && x < b.u)
          result.push({u: x, z: a.z + (b.z - a.z) * (x - a.u) / (b.u - a.u)});
      }
      if (b.u >= l && b.u <= h) result.push(b);
      a = b;
    }
    return result;
  }

  public function build(ctx:DrainageContext):Result<Array<RoofTrim>, String> {
    final s = ctx.spec;
    final surface = ctx.surface;
    final low = ctx.low;
    final level = ctx.level;
    final levels = ctx.levels;
    final ends = ctx.ends;
    final ground = ctx.ground;
    final flow = ctx.flow;
    final exposure = ctx.exposure ?? 0;
    final t = gutter.thickness;
    final gauge = pipe.thickness;
    if (t <= 0 || width <= 2 * t || (!round && depth <= t)) return Err("Gutter dimensions must leave an open channel");
    if (position != "none" && (gauge <= 0 || size <= 2 * gauge || size >= width - 2 * t || inset < 0 || wallGap < 0))
      return Err("Downpipe must fit inside the gutter with a nonnegative inset and wall gap");
    final marks:Array<GutterRun> = [];
    final channels:Array<RoofPrism> = [];
    final pipes:Array<RoofPrism> = [];
    final radius = width / 2;
    final half = size / 2;
    final bore = half - gauge;
    final scupper = scupperEdge != "";
    final parapet = s.trim?.parapet;
    final selected:Array<materia.bim.core.Parapet.ParapetEdge> = [];
    var clearance = 0.0;
    if (scupper) {
      if (parapet == null || s.form != "flat" || round || position == "none")
        return Err("Scuppers require a flat roof with a parapet and a downpipe");
      if (depth >= parapet.height) return Err("Leave parapet above the scupper opening");
      clearance = Math.max(width, parapet.layer.thickness + width / 2) + 10;
      for (edge in Parapet.edges(surface)) {
        if (!parapet.open.contains(edge.name)
          && (scupperEdge == "all" || scupperEdge == edge.name || (scupperEdge == "auto" && selected.length == 0))) {
          selected.push(edge);
        }
      }
      if (selected.length == 0) return Err("Choose a closed parapet edge for the scupper");
    }
    final rim = low + s.finishedDepth() - (scupper ? 0 : 15);
    final bottom = round ? radius : depth * 1.0;
    var grade = level.elevation;
    for (l in levels) grade = grade.min(l.elevation);
    // Only the lowest storey's footprint obstructs a surface flow path.
    final obstacles = flow == null ? [] : DrainageReview.footprint(levels, grade);
    function blocked(a:Vertex, b:Vertex):Bool {
      final start = Corner("", "", a.x, a.y);
      final end = Corner("", "", b.x, b.y);
      for (path in obstacles) {
        if (PolygonRoom.contains(path, a.x, a.y)) return true;
        var last = path[path.length - 1];
        for (p in path) {
          if (PolygonRoom.intersects(start, end, last, p)) return true;
          last = p;
        }
      }
      return false;
    }
    final outer = curve(0);
    final inner = curve(t);
    final cap = outer.copy();
    if (!round) {
      cap.unshift({u: -radius, z: 0.0});
      cap.push({u: radius, z: 0.0});
      inner.unshift({u: t - radius, z: 0.0});
      inner.push({u: radius - t, z: 0.0});
    }
    for (rawRun in runs(s, surface, low, ends)) {
      var run = rawRun;
      var edgeName = "";
      var drain:Null<Float> = null;
      if (scupper) {
        final wall = run.at - run.sign * (s.trim?.fascia?.thickness ?? 0);
        final edge = selected.find(e -> {
          final a = run.horizontal ? e.a.x : e.a.y, b = run.horizontal ? e.b.x : e.b.y;
          return (e.a.y == e.b.y) == run.horizontal && (run.horizontal ? e.a.y : e.a.x) == wall
            && (a + b) / 2 >= run.first && (a + b) / 2 <= run.last;
        });
        if (edge == null) continue;
        edgeName = edge.name;
        final a = run.horizontal ? edge.a.x : edge.a.y;
        final b = run.horizontal ? edge.b.x : edge.b.y;
        run = {
          horizontal: run.horizontal,
          sign: run.sign,
          at: run.at,
          wall: run.wall,
          first: Math.max(run.first, Math.min(a, b)),
          last: Math.min(run.last, Math.max(a, b))
        };
        final at = outlet(run, level, levels, clearance);
        if (at == null) return Err('No clear scupper location on $edgeName. Adjust the downpipe inset or edge.');
        // Short open collector directly beneath the through-wall opening.
        drain = at;
        run = {
          horizontal: run.horizontal,
          sign: run.sign,
          at: run.at,
          wall: run.wall,
          first: at - width,
          last: at + width
        };
      }
      final centre = run.at + run.sign * radius;
      if (run.last - run.first <= 2 * t) return Err("Gutter is too wide for a roof return");
      function channel(path:Array<ProfilePoint>, l:Float, h:Float):Void
        channels.push(areaPath(path, run, centre, rim, l, h));
      function trough(l:Float, h:Float, a:Float, b:Float):Void {
        final lining = slice(inner, a, b);
        lining.reverse();
        channel(slice(cap, a, b).concat(lining), l, h);
      }
      channel(cap, run.first, run.first + t);
      channel(cap, run.last - t, run.last);
      if (position == "none") {
        marks.push(GutterRun(run.horizontal, centre, run.first, run.last, null));
        trough(run.first + t, run.last - t, -radius, radius);
        continue;
      }
      final at = drain ?? outlet(run, level, levels, 0);
      if (at == null) return Err("No clear downpipe position on this eave. Adjust the inset or choose none.");
      trough(run.first + t, at - bore, -radius, radius);
      trough(at + bore, run.last - t, -radius, radius);
      trough(at - bore, at + bore, -radius, -bore);
      trough(at - bore, at + bore, bore, radius);

      // Fold the square tube back under the fascia, leaving the
      // wall gap to the finished face. Four sheet prisms keep the bore open at the bends.
      final shift = Math.max(0, (centre - run.wall) * run.sign - half - wallGap);
      final bend = -Math.max(bottom + 60, s.finishedDepth() + (s.trim?.drop ?? 0) + half + 30);
      final across = centre - run.sign * shift;
      final x = run.horizontal ? at : across;
      final y = run.horizontal ? across : at;
      final sample = ground?.sample(x, y);
      final base = Vertex(x, y, (sample?.point?.z ?? grade - exposure) + 100.0);
      final route = sample == null || flow == null ? [] : flow.route(sample, blocked);
      final discharge = DownpipeEnd(base, sample != null, route);
      marks.push(GutterRun(run.horizontal, centre, run.first, run.last, at, edgeName, discharge));
      final foot = base.z - rim;
      if (foot >= bend - shift) return Err("Downpipe has no clearance beneath the eave");
      function side(u:Float):Array<ProfilePoint> {
        final path:Array<ProfilePoint> = [];
        if (shift > 0) {
          path.push({u: u, z: bend});
          path.push({u: u - shift, z: bend - shift});
        }
        path.push({u: u - shift, z: foot});
        return path;
      }
      function wall(a:Float, b:Float, l:Float, h:Float):Void {
        final left = side(a);
        left.reverse();
        final path = left.concat(slice(outer, a, b)).concat(side(b));
        pipes.push(areaPath(path, run, centre, rim, at + l, at + h));
      }
      wall(-half, half, -half, -bore);
      wall(-half, half, bore, half);
      wall(-half, -bore, -bore, bore);
      wall(bore, half, -bore, bore);
    }
    if (scupper && selected.exists(e -> !marks.exists(m -> m.edge == e.name)))
      return Err("Scupper collector cannot fit this roof return");
    final result:Array<RoofTrim> = [];
    if (channels.length > 0) {
      result.push(RoofTrim(s.id + ":derived:gutter", scupper ? "Collector" : "Gutter",
        gutter, RoofPanels([]), 0, channels, marks));
    }
    if (pipes.length > 0) {
      result.push(RoofTrim(s.id + ":derived:downpipe", "Downpipe", pipe, RoofPanels([]), 0,
        pipes));
    }
    return Ok(result);
  }
}
