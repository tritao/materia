package materia.bim.core;

import materia.bim.core.PadFooting.ConcreteBox;
import materia.bim.core.PolygonRoom.Corner;
import materia.terrain.Earthworks.TrenchBand;
import materia.terrain.GradeFootprint;
import materia.terrain.Terrain.Vertex;

struct StripSpec {
  public final level:String;
  public final width:Int;
  public final depth:Int;
  public final slab:Int;
  public final axis:String = "off";
  public final run:Int = 2000;
  public final rise:Int = 200;
  public final embedment:Int = 300;
}

struct StripRect {
  public final west:Float;
  public final south:Float;
  public final east:Float;
  public final north:Float;
}

/** One concrete pour. Rectangular bands or mitred polygon profiles partition
    the footprint so CAD, sections and takeoff share the same junctions. */
class StripFoundation {
  public final id:String;
  public final pours:Array<{path:Array<Corner>, base:Float}> = [];
  final runs:Array<{start:Float, end:Float, base:Float, shape:GradeFootprint}> = [];
  public final area:Float;
  public final boxes:Array<ConcreteBox> = [];
  public final transitions:Array<Float> = [];
  public final risers:Array<StripRect> = [];
  public private(set) var bottom:Float;

  function new(public final spec:StripSpec, public final top:Int, public final parts:Array<StripRect>,
      public final profiles:Array<Array<Corner>>) {
    bottom = top - 1.0 * spec.depth;
    id = spec.level + ":derived:strip";
    var total = 0.0;
    for (p in parts) total += (p.east - p.west) * (p.north - p.south);
    for (path in profiles) total += Math.abs(PolygonRoom.area(path));
    area = total;
  }

  public function volume():Float {
    var total = 0.0;
    for (p in pours) total += Math.abs(PolygonRoom.area(p.path)) * (top - p.base);
    for (box in boxes) total += box.volume();
    return total;
  }
  public function key():String {
    final values = [top * 1.0, spec.depth * 1.0];
    for (p in boxes) {
      for (v in [p.west, p.south, p.east, p.north, p.bottom]) values.push(v);
    }
    for (p in pours) {
      final path = p.path;
      values.push(p.base);
      values.push(path.length);
      for (pt in path) {
        values.push(pt.x);
        values.push(pt.y);
      }
    }
    return (profiles.length == 0 ? "strip:" : "polygon-strip:") + values.join("/");
  }

  public static function resolve(level:Storey, spec:StripSpec,
      ?surface:materia.terrain.Earthworks):Result<Null<StripFoundation>, String> {
    if (level.id != spec.level || spec.width <= 0 || spec.depth <= 0 || spec.slab < 0
      || level.elevation - 1.0 * spec.slab - spec.depth < -2147483648.0) {
      return Err("Invalid strip foundation dimensions or level");
    }
    final paths = if (level.polygons.length == 0) [] else switch polygonPaths(level, spec, spec.width) {
      case Ok(value): value;
      case Err(reason): return Err("Polygon strip foundation: " + reason);
    };
    final strips:Array<StripRect> = [];
    final half = spec.width / 2;
    for (wall in level.walls) {
      if (wall.bearing == "no" || (wall.bearing == "auto" && (wall.independent() || wall.neighbor != ""))) continue;
      if (half < Math.max(wall.faceDepth(true), wall.faceDepth(false)))
        return Err('Strip width must cover wall #${wall.id}');
      final p = StripRect(wall.x - half, wall.y - half, wall.endX() + half, wall.endY() + half);
      strips.push(p);
    }
    if (strips.length == 0 && paths.length == 0) return Ok(null);
    final parts = strips.length == 0 ? [] : union(strips);
    for (path in paths) {
      for (p in parts) {
        if (PolygonRoom.overlaps(path, p.west, p.south, p.east, p.north))
          return Err("Strips under polygon rooms and other walls overlap. Move the rooms apart or reduce the strip width");
      }
    }
    final result = StripFoundation(spec, level.elevation - spec.slab, parts, paths);
    if (spec.axis == "off") {
      for (p in result.parts) {
        result.boxes.push(ConcreteBox(p.west, p.south, result.bottom, p.east, p.north,
          result.top));
      }
      for (path in paths) result.pours.push({path: path, base: result.bottom});
    } else {
      if (surface == null) return Err("Add a terrain survey before enabling stepped strips");
      _ = try result.step(surface);
    }
    return Ok(result);
  }

  // Rebuild the original rings at footing width. A resolved wall can own
  // only part of an authored edge, and its openings must not cut the strip.
  static function polygonPaths(level:Storey, spec:StripSpec, width:Float):Result<Array<Array<Corner>>, String> {
    if (level.polygons.exists(room -> room.supports.exists(s -> !s.included()))) {
      final paths = try PolygonNetwork.supports(level.polygons, width);
      if (paths.length > 0) {
        for (room in level.polygons) {
          for (part in room.parts) {
            if (!part.floor && part.depth > spec.width) return Err('Strip width must cover wall #${part.id}');
          }
        }
      }
      return Ok(paths);
    }
    final rings:Array<PolygonRoom> = [];
    for (room in level.polygons) {
      for (part in room.parts) {
        if (!part.floor && part.depth > spec.width)
          return Err('Strip width must cover wall #${part.id}');
      }
      rings.push(try PolygonRoom.create(room.id, room.label, room.corners, {
        thickness: width,
        z: level.elevation,
        height: level.clearHeight,
        slab: spec.slab
      }));
    }
    try PolygonNetwork.resolve(rings);
    return Ok([for (room in rings) for (part in room.parts) if (!part.floor) part.path]);
  }

  static function footprint(paths:Array<Array<Corner>>):GradeFootprint
    return GradeFootprint([for (path in paths) [for (p in path) Vertex(p.x, p.y, 0)]], disjoint: true);

  internal function polygonFootprint():Null<GradeFootprint>
    return profiles.length == 0 ? null : footprint(profiles);

  // Split once in plan. Only the portion inside a strip needs further
  // subdivision at step stations. Preserve concrete above and below it.
  internal function clipPad(box:ConcreteBox, shape:GradeFootprint, out:Array<ConcreteBox>):Void {
    final w = box.west;
    final e = box.east;
    final s = box.south;
    final n = box.north;
    final z = box.bottom;
    final h = box.top;
    if (z >= top || h <= bottom) {
      out.push(box);
      return;
    }
    final cells = shape.split([Vertex(w, s, 0), Vertex(e, s, 0), Vertex(e, n, 0), Vertex(w, n, 0)]);
    final inside = cells.filter(cell -> shape.region(cell) == -1);
    if (inside.length == 0) {
      out.push(box);
      return;
    }
    if (h > top) out.push(ConcreteBox(w, s, top, e, n, h));
    function emit(cell:Array<Vertex>, base:Float):Void {
      final ceiling = Math.min(h, base);
      if (ceiling <= z) return;
      var x = e;
      var y = n;
      var r = w;
      var t = s;
      final path:Array<Corner> = [];
      var last = cell[cell.length - 1];
      for (p in cell) {
        if (Math.abs(last.x - p.x) + Math.abs(last.y - p.y) < 1e-7) continue;
        x = Math.min(x, p.x);
        r = Math.max(r, p.x);
        y = Math.min(y, p.y);
        t = Math.max(t, p.y);
        path.push(Corner("", "", p.x, p.y));
        last = p;
      }
      final area = PolygonRoom.area(path);
      if (Math.abs(area) < 1e-6) return;
      if (area < 0) path.reverse();
      out.push(ConcreteBox(x, y, z, r, t, ceiling,
        Math.abs(Math.abs(area) - (r - x) * (t - y)) < 1e-6 ? null : path));
    }
    for (cell in cells) {
      if (shape.region(cell) != -1) emit(cell, top);
    }
    for (cell in inside) {
      if (runs.length <= 1) {
        emit(cell, bottom);
      }
      else {
        final piece = GradeFootprint([cell]);
        for (run in runs) {
          if (run.base > z) {
            for (ring in piece.band(spec.axis == "x", run.start, run.end).rings) emit(ring, run.base);
          }
        }
      }
    }
  }

  internal function trench(level:Storey, clearance:Float):Result<materia.terrain.Earthworks.PolygonTrench, String> {
    final concrete = footprint(profiles);
    // Resolve the widened centrelines together so clearance meets at the
    // junction mitres and the same working space is never counted twice.
    final dig = clearance == 0 ? concrete : switch polygonPaths(level, spec, spec.width + 2 * clearance) {
      case Ok(paths): footprint(paths);
      case Err(reason): return Err("Reduce polygon excavation clearance. " + reason);
    };
    final x = spec.axis == "x";
    final bands:Array<TrenchBand> = [];
    if (runs.length > 1) {
      var low = Math.POSITIVE_INFINITY;
      var high = -low;
      for (edge in dig.edges) {
        for (p in [edge.a, edge.b]) {
          low = Math.min(low, x ? p.x : p.y);
          high = Math.max(high, x ? p.x : p.y);
        }
      }
      for (i in 0...runs.length) {
        final run = runs[i];
        final a = i == 0 ? low : run.start - clearance;
        final b = i + 1 == runs.length ? high : run.end + clearance;
        bands.push(TrenchBand(a, b, run.base, clearance == 0 ? run.shape : dig.band(x, a, b), run.shape));
      }
    }
    return Ok(materia.terrain.Earthworks.PolygonTrench(dig, concrete, bottom, top, x, bands));
  }

  // Keep the entire pour level at the slab. All intersecting supports
  // in one band share a base elevation so tees and corners stay continuous.
  function step(surface:materia.terrain.Earthworks):Result<Bool, String> {
    if (spec.axis != "x" && spec.axis != "y") return Err("Choose off, x or y for the strip step axis");
    if (spec.run <= 0 || spec.rise <= 0 || spec.embedment < 0)
      return Err("Strip run and rise must be positive and embedment cannot be negative");
    final x = spec.axis == "x";
    var start = Math.POSITIVE_INFINITY;
    var end = -start;
    for (p in parts) {
      start = Math.min(start, x ? p.west : p.south);
      end = Math.max(end, x ? p.east : p.north);
    }
    final outline = profiles.length > 0 ? footprint(profiles) : null;
    var acrossMin = Math.POSITIVE_INFINITY;
    var acrossMax = -acrossMin;
    for (path in profiles) {
      for (p in path) {
        start = Math.min(start, x ? p.x : p.y);
        end = Math.max(end, x ? p.x : p.y);
        acrossMin = Math.min(acrossMin, x ? p.y : p.x);
        acrossMax = Math.max(acrossMax, x ? p.y : p.x);
      }
    }
    final span = end - start;
    if (span / spec.run >= 257) return Err("Increase the strip run to use at most 256 bands");
    final count = (Math.max(1, Math.floor(span / spec.run))).toInt();
    final cuts = [for (i in 0...count + 1) i == count ? end : start + Math.ffloor(span * i / count)];
    final bases:Array<Float> = [];
    function slice(p:StripRect, a:Float, b:Float):StripRect {
      return x ? StripRect(Math.max(a, p.west), p.south, Math.min(b, p.east), p.north)
        : StripRect(p.west, Math.max(a, p.south), p.east, Math.min(b, p.north));
    }
    for (i in 0...count) {
      var low = Math.POSITIVE_INFINITY;
      for (p in parts) {
        final r = slice(p, cuts[i], cuts[i + 1]);
        if (r.east <= r.west || r.north <= r.south) continue;
        final z = try surface.minimumGrade(r.west, r.south, r.east, r.north);
        low = Math.min(low, z);
      }
      if (outline != null) {
        final a = cuts[i];
        final b = cuts[i + 1];
        final shape = outline.band(x, a, b);
        if (shape.areaM2 > 0) {
          low = try surface.minimumGrade(x ? a : acrossMin, x ? acrossMin : a, x ? b : acrossMax, x ? acrossMax : b,
            shape);
        }
      }
      final drop = Math.max(0, bottom + spec.embedment - low - 1e-6);
      final base = bottom - Math.fceil(drop / spec.rise) * spec.rise;
      if (base < -2147483648.0) return Err("Strip base exceeds the modelling range");
      bases.push(base);
    }
    // Deepen neighbouring runs as needed. Never lift a base above its cover.
    for (i in 1...count) bases[i] = Math.min(bases[i], bases[i - 1] + spec.rise);
    var j = count - 1;
    while (j > 0) {
      bases[j - 1] = Math.min(bases[j - 1], bases[j] + spec.rise);
      j--;
    }
    var first = 0;
    for (i in 1...count + 1) {
      if (i < count && bases[i] == bases[first]) continue;
      if (first > 0) transitions.push(cuts[first]);
      for (p in parts) {
        final r = slice(p, cuts[first], cuts[i]);
        if (r.east <= r.west || r.north <= r.south) continue;
        boxes.push(ConcreteBox(r.west, r.south, bases[first], r.east, r.north, top));
        bottom = Math.min(bottom, bases[first]);
      }
      if (outline != null) {
        final a = cuts[first];
        final b = cuts[i];
        final base = bases[first];
        final shape = outline.band(x, a, b);
        if (shape.rings.length > 0) {
          if (runs.length > 0 && runs[runs.length - 1].end == a)
            markRisers(runs[runs.length - 1].shape, shape, a, x);
          runs.push({start: a, end: b, base: base, shape: shape});
          for (ring in shape.rings)
            pours.push({path: [for (p in ring) Corner("", "", p.x, p.y)], base: base});
          bottom = Math.min(bottom, base);
        }
      }
      first = i;
    }
    // A band boundary in open space is not a step. Only mark intervals
    // where two concrete boxes meet at different base elevations.
    for (cut in transitions) {
      for (a in boxes) {
        if ((x ? a.east : a.north) == cut) {
          for (b in boxes) {
            if ((x ? b.west : b.south) == cut && b.bottom != a.bottom) {
              final lo = x ? Math.max(a.south, b.south) : Math.max(a.west, b.west);
              final hi = x ? Math.min(a.north, b.north) : Math.min(a.east, b.east);
              if (hi > lo) risers.push(x ? StripRect(cut, lo, cut, hi) : StripRect(lo, cut, hi, cut));
            }
          }
        }
      }
    }
    return Ok(true);
  }

  // Only the shared part of the two band boundaries is a concrete riser.
  function markRisers(left:GradeFootprint, right:GradeFootprint, cut:Float, x:Bool):Void {
    function intervals(shape:GradeFootprint):Array<{lo:Float, hi:Float}> {
      final out:Array<{lo:Float, hi:Float}> = [];
      for (e in shape.edges) {
        if (Math.abs((x ? e.a.x : e.a.y) - cut) > 1e-6 || Math.abs((x ? e.b.x : e.b.y) - cut) > 1e-6) continue;
        final p = x ? e.a.y : e.a.x;
        final q = x ? e.b.y : e.b.x;
        out.push({lo: Math.min(p, q), hi: Math.max(p, q)});
      }
      return out;
    }
    final other = intervals(right);
    for (a in intervals(left)) {
      for (b in other) {
        final lo = Math.max(a.lo, b.lo);
        final hi = Math.min(a.hi, b.hi);
        if (hi - lo > 1e-6) risers.push(x ? StripRect(cut, lo, cut, hi) : StripRect(lo, cut, hi, cut));
      }
    }
  }

  /** Disjoint west-to-east bands shared by strips and raft footprints.
      The input is scratch space and is sorted in place. */
  internal static function union(strips:Array<StripRect>):Array<StripRect> {
    final cuts:Array<Float> = [];
    for (p in strips) {
      cuts.push(p.west);
      cuts.push(p.east);
    }
    cuts.sort((a, b) -> std.Comparison.compare(a, b));
    strips.sort((a, b) -> std.Comparison.compare(a.south, b.south));
    final parts:Array<StripRect> = [];
    var previous = 0;
    for (i in 1...cuts.length) {
      final left = cuts[i - 1];
      final right = cuts[i];
      if (left == right) continue;
      final first = parts.length;
      var start = 0.0;
      var end = 0.0;
      for (p in strips) {
        if (p.west >= right || p.east <= left) continue;
        if (end == start || p.south > end) {
          if (end > start) parts.push(StripRect(left, start, right, end));
          start = p.south;
          end = p.north;
        } else {
          end = Math.max(end, p.north);
        }
      }
      if (end > start) parts.push(StripRect(left, start, right, end));
      // Drop room seams when adjacent bands have the same complete profile.
      // Keep the sweep ordering for orthographic section cuts.
      final count = parts.length - first;
      var same = count > 0 && first - previous == count;
      if (same) {
        for (j in 0...count) {
          final a = parts[previous + j];
          final b = parts[first + j];
          if (a.east != left || a.south != b.south || a.north != b.north) {
            same = false;
            break;
          }
        }
      }
      if (same) {
        for (j in previous...first) {
          final p = parts[j];
          parts[j] = StripRect(p.west, p.south, right, p.north);
        }
        parts.truncate(first);
      } else {
        previous = first;
      }
    }
    return parts;
  }
}
