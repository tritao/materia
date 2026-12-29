package materia.terrain;

import materia.terrain.Grading.Patch;
import materia.terrain.Grading.Platform;
import materia.terrain.Grading.Surface;
import materia.terrain.Terrain.Segment;
import materia.terrain.Terrain.Triangle;
import materia.terrain.Terrain.Vertex;

struct GradeSample {
  public final point:Vertex;
  public final corners:Array<Vertex>;
}

struct Excavation {
  public final west:Float;
  public final south:Float;
  public final east:Float;
  public final north:Float;
  public final bottom:Float;
}

/** Polygonal excavation pit (such as a rotated footing or mat) in local mm. */
struct PolygonPit {
  public final shape:GradeFootprint;
  public final bottom:Float;
}

/** Disjoint portions of the foundation, in local mm. */
struct FoundationSolid {
  public final west:Float;
  public final south:Float;
  public final bottom:Float;
  public final east:Float;
  public final north:Float;
  public final top:Float;
  public final shape:Null<GradeFootprint> = null;
}

/** A constant-depth portion of a stepped strip. Dig bands can overlap
    where a deeper run needs clearance across a step. */
struct TrenchBand {
  public final start:Float;
  public final end:Float;
  public final bottom:Float;
  public final dig:GradeFootprint;
  public final concrete:GradeFootprint;
}

/** One polygon strip network. The dig includes working clearance.
    Both outlines consist of mitred profiles with disjoint interiors. */
struct PolygonTrench {
  public final dig:GradeFootprint;
  public final concrete:GradeFootprint;
  public final bottom:Float;
  public final top:Float;
  public final alongX:Bool = true;
  public final bands:Array<TrenchBand> = [];
  public final rim:Null<GradeFootprint> = null;
  public final rimBase:Float = 0;
}

/** Renderable ground after subtracting exposed concrete. */
struct SoilMesh {
  public final vertices:Array<Vertex>;
  public final faces:Array<Triangle>;
}

/** Whole-site geometric quantities. These stay fixed when the displayed stage changes. */
struct StageVolumes {
  public final excavationM3:Float;
  public final formationFillM3:Float;
  public final gradingCutM3:Float;
  public final foundationM3:Float;
  public final backfillM3:Float;

  public function extraCutM3():Float return Math.max(0, excavationM3 - gradingCutM3);
  public function placedM3():Float return formationFillM3 + backfillM3;
}

/** Proposed formation, independent of the surveyed vertices. Coordinates in local mm. */
typedef EarthworkGrading = {
  grade:Null<Float>,
  ?settings:Grading,
  ?additional:Array<Platform>
}

/** Optional trench, drainage channel, and polygon-pit cuts for `Earthworks.create` and `Earthworks.staged`. */
typedef EarthworkCutOptions = {
  ?trench:PolygonTrench,
  ?channels:ChannelCut,
  ?extraTrenches:Array<PolygonTrench>,
  ?polygonPits:Array<PolygonPit>
}

private typedef EarthworkCuts = {
  pits:Array<Excavation>,
  trenches:Array<PolygonTrench>,
  polyPits:Array<PolygonPit>,
  channels:Null<ChannelCut>,
  layout:Null<Earthworks>,
  baseCut:Null<ChannelCut>
}

class Earthworks {
  public final vertices:Array<Vertex> = [];
  public final faces:Array<Triangle> = [];
  public final edges:Array<Segment> = [];
  // Same zero-depth split as the quantities. Retain the survey vertices so
  // section cuts can interpolate both surfaces on the identical footprint.
  public final cutZones:Array<ChannelVolume> = [];
  public final fillZones:Array<ChannelVolume> = [];
  public private(set) var cutM3 = 0.0;
  /** Net removal from finished grade, already included in the site balance. */
  public private(set) var channelM3 = 0.0;
  public private(set) var channelVolumes:Array<ChannelVolume> = [];
  public private(set) var fillM3 = 0.0;
  /** Surveyed union of pit and trench bases including working clearance, excluding batters. */
  public private(set) var excavationAreaM2 = 0.0;
  public private(set) var outsideM2 = 0.0;
  public private(set) var low = Math.POSITIVE_INFINITY;
  public private(set) var high = Math.NEGATIVE_INFINITY;

  public private(set) var soil:Null<SoilMesh>;
  public private(set) var stages:Null<StageVolumes>;
  public private(set) var finished = false;

  public function label():String
    return if (stages == null) "Proposed terrain" else if (finished) "Finished terrain" else "Foundation excavation";

  public function balanceM3():Float {
    final s = stages;
    return s == null ? cutM3 - fillM3 : s.excavationM3 - s.placedM3();
  }

  function new() {}

  /** Local height and reachable mesh vertices. At a vertical break the
      upper surface controls clearance, without joining the two grades. */
  public function sample(x:Float, y:Float):Null<GradeSample> {
    var z = Math.NEGATIVE_INFINITY;
    final corners:Array<Vertex> = [];
    for (f in faces) {
      final a = vertices[f.a];
      final b = vertices[f.b];
      final c = vertices[f.c];
      final det = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
      if (Math.abs(det) < 0.000002) continue;
      final u = ((x - a.x) * (c.y - a.y) - (y - a.y) * (c.x - a.x)) / det;
      final v = ((b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)) / det;
      if (u < -1e-10 || v < -1e-10 || u + v > 1.0000000001) continue;
      final h = a.z + u * (b.z - a.z) + v * (c.z - a.z);
      if (h < z - 0.0001) continue;
      if (h > z + 0.0001) corners.truncate(0);
      z = Math.max(z, h);
      for (p in [a, b, c]) {
        if (!corners.exists(q -> q.x == p.x && q.y == p.y && q.z == p.z)) corners.push(p);
      }
    }
    return corners.length == 0 ? null : GradeSample(Vertex(x, y, z), corners);
  }

  public function section(alongX:Bool, offset:Float):Array<Segment> {
    final result:Array<Segment> = [];
    for (f in faces) Terrain.slice(vertices, f, alongX ? 1 : 0, offset, result);
    return result;
  }

  static function coord(v:Vertex, axis:Int):Float return if (axis == 0) v.x else if (axis == 1) v.y else v.z;

  // Clip a convex patch of the original triangle, interpolating its elevations.
  static function clip(poly:Array<Vertex>, axis:Int, limit:Float, above:Bool):Array<Vertex> {
    if (poly.length == 0) return [];
    final out:Array<Vertex> = [];
    var a = poly[poly.length - 1];
    for (b in poly) {
      final u = coord(a, axis) - limit;
      final v = coord(b, axis) - limit;
      if (u * v < 0) {
        final t = u / (u - v);
        out.push(Vertex(axis == 0 ? limit : a.x + t * (b.x - a.x),
          axis == 1 ? limit : a.y + t * (b.y - a.y), axis == 2 ? limit : a.z + t * (b.z - a.z)));
      }
      if (above ? v >= 0 : v <= 0) out.push(b);
      a = b;
    }
    return out;
  }

  internal function triangle(a:Vertex, b:Vertex, c:Vertex):Void {
    final i = vertices.length;
    vertices.push(a);
    vertices.push(b);
    vertices.push(c);
    faces.push(Triangle(i, i + 1, i + 2));
    low = Math.min(low, Math.min(a.z, Math.min(b.z, c.z)));
    high = Math.max(high, Math.max(a.z, Math.max(b.z, c.z)));
  }

  public final wallVertices:Array<Vertex> = [];
  public final wallFaces:Array<Triangle> = [];
  public final wallLines:Array<Segment> = [];
  public final wallBases:Array<ChannelVolume> = [];
  final baseRings:Array<Array<Vertex>> = [];
  public private(set) var wallBaseM3 = 0.0;
  public private(set) var wallBaseCutM3 = 0.0;
  var fixedWalls = false;
  public private(set) var wallM2 = 0.0;
  public private(set) var wallM3 = 0.0;
  public private(set) var wallLength = 0.0;
  public private(set) var footprint:Null<GradeFootprint>;
  public final platforms:Array<Platform> = [];
  public final areas:Map<String, Float> = [];
  public private(set) var platformM2 = 0.0;
  public private(set) var platformOutsideM2 = 0.0;

  // Centre the stem on the grade break. Offsetting the four corners by
  // half the thickness mitres adjacent panels without overlapping them.
  internal function wall(a:Vertex, b:Vertex, c:Vertex, d:Vertex, g:Grading, polygon:Int):Void {
    if (fixedWalls) return;
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final length = Math.sqrt(dx * dx + dy * dy);
    final area = length * ((a.z - c.z) + (b.z - d.z)) / 2e6;
    wallLength += length / 1000;
    wallM2 += area;
    wallM3 += area * g.thickness / 1000;
    wallLines.push(Segment(a, b));
    final cx = g.west + g.width / 2;
    final cy = g.south + g.depth / 2;
    final sign = (a.x - cx) * (b.y - a.y) - (a.y - cy) * (b.x - a.x) > 0 ? 1 : -1;
    function offset(p:Vertex, side:Int, projection:Float = 0):Vertex {
      final width = g.thickness + 2 * projection;
      if (polygon >= 0 && g.footprint != null) {
        final e = g.footprint.edges[polygon];
        final reverse = dx * (e.b.x - e.a.x) + dy * (e.b.y - e.a.y) < 0;
        return g.footprint.wallPoint(polygon, p, (reverse ? side : -side) * width / 2, g.edge);
      }
      final w = sign * side * width;
      return Vertex(p.x + (p.x - cx) * w / g.width, p.y + (p.y - cy) * w / g.depth, p.z);
    }
    function face(p:Vertex, q:Vertex, r:Vertex):Void {
      final i = wallVertices.length;
      wallVertices.push(p);
      wallVertices.push(q);
      wallVertices.push(r);
      wallFaces.push(Triangle(i, i + 1, i + 2));
    }
    final u = offset(a, 1);
    final v = offset(b, 1);
    final l = offset(c, 1);
    final r = offset(d, 1);
    final s = offset(a, -1);
    final t = offset(b, -1);
    final m = offset(c, -1);
    final n = offset(d, -1);
    if (a.z > c.z) {
      face(u, l, r);
      face(s, n, m);
    }
    if (b.z > d.z) {
      face(u, r, v);
      face(s, t, n);
    }
    face(s, u, v);
    face(s, v, t);
    final base = g.base;
    if (base == null) {
      face(m, r, l);
      face(m, n, r);
    }
    else {
      // At a cut/fill reversal the two sides swap. Meet at a centred section.
      final mid = (base.toe + base.heel) / 2;
      final x = offset(c, 1, a.z - c.z < 1e-6 ? mid : base.toe);
      final y = offset(d, 1, b.z - d.z < 1e-6 ? mid : base.toe);
      final h = offset(c, -1, a.z - c.z < 1e-6 ? mid : base.heel);
      final k = offset(d, -1, b.z - d.z < 1e-6 ? mid : base.heel);
      final depth = base.thickness;
      function down(p:Vertex):Vertex return Vertex(p.x, p.y, p.z - depth);
      function panel(p:Vertex, q:Vertex, pr:Vertex, exposed:Bool):Void {
        final twice = (q.x - p.x) * (pr.y - p.y) - (q.y - p.y) * (pr.x - p.x);
        if (twice <= 1e-6) return;
        if (exposed) face(p, q, pr);
        face(down(pr), down(q), down(p));
        wallBases.push(ChannelCut.basePanel(down(p), down(q), down(pr), depth));
        wallBaseM3 += twice * depth / 2e9;
      }
      function side(p:Vertex, q:Vertex):Void {
        face(p, down(p), down(q));
        face(p, down(q), q);
      }
      panel(x, y, r, true);
      panel(x, r, l, true);
      panel(l, r, n, false);
      panel(l, n, m, false);
      panel(m, n, k, true);
      panel(m, k, h, true);
      side(x, y);
      side(k, h);
      if (polygon >= 0 && g.footprint != null) {
        if (g.footprint.cap(polygon, a, g.edge)) side(h, x);
        if (g.footprint.cap(polygon, b, g.edge)) side(y, k);
      }
      baseRings.push([x, y, k, h]);
      wallLines.push(Segment(x, y));
      wallLines.push(Segment(k, h));
      low = Math.min(low, Math.min(c.z, d.z) - base.thickness);
    }
    if (polygon >= 0 && g.footprint != null) {
      if (a.z > c.z && g.footprint.cap(polygon, a, g.edge)) {
        face(s, m, l);
        face(s, l, u);
      }
      if (b.z > d.z && g.footprint.cap(polygon, b, g.edge)) {
        face(v, r, n);
        face(v, n, t);
      }
    }
  }

  public function wallSection(alongX:Bool, offset:Float):Array<Segment> {
    final result:Array<Segment> = [];
    for (f in wallFaces) Terrain.slice(wallVertices, f, alongX ? 1 : 0, offset, result);
    return result;
  }

  // The signed difference is affine on each triangle. Its integral equals
  // projected area times mean vertex depth, after splitting at zero depth.
  function patch(poly:Array<Vertex>, target:Surface):Float {
    var area = 0.0;
    var change = 0.0;
    for (i in 2...poly.length) {
      final a = poly[0];
      final b = poly[i - 1];
      final c = poly[i];
      final m2 = ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2e6;
      if (m2 <= 1e-12) continue;
      area += m2;
      if (target.ground) {
        triangle(a, b, c);
      }
      else {
        final u = target.value(a);
        final v = target.value(b);
        final w = target.value(c);
        change += m2 * ((a.z - u) + (b.z - v) + (c.z - w)) / 3000;
        triangle(Vertex(a.x, a.y, u), Vertex(b.x, b.y, v), Vertex(c.x, c.y, w));
      }
    }
    if (change != 0) {
      final ground = Surface(0, 0, 0, true);
      if (change > 0) {
        cutM3 += change;
        cutZones.push(ChannelVolume(0, poly, target, ground));
      } else {
        fillM3 -= change;
        fillZones.push(ChannelVolume(0, poly, ground, target));
      }
    }
    return area;
  }

  /** Lowest design elevation under a rectangle, including interior survey
      vertices and grade breaks. Missing survey coverage is never extrapolated. */
  public function minimumGrade(west:Float, south:Float, east:Float, north:Float,
      ?shape:GradeFootprint):Result<Float, String> {
    final expected = shape == null ? (east - west) * (north - south) : shape.areaM2 * 1e6;
    var lowest = Math.POSITIVE_INFINITY;
    var area = 0.0;
    for (f in faces) {
      final a = vertices[f.a];
      final b = vertices[f.b];
      final c = vertices[f.c];
      if (Math.max(a.x, Math.max(b.x, c.x)) <= west || Math.min(a.x, Math.min(b.x, c.x)) >= east
        || Math.max(a.y, Math.max(b.y, c.y)) <= south || Math.min(a.y, Math.min(b.y, c.y)) >= north) {
        continue;
      }
      if ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) <= 0) continue;
      final band = clip(clip([a, b, c], 0, west, true), 0, east, false);
      final bounds = clip(clip(band, 1, south, true), 1, north, false);
      if (bounds.length < 3) continue;
      for (poly in shape?.split(bounds) ?? [bounds]) {
        if (shape != null && shape.region(poly) != -1) continue;
        for (i in 2...poly.length) {
          final u = poly[0];
          final v = poly[i - 1];
          final w = poly[i];
          final size = ((v.x - u.x) * (w.y - u.y) - (v.y - u.y) * (w.x - u.x)) / 2;
          if (size <= 1e-8) continue;
          area += size;
          lowest = Math.min(lowest, Math.min(u.z, Math.min(v.z, w.z)));
        }
      }
    }
    if (!lowest.isFinite() || Math.abs(area - expected) > Math.max(1e-5, expected * 1e-8))
      return Err("The survey must cover the entire stepped strip foundation");
    return Ok(lowest);
  }

  // Integrate max(surface Z - level, 0) exactly on a clipped survey facet.
  static function above(poly:Array<Vertex>, level:Float):Float {
    final cap = clip(poly, 2, level, true);
    var volume = 0.0;
    for (i in 2...cap.length) {
      final a = cap[0];
      final b = cap[i - 1];
      final c = cap[i];
      final twiceArea = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
      volume += twiceArea * ((a.z - level) + (b.z - level) + (c.z - level)) / 6e9;
    }
    return volume;
  }

  // Foundation parts already exclude shared pours. Clip each part to the
  // measured surface and integrate only the height between bottom and top.
  function buriedM3(solids:Array<FoundationSolid>, trenches:Array<PolygonTrench>, baseCut:Null<ChannelCut>):Float {
    var total = 0.0;
    for (f in faces) {
      final a = vertices[f.a];
      final b = vertices[f.b];
      final c = vertices[f.c];
      if ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) <= 0) continue;
      if (baseCut != null) {
        final grade = Surface(0, 0, 0, true);
        for (piece in baseCut.apply(Patch([a, b, c], grade))) {
          final panel = -piece.plane.channel - 1;
          if (panel >= 0) total += wallBases[panel].buried(piece.poly, grade);
        }
      }
      for (trench in trenches) {
        final top = trench.top;
        function buried(shape:GradeFootprint, base:Float):Void {
          for (cell in shape.split([a, b, c])) {
            if (shape.region(cell) == -1)
              total += above(cell, base) - above(cell, top);
          }
        }
        if (trench.bands.length == 0) buried(trench.concrete, trench.bottom);
        else for (band in trench.bands) buried(band.concrete, band.bottom);
      }
      final west = Math.min(a.x, Math.min(b.x, c.x));
      final east = Math.max(a.x, Math.max(b.x, c.x));
      final south = Math.min(a.y, Math.min(b.y, c.y));
      final north = Math.max(a.y, Math.max(b.y, c.y));
      for (s in solids) {
        if (east <= s.west || west >= s.east || north <= s.south || south >= s.north || s.top <= s.bottom) continue;
        if (s.shape != null) {
          for (cell in s.shape.split([a, b, c])) {
            if (s.shape.region(cell) == -1)
              total += above(cell, s.bottom) - above(cell, s.top);
          }
          continue;
        }
        final band = clip(clip([a, b, c], 0, s.west, true), 0, s.east, false);
        final poly = clip(clip(band, 1, s.south, true), 1, s.north, false);
        if (poly.length >= 3) total += above(poly, s.bottom) - above(poly, s.top);
      }
    }
    return total;
  }

  // Keep the continuous design surface for sections and integration.
  // For display, let the concrete own the coplanar top of a footing.
  static function subtractSolid(cell:Array<Vertex>, s:FoundationSolid, out:Array<Array<Vertex>>):Void {
    if (!cell.exists(p -> p.x > s.west) || !cell.exists(p -> p.x < s.east)
      || !cell.exists(p -> p.y > s.south) || !cell.exists(p -> p.y < s.north)
      || !cell.exists(p -> p.z >= s.bottom) || !cell.exists(p -> p.z <= s.top)) {
      out.push(cell);
      return;
    }
    if (s.shape != null) {
      for (part in s.shape.split(cell)) {
        if (s.shape.region(part) != -1) {
          out.push(part);
        }
        else {
          if (part.exists(p -> p.z < s.bottom)) out.push(clip(part, 2, s.bottom, false));
          if (part.exists(p -> p.z > s.top)) out.push(clip(part, 2, s.top, true));
        }
      }
      return;
    }
    var inside = cell;
    final bounds = [s.west, s.east, s.south, s.north, s.bottom, s.top];
    for (i in 0...6) {
      final axis = i >> 1;
      final low = i % 2 == 0;
      final level = bounds[i];
      if (!inside.exists(p -> low ? coord(p, axis) < level : coord(p, axis) > level)) continue;
      final outside = clip(inside, axis, level, !low);
      if (outside.length >= 3) out.push(outside);
      inside = clip(inside, axis, level, low);
      if (inside.length < 3) break;
    }
  }

  function exposedSoil(solids:Array<FoundationSolid>, trenches:Array<PolygonTrench>,
      baseCut:Null<ChannelCut>):SoilMesh {
    final mesh = SoilMesh([], []);
    for (f in faces) {
      final a = vertices[f.a];
      final b = vertices[f.b];
      final c = vertices[f.c];
      var cells = [[a, b, c]];
      final vertical = (b.x - a.x) * (c.y - a.y) == (b.y - a.y) * (c.x - a.x);
      if (!vertical) {
        for (trench in trenches) {
          final next:Array<Array<Vertex>> = [];
          for (item in cells) {
            for (cell in trench.concrete.split(item)) {
              if (trench.concrete.region(cell) != -1) {
                next.push(cell);
              }
              else {
                if (cell.exists(v -> v.z < trench.bottom)) next.push(clip(cell, 2, trench.bottom, false));
                if (cell.exists(v -> v.z > trench.top)) next.push(clip(cell, 2, trench.top, true));
              }
            }
          }
          cells = next;
          if (cells.length == 0) break;
        }
      }
      if (!vertical) {
        for (s in solids) {
          if (s.top <= s.bottom) continue;
          final next:Array<Array<Vertex>> = [];
          for (cell in cells) subtractSolid(cell, s, next);
          cells = next;
          if (cells.length == 0) break;
        }
      }
      if (!vertical && baseCut != null) {
        final grade = Surface(0, 0, 0, true);
        final next:Array<Array<Vertex>> = [];
        for (cell in cells) {
          for (piece in baseCut.apply(Patch(cell, grade))) {
            final panel = -piece.plane.channel - 1;
            if (panel < 0) next.push(piece.poly);
            else wallBases[panel].expose(piece.poly, next);
          }
        }
        cells = next;
      }
      for (cell in cells) {
        final first = mesh.vertices.length;
        for (v in cell) mesh.vertices.push(v);
        for (i in 2...cell.length) {
          final p = cell[0];
          final q = cell[i - 1];
          final r = cell[i];
          if (vertical || (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) > 1e-6)
            mesh.faces.push(Triangle(first, first + i - 1, first + i));
        }
      }
    }
    return mesh;
  }

  static function collectTrenches(trench:Null<PolygonTrench>,
      extra:Null<Array<PolygonTrench>>):Array<PolygonTrench> {
    final list:Array<PolygonTrench> = [];
    if (trench != null) list.push(trench);
    if (extra != null) {
      for (item in extra) list.push(item);
    }
    return list;
  }

  static function unionAreaM2(shapes:Array<GradeFootprint>):Float {
    if (shapes.length == 0) return 0.0;
    if (shapes.length == 1) return shapes[0].areaM2;
    var total = 0.0;
    for (idx in 0...shapes.length) {
      var pieces = shapes[idx].triangles();
      for (prev in 0...idx) {
        final next:Array<Array<Vertex>> = [];
        for (piece in pieces) {
          for (sub in shapes[prev].split(piece)) {
            if (shapes[prev].region(sub) != -1) next.push(sub);
          }
        }
        pieces = next;
        if (pieces.length == 0) break;
      }
      for (piece in pieces) total += GradeFootprint([piece]).areaM2;
    }
    return total;
  }

  /** The dig and final surface use identical survey and grading inputs.
      Their signed volume difference includes working clearance and pit
      batters, even where an excavation crosses from cut to fill. */
  public static function staged(site:Terrain, pits:Array<Excavation>, grading:EarthworkGrading,
      solids:Array<FoundationSolid>, stage:String, ?cuts:EarthworkCutOptions):Result<Earthworks, String> {
    if (stage != "excavation" && stage != "finished") return Err("Choose excavation or finished terrain");
    final grade = grading.grade;
    final settings = grading.settings;
    final additional = grading.additional;
    final channels = cuts?.channels;
    final allTrenches = collectTrenches(cuts?.trench, cuts?.extraTrenches);
    final polyPits = cuts?.polygonPits ?? [];
    // Resolve the wall once against undisturbed grades. A later trench
    // must never extend the stem or move its base down into the trench.
    final bases = settings?.base != null || (additional != null && additional.exists(p -> p.spec.base != null));
    final layout = bases ? try create(site, [], grade, settings, additional) : null;
    final cut = (layout == null
      || layout.wallBases.length == 0) ? null : ChannelCut.bases(layout.wallBases, layout.baseRings);
    final dig = try form(site, grading, {
      pits: pits,
      trenches: allTrenches,
      polyPits: polyPits,
      channels: channels,
      layout: layout,
      baseCut: cut
    });
    if (allTrenches.length == 0 && polyPits.length == 0 && pits.length == 0 && cut == null) return Ok(dig);
    final finalGrade = layout != null && channels == null ? layout : try form(site, grading, {
      pits: [],
      trenches: [],
      polyPits: [],
      channels: channels,
      layout: layout,
      baseCut: null
    });
    final space = (dig.cutM3 - finalGrade.cutM3) + (finalGrade.fillM3 - dig.fillM3);
    final buried = finalGrade.buriedM3(solids, allTrenches, cut);
    if (buried > space + 1e-7 * Math.max(1, space)) return Err("Foundation volume exceeds excavated space");
    final view = stage == "finished" ? finalGrade : dig;
    view.wallBaseCutM3 = dig.wallBaseCutM3;
    view.channelM3 = finalGrade.channelM3;
    view.channelVolumes = finalGrade.channelVolumes;
    view.finished = stage == "finished";
    if (view.finished) view.soil = view.exposedSoil(solids, allTrenches, cut);
    view.excavationAreaM2 = dig.excavationAreaM2;
    view.outsideM2 = dig.outsideM2;
    view.stages = StageVolumes(dig.cutM3, dig.fillM3, finalGrade.cutM3, buried, Math.max(0, space - buried));
    return Ok(view);
  }

  public static function create(site:Terrain, pits:Array<Excavation>, grade:Null<Float>, ?settings:Grading,
      ?additional:Array<Platform>, ?cuts:EarthworkCutOptions):Result<Earthworks, String> {
    return form(site, {grade: grade, settings: settings, additional: additional}, {
      pits: pits,
      trenches: collectTrenches(cuts?.trench, cuts?.extraTrenches),
      polyPits: cuts?.polygonPits ?? [],
      channels: cuts?.channels,
      layout: null,
      baseCut: null
    });
  }

  static function form(site:Terrain, grading:EarthworkGrading, cuts:EarthworkCuts):Result<Earthworks, String> {
    final pits = cuts.pits;
    final grade = grading.grade;
    final settings = grading.settings;
    final additional = grading.additional;
    final trenches = cuts.trenches;
    final polyPits = cuts.polyPits;
    final channels = cuts.channels;
    final layout = cuts.layout;
    final baseCut = cuts.baseCut;
    final work = Earthworks();
    if (layout != null) {
      work.fixedWalls = true;
      for (v in layout.wallVertices) {
        work.wallVertices.push(v);
        work.low = Math.min(work.low, v.z);
        work.high = Math.max(work.high, v.z);
      }
      for (f in layout.wallFaces) work.wallFaces.push(f);
      for (s in layout.wallLines) work.wallLines.push(s);
      for (panel in layout.wallBases) work.wallBases.push(panel);
      work.wallM2 = layout.wallM2;
      work.wallM3 = layout.wallM3;
      work.wallLength = layout.wallLength;
      work.wallBaseM3 = layout.wallBaseM3;
    }
    final xs = [site.low.x, site.high.x];
    final ys = [site.low.y, site.high.y];
    final g = settings ?? Grading(false, 0, 0, 0, 0, 0, 0, "vertical", 0, 0, 0);
    _ = try g.validate();
    final pads = work.platforms;
    final others:Array<GradeEdges> = [];
    if (additional != null && additional.length > 0) {
      if (!g.bounded || grade == null) return Err("Enable grading and limit it to a platform first");
      final primary = Platform(site.id, grade, g);
      final limits:Array<GradeFootprint> = [];
      for (p in [primary].concat(additional)) {
        if (!p.level.isFinite()) return Err("Invalid platform grade");
        _ = try p.spec.validate();
        for (prior in pads) {
          if (prior.id == p.id) return Err("Duplicate platform ID");
          if (p.shape.overlaps(prior.shape)) return Err("Leave a gap between grading platforms");
        }
        final bounds = p.shape.uses("retained", p.spec.edge)
          ? try p.shape.checkWalls(p.spec.envelope(), p.spec.edge) : p.shape;
        for (limit in limits) {
          if (limit.overlaps(bounds)) return Err("Leave clearance between platform walls");
        }
        limits.push(bounds);
        pads.push(p);
        if (pads.length > 1) others.push(GradeEdges(work, p.spec));
      }
    }
    final allDigShapes:Array<GradeFootprint> = [];
    final trenchEdges:Array<GradeFootprint> = [];
    for (trench in trenches) {
      if (!trench.bottom.isFinite() || !trench.top.isFinite() || trench.bottom >= trench.top)
        return Err("Invalid polygon excavation");
      allDigShapes.push(trench.dig);
      trenchEdges.push(trench.rim ?? trench.dig);
      final grid = trench.alongX ? xs : ys;
      for (band in trench.bands) {
        for (limit in [band.start, band.end]) {
          if (!grid.contains(limit)) grid.push(limit);
        }
      }
    }
    for (pp in polyPits) {
      if (!pp.bottom.isFinite() || pp.shape.areaM2 <= 0) return Err("Invalid polygonal excavation");
      allDigShapes.push(pp.shape);
      trenchEdges.push(pp.shape);
    }
    if (allDigShapes.length > 0) work.outsideM2 = unionAreaM2(allDigShapes);
    final outline = if (baseCut == null) channels?.outline else if (channels == null) baseCut.outline
      else GradeFootprint(channels.outline.rings.concat(baseCut.outline.rings));
    final sides = GradeEdges(work, pads.length == 0 ? g : pads[0].spec, trenchEdges, outline);
    final shape = g.bounded ? g.footprint : null;
    work.footprint = shape;
    if (g.bounded) {
      if (grade == null) return Err("A platform requires a grade level");
      if (pads.length > 0) {
        for (p in pads) work.platformOutsideM2 += p.shape.areaM2;
      } else if (shape == null) {
        for (x in [g.west, g.east()]) {
          if (!xs.contains(x)) xs.push(x);
        }
        for (y in [g.south, g.north()]) {
          if (!ys.contains(y)) ys.push(y);
        }
        work.platformOutsideM2 = g.width * g.depth / 1e6;
      } else {
        work.platformOutsideM2 = shape.areaM2;
      }
    }
    for (p in pits) {
      if (p.west >= p.east || p.south >= p.north || !p.bottom.isFinite()) return Err("Invalid excavation");
      for (x in [p.west, p.east]) {
        if (!xs.contains(x)) xs.push(x);
      }
      for (y in [p.south, p.north]) {
        if (!ys.contains(y)) ys.push(y);
      }
    }
    xs.sort((a, b) -> std.Comparison.compare(a, b));
    ys.sort((a, b) -> std.Comparison.compare(a, b));
    final nx = xs.length - 1;
    final ny = ys.length - 1;
    if (nx * 1.0 * ny > 100000) return Err("Too many excavation boundaries");
    // Disjoint cells have one formation level, even at overlapping clearances.
    final limits = [for (_ in 0...nx * ny) Math.POSITIVE_INFINITY];
    for (p in pits) {
      final x1 = xs.indexOf(p.east);
      final y0 = ys.indexOf(p.south);
      final y1 = ys.indexOf(p.north);
      for (i in xs.indexOf(p.west)...x1) {
        for (j in y0...y1) {
          final k = i * ny + j;
          limits[k] = Math.min(limits[k], p.bottom);
        }
      }
    }
    final covered = [for (z in limits) z.isFinite()];
    for (i in 0...nx) {
      for (j in 0...ny) {
        final k = i * ny + j;
        if (!covered[k]) continue;
        if (allDigShapes.length == 0) {
          work.outsideM2 += (xs[i + 1] - xs[i]) * (ys[j + 1] - ys[j]) / 1e6;
        }
        else {
          // Polygonal trenches and pits already contribute their union footprint.
          // Count just the extra area of each pit cell outside all polygonal digs.
          var pieces = [[
            Vertex(xs[i], ys[j], 0),
            Vertex(xs[i + 1], ys[j], 0),
            Vertex(xs[i + 1], ys[j + 1], 0),
            Vertex(xs[i], ys[j + 1], 0)
          ]];
          for (digShape in allDigShapes) {
            final next:Array<Array<Vertex>> = [];
            for (piece in pieces) {
              for (sub in digShape.split(piece)) {
                if (digShape.region(sub) != -1) next.push(sub);
              }
            }
            pieces = next;
            if (pieces.length == 0) break;
          }
          for (piece in pieces) work.outsideM2 += GradeFootprint([piece]).areaM2;
        }
      }
    }
    for (f in site.faces) {
      final a = site.vertices[f.a];
      final b = site.vertices[f.b];
      final c = site.vertices[f.c];
      final west = Math.min(a.x, Math.min(b.x, c.x));
      final east = Math.max(a.x, Math.max(b.x, c.x));
      for (i in 0...nx) {
        if (xs[i + 1] <= west || xs[i] >= east) continue;
        final band = clip(clip([a, b, c], 0, xs[i], true), 0, xs[i + 1], false);
        var south = Math.POSITIVE_INFINITY;
        var north = -south;
        for (v in band) {
          south = Math.min(south, v.y);
          north = Math.max(north, v.y);
        }
        for (j in 0...ny) {
          if (ys[j + 1] <= south || ys[j] >= north) continue;
          final poly = clip(clip(band, 1, ys[j], true), 1, ys[j + 1], false);
          if (poly.length < 3) continue;
          final k = i * ny + j;
          final mx = (xs[i] + xs[i + 1]) / 2;
          final my = (ys[j] + ys[j + 1]) / 2;
          var cells = [poly];
          if (pads.length > 0) {
            for (p in pads) cells = [for (cell in cells) for (piece in p.shape.split(cell)) piece];
          } else if (shape != null) cells = shape.split(poly);
          for (trench in trenches) {
            cells = [for (cell in cells) for (piece in trench.dig.split(cell)) piece];
            if (trench.rim != null)
              cells = [for (cell in cells) for (piece in trench.rim.split(cell)) piece];
          }
          for (pp in polyPits) {
            cells = [for (cell in cells) for (piece in pp.shape.split(cell)) piece];
          }
          for (cell in cells) {
            final region = shape?.region(cell) ?? 0;
            var owner = -1;
            for (n in 0...pads.length) {
              if (pads[n].shape.region(cell) == -1) {
                owner = n;
                break;
              }
            }
            final onPad = if (pads.length > 0) owner >= 0 else if (shape != null) region == -1 else g.bounded
              && mx > g.west && mx < g.east() && my > g.south && my < g.north();
            var inside = false;
            var limit = limits[k];
            for (trench in trenches) {
              if (trench.dig.region(cell) == -1) {
                inside = true;
                if (trench.rim != null && trench.rim.region(cell) == -1) limit = Math.min(limit, trench.rimBase);
                else if (trench.bands.length == 0) {
                  limit = Math.min(limit, trench.bottom);
                }
                else {
                  final u = trench.alongX ? mx : my;
                  for (trenchBand in trench.bands) {
                    if (u >= trenchBand.start && u < trenchBand.end)
                      limit = Math.min(limit, trenchBand.bottom);
                  }
                }
              }
            }
            for (pp in polyPits) {
              if (pp.shape.region(cell) == -1) {
                inside = true;
                limit = Math.min(limit, pp.bottom);
              }
            }
            var parts = try Patch.form(cell, {
              mx: mx,
              my: my,
              grade: grade,
              grading: g,
              pits: pits,
              limit: limit,
              region: region,
              pads: pads,
              owner: owner
            });
            if (g.pitBatter > 0) {
              for (trench in trenches) {
                final inTrench = trench.dig.region(cell) == -1;
                if (!inTrench && trench.bands.length == 0)
                  parts = Patch.trenchBanks(parts, trench.dig, trench.bottom, g.pitBatter);
                if (trench.rim != null && trench.rimBase < limit)
                  parts = Patch.trenchBanks(parts, trench.rim, trench.rimBase, g.pitBatter);
                for (trenchBand in trench.bands) {
                  if (trenchBand.bottom < limit)
                    parts = Patch.trenchBanks(parts, trenchBand.dig, trenchBand.bottom, g.pitBatter);
                }
              }
              for (pp in polyPits) {
                if (pp.bottom < limit)
                  parts = Patch.trenchBanks(parts, pp.shape, pp.bottom, g.pitBatter);
              }
            }
            for (base in parts) {
              for (part in channels?.apply(base) ?? [base]) {
                if (part.plane.channel > 0) {
                  final volume = ChannelVolume(part.plane.channel, part.poly, part.plane, base.plane);
                  work.channelM3 += volume.volume();
                  work.channelVolumes.push(volume);
                }
                for (piece in baseCut?.apply(part) ?? [part]) {
                  final panel = -piece.plane.channel - 1;
                  if (panel >= 0) {
                    work.wallBaseCutM3 += ChannelVolume(0, piece.poly, piece.plane, part.plane).volume();
                  }
                  var area = 0.0;
                  for (depth in piece.splitDepth()) area += work.patch(depth.poly, depth.plane);
                  if (area == 0) continue;
                  if (inside || covered[k]) work.excavationAreaM2 += area;
                  else if (panel >= 0) {
                    work.excavationAreaM2 += area;
                    work.outsideM2 += area;
                  }
                  if (onPad) {
                    final id = owner < 0 ? site.id : pads[owner].id;
                    work.areas.set(id, (work.areas.get(id) ?? 0.0) + area);
                    work.platformM2 += area;
                    work.platformOutsideM2 -= area;
                  }
                  sides.collect(piece, xs, ys, i, j, others);
                }
              }
            }
          }
          if (work.faces.length > 150000) return Err("Simplify the survey or foundation excavations");
        }
      }
    }
    sides.finish();
    for (other in others) other.finish();
    if (work.platformOutsideM2 < 1e-8) work.platformOutsideM2 = 0;
    work.outsideM2 -= work.excavationAreaM2;
    if (work.outsideM2 < 1e-8) work.outsideM2 = 0;
    return Ok(work);
  }
}
