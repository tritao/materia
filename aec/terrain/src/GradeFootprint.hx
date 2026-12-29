package materia.terrain;

import materia.terrain.Grading.Patch;
import materia.terrain.Grading.Surface;
import materia.terrain.Terrain.Segment;
import materia.terrain.Terrain.Vertex;

/** Local millimetres. The first ring bounds the formation, subsequent rings
    leave the surveyed surface in place. Winding is immaterial. */
class GradeFootprint {
  // Strip profiles are adjacent pieces of one pour, with disjoint interiors.
  public final edges:Array<Segment> = [];
  public final treatments:Array<String>;
  public final owners:Array<Int> = [];
  public private(set) var west = Math.POSITIVE_INFINITY;
  public private(set) var south = Math.POSITIVE_INFINITY;
  public private(set) var areaM2 = 0.0;

  public function new(public final rings:Array<Array<Vertex>>, ?modes:Array<String>, final disjoint:Bool = false) {
    for (i in 0...rings.length) {
      final ring = rings[i];
      var area = 0.0;
      for (j in 0...ring.length) {
        final a = ring[j];
        final b = ring[(j + 1) % ring.length];
        edges.push(Segment(a, b));
        owners.push(disjoint ? 0 : i);
        area += cross(ring[0], a, b);
        west = Math.min(west, a.x);
        south = Math.min(south, a.y);
      }
      areaM2 += Math.abs(area) / (disjoint || i == 0 ? 2e6 : -2e6);
    }
    if (disjoint) removeJoins(edges, owners);
    treatments = modes ?? [for (_ in edges) ""];
  }

  // A contact can cover just part of a mitre at a tee. Subtract the
  // collinear intervals shared with adjacent pieces before generating
  // banks, seams or intersections with the survey.
  static function removeJoins(edges:Array<Segment>, owners:Array<Int>):Void {
    final source = edges.copy();
    edges.truncate(0);
    owners.truncate(0);
    final eps = 1e-6;
    for (i in 0...source.length) {
      final edge = source[i];
      final a = edge.a;
      final b = edge.b;
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final len = Math.sqrt(dx * dx + dy * dy);
      final x = dx / len;
      final y = dy / len;
      final joins:Array<{start:Float, end:Float}> = [];
      for (j in 0...source.length) {
        if (i == j) continue;
        final other = source[j];
        final p = other.a;
        final q = other.b;
        if (Math.abs((p.x - a.x) * y - (p.y - a.y) * x) > eps
          || Math.abs((q.x - a.x) * y - (q.y - a.y) * x) > eps) {
          continue;
        }
        final u = (p.x - a.x) * x + (p.y - a.y) * y;
        final v = (q.x - a.x) * x + (q.y - a.y) * y;
        final l = Math.max(0, Math.min(u, v));
        final r = Math.min(len, Math.max(u, v));
        if (r - l > eps) joins.push({start: l, end: r});
      }
      joins.sort((p, q) -> std.Comparison.compare(p.start, q.start));
      var cursor = 0.0;
      function emit(end:Float):Void {
        if (end - cursor <= eps) return;
        edges.push(Segment(cursor == 0 ? a : Vertex(a.x + x * cursor, a.y + y * cursor, 0),
          end == len ? b : Vertex(a.x + x * end, a.y + y * end, 0)));
        owners.push(0);
      }
      for (join in joins) {
        emit(join.start);
        cursor = Math.max(cursor, join.end);
      }
      emit(len);
    }
  }

  /** Partition a strip footprint at vertex stations so every interval
      contains only straight, non-crossing boundaries. A concave cut can
      yield multiple isolated trapezoids, including triangular end pieces. */
  public function band(x:Bool, lo:Float, hi:Float):GradeFootprint {
    function along(p:Vertex):Float return x ? p.x : p.y;
    function across(p:Vertex):Float return x ? p.y : p.x;
    function point(u:Float, v:Float):Vertex return x ? Vertex(u, v, 0) : Vertex(v, u, 0);
    function at(e:Segment, u:Float):Float {
      final t = (u - along(e.a)) / (along(e.b) - along(e.a));
      return across(e.a) + t * (across(e.b) - across(e.a));
    }
    final cuts = [lo, hi];
    for (e in edges) {
      for (p in [e.a, e.b]) {
        final u = along(p);
        if (u > lo && u < hi) cuts.push(u);
      }
    }
    cuts.sort((a, b) -> std.Comparison.compare(a, b));
    final pieces:Array<Array<Vertex>> = [];
    for (i in 1...cuts.length) {
      final l = cuts[i - 1];
      final r = cuts[i];
      if (r - l < 1e-6) continue;
      final mid = (l + r) / 2;
      final hits = edges.filter(e -> (along(e.a) > mid) != (along(e.b) > mid));
      hits.sort((a, b) -> std.Comparison.compare(at(a, mid), at(b, mid)));
      var j = 1;
      while (j < hits.length) {
        final a = hits[j - 1];
        final b = hits[j];
        final p = at(a, l);
        final q = at(a, r);
        final s = at(b, r);
        final t = at(b, l);
        final path = [point(l, p), point(r, q)];
        if (s - q > 1e-6) path.push(point(r, s));
        if (t - p > 1e-6) path.push(point(l, t));
        if (path.length >= 3) pieces.push(path);
        j += 2;
      }
    }
    return GradeFootprint(pieces, disjoint: true);
  }

  public function treatment(i:Int, fallback:String):String
    return treatments[i] == "" ? fallback : treatments[i];

  public function uses(mode:String, fallback:String):Bool
    return treatments.contains(mode) || (mode == fallback && treatments.contains(""));

  // Intersection of the two left-offset edge lines at one corner.
  public static function mitre(ring:Array<Vertex>, i:Int, w:Float):Vertex {
    final n = ring.length;
    final a = ring[(i + n - 1) % n];
    final b = ring[i];
    final c = ring[(i + 1) % n];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final ex = c.x - b.x;
    final ey = c.y - b.y;
    final u = Math.sqrt(dx * dx + dy * dy);
    final v = Math.sqrt(ex * ex + ey * ey);
    final scale = w / (1 + (dx * ex + dy * ey) / (u * v));
    return Vertex(b.x - scale * (dy / u + ey / v), b.y + scale * (dx / u + ex / v), 0);
  }

  // At a transition the last wall ends square to its own edge.
  function corner(ring:Array<Vertex>, i:Int, start:Int, w:Float, fallback:String):Vertex {
    final prev = (i + ring.length - 1) % ring.length;
    final before = treatment(start + prev, fallback) == "retained";
    final after = treatment(start + i, fallback) == "retained";
    if (before && after) return mitre(ring, i, w);
    final p = ring[i];
    if (!before && !after) return p;
    final edge = edges[start + (after ? i : prev)];
    final dx = edge.b.x - edge.a.x;
    final dy = edge.b.y - edge.a.y;
    final scale = w / Math.sqrt(dx * dx + dy * dy);
    return Vertex(p.x - dy * scale, p.y + dx * scale, 0);
  }

  internal function checkWalls(thickness:Float, fallback:String):Result<GradeFootprint, String> {
    var outer = this;
    final error = "Reduce wall thickness or increase clearance at platform corners and exclusions";
    // Test both faces together. Holes may have either winding, so normalize
    // the offset direction relative to the graded region.
    for (side in [-1, 1]) {
      final shifted:Array<Array<Vertex>> = [];
      var start = 0;
      for (k in 0...rings.length) {
        final ring = rings[k];
        final n = ring.length;
        var area = 0.0;
        for (i in 0...n) area += cross(ring[0], ring[i], ring[(i + 1) % n]);
        final w = ((area > 0) == (k == 0) ? side : -side) * thickness / 2;
        final face = [for (i in 0...n) corner(ring, i, start, w, fallback)];
        start += n;
        for (i in 0...n) {
          final j = (i + 1) % n;
          if ((face[j].x - face[i].x) * (ring[j].x - ring[i].x) + (face[j].y - face[i].y) * (ring[j].y - ring[i].y)
            <= 0) {
            return Err(error);
          }
        }
        shifted.push(face);
      }
      final face = GradeFootprint(shifted);
      if (face.validate().isErr()) return Err(error);
      if (side == -1) outer = face;
    }
    return Ok(outer);
  }

  // Interpolate on the offset edge so adjacent survey facets share exactly
  // the same wall endpoints, including where the grade changes sign.
  internal function wallPoint(index:Int, p:Vertex, w:Float, fallback:String):Vertex {
    final edge = edges[index];
    final dx = edge.b.x - edge.a.x;
    final dy = edge.b.y - edge.a.y;
    final t = ((p.x - edge.a.x) * dx + (p.y - edge.a.y) * dy) / (dx * dx + dy * dy);
    var i = index;
    for (ring in rings) {
      if (i < ring.length) {
        final a = corner(ring, i, index - i, w, fallback);
        final b = corner(ring, (i + 1) % ring.length, index - i, w, fallback);
        return Vertex(a.x + t * (b.x - a.x), a.y + t * (b.y - a.y), p.z);
      }
      i -= ring.length;
    }
    throw Exception("Unknown platform edge");
  }

  internal function cap(index:Int, p:Vertex, fallback:String):Bool {
    final e = edges[index];
    for (i in 0...edges.length) {
      if (i != index && owners[i] == owners[index] && treatment(i, fallback) == "retained") {
        final s = edges[i];
        if ((Math.abs(s.a.x - p.x) < 1e-6 && Math.abs(s.a.y - p.y) < 1e-6)
          || (Math.abs(s.b.x - p.x) < 1e-6 && Math.abs(s.b.y - p.y) < 1e-6)) {
          return false;
        }
      }
    }
    return (Math.abs(e.a.x - p.x) < 1e-6 && Math.abs(e.a.y - p.y) < 1e-6)
      || (Math.abs(e.b.x - p.x) < 1e-6 && Math.abs(e.b.y - p.y) < 1e-6);
  }

  static function cross(a:Vertex, b:Vertex, p:Vertex):Float
    return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);

  static function inside(ring:Array<Vertex>, x:Float, y:Float):Bool {
    var hit = false;
    var a = ring[ring.length - 1];
    for (b in ring) {
      if ((a.y > y) != (b.y > y) && x < a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y)) hit = !hit;
      a = b;
    }
    return hit;
  }

  static function separate(a:Float, b:Float, c:Float, d:Float):Bool
    return Math.max(a, b) < Math.min(c, d) || Math.min(a, b) > Math.max(c, d);

  /** Boundaries cannot cross or touch. A pad may sit inside a courtyard. */
  public function overlaps(other:GradeFootprint):Bool {
    for (e in edges) {
      for (f in other.edges) {
        final a = e.a;
        final b = e.b;
        final c = f.a;
        final d = f.b;
        if (!separate(a.x, b.x, c.x, d.x) && !separate(a.y, b.y, c.y, d.y)
          && cross(a, b, c) * cross(a, b, d) <= 0 && cross(c, d, a) * cross(c, d, b) <= 0) {
          return true;
        }
      }
    }
    return region([other.rings[0][0]]) == -1 || other.region([rings[0][0]]) == -1;
  }

  public static function pointToSegmentDistance(px:Float, py:Float, a:Vertex, b:Vertex):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len2 = dx * dx + dy * dy;
    if (len2 <= 1e-12) {
      final ux = px - a.x;
      final uy = py - a.y;
      return Math.sqrt(ux * ux + uy * uy);
    }
    final t = Math.max(0.0, Math.min(1.0, ((px - a.x) * dx + (py - a.y) * dy) / len2));
    final cx = a.x + t * dx - px;
    final cy = a.y + t * dy - py;
    return Math.sqrt(cx * cx + cy * cy);
  }

  function onBoundary(x:Float, y:Float, tol:Float = 1e-6):Bool {
    for (e in edges) {
      if (pointToSegmentDistance(x, y, e.a, e.b) <= tol) return true;
    }
    return false;
  }

  /** Whether (x, y) lies inside or on the boundary of the graded footprint. */
  public function containsPoint(x:Float, y:Float, tol:Float = 1e-6):Bool {
    if (onBoundary(x, y, tol)) return true;
    return region([Vertex(x, y, 0)]) == -1;
  }

  /** Whether (x, y) lies strictly inside the graded footprint, clear of all edges. */
  public function containsPointStrict(x:Float, y:Float, tol:Float = 1e-6):Bool {
    if (onBoundary(x, y, tol)) return false;
    return region([Vertex(x, y, 0)]) == -1;
  }

  static function strictCross(a:Vertex, b:Vertex, c:Vertex, d:Vertex):Bool {
    if (separate(a.x, b.x, c.x, d.x) || separate(a.y, b.y, c.y, d.y)) return false;
    final c1 = cross(a, b, c);
    final c2 = cross(a, b, d);
    final c3 = cross(c, d, a);
    final c4 = cross(c, d, b);
    return ((c1 > 1e-7 && c2 < -1e-7) || (c1 < -1e-7 && c2 > 1e-7))
      && ((c3 > 1e-7 && c4 < -1e-7) || (c3 < -1e-7 && c4 > 1e-7));
  }

  static function segmentHits(a:Vertex, b:Vertex, otherEdges:Array<Segment>):Array<Float> {
    final cuts = [0.0, 1.0];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    for (e in otherEdges) {
      final ex = e.b.x - e.a.x;
      final ey = e.b.y - e.a.y;
      final det = dx * ey - dy * ex;
      if (Math.abs(det) > 1e-8) {
        final rx = e.a.x - a.x;
        final ry = e.a.y - a.y;
        final t = (rx * ey - ry * ex) / det;
        final s = (rx * dy - ry * dx) / det;
        if (t > 1e-9 && t < 1 - 1e-9 && s >= -1e-9 && s <= 1 + 1e-9) cuts.push(t);
      } else {
        final len2 = dx * dx + dy * dy;
        if (len2 > 1e-12) {
          for (pt in [e.a, e.b]) {
            if (pointToSegmentDistance(pt.x, pt.y, a, b) <= 1e-6) {
              final t = ((pt.x - a.x) * dx + (pt.y - a.y) * dy) / len2;
              if (t > 1e-9 && t < 1 - 1e-9) cuts.push(t);
            }
          }
        }
      }
    }
    cuts.sort((u, v) -> std.Comparison.compare(u, v));
    return cuts;
  }

  // Interior sample point guaranteed to lie strictly inside a simple ring.
  static function interiorSample(ring:Array<Vertex>):Null<Vertex> {
    final ys = [for (p in ring) p.y];
    ys.sort((u, v) -> std.Comparison.compare(u, v));
    var bestSpan = -1.0;
    var sampleX = 0.0;
    var sampleY = 0.0;
    for (i in 1...ys.length) {
      if (ys[i] - ys[i - 1] <= 1e-7) continue;
      final midY = (ys[i] + ys[i - 1]) / 2;
      final xs:Array<Float> = [];
      var prev = ring[ring.length - 1];
      for (curr in ring) {
        if ((prev.y > midY) != (curr.y > midY))
          xs.push(prev.x + (midY - prev.y) * (curr.x - prev.x) / (curr.y - prev.y));
        prev = curr;
      }
      xs.sort((u, v) -> std.Comparison.compare(u, v));
      var j = 1;
      while (j < xs.length) {
        final span = (xs[j] - xs[j - 1]) * (ys[i] - ys[i - 1]);
        if (span > bestSpan) {
          bestSpan = span;
          sampleX = (xs[j] + xs[j - 1]) / 2;
          sampleY = midY;
        }
        j += 2;
      }
    }
    return bestSpan > 0 ? Vertex(sampleX, sampleY, 0) : null;
  }

  /** Whether two footprints share positive interior area (touching along an edge or corner returns false). */
  public function overlapsInterior(other:GradeFootprint):Bool {
    var east = west;
    var north = south;
    for (e in edges) {
      east = Math.max(east, Math.max(e.a.x, e.b.x));
      north = Math.max(north, Math.max(e.a.y, e.b.y));
    }
    var oEast = other.west;
    var oNorth = other.south;
    for (e in other.edges) {
      oEast = Math.max(oEast, Math.max(e.a.x, e.b.x));
      oNorth = Math.max(oNorth, Math.max(e.a.y, e.b.y));
    }
    if (east <= other.west + 1e-6 || oEast <= west + 1e-6 || north <= other.south + 1e-6 || oNorth <= south + 1e-6)
      return false;
    for (e in edges) {
      for (f in other.edges) {
        if (strictCross(e.a, e.b, f.a, f.b)) return true;
      }
    }
    for (ring in rings) {
      for (p in ring) {
        if (other.containsPointStrict(p.x, p.y)) return true;
      }
    }
    for (ring in other.rings) {
      for (p in ring) {
        if (containsPointStrict(p.x, p.y)) return true;
      }
    }
    for (e in edges) {
      final cuts = segmentHits(e.a, e.b, other.edges);
      for (i in 1...cuts.length) {
        if (cuts[i] - cuts[i - 1] < 1e-9) continue;
        final t = (cuts[i] + cuts[i - 1]) / 2;
        if (other.containsPointStrict(e.a.x + t * (e.b.x - e.a.x), e.a.y + t * (e.b.y - e.a.y))) return true;
      }
    }
    for (e in other.edges) {
      final cuts = segmentHits(e.a, e.b, edges);
      for (i in 1...cuts.length) {
        if (cuts[i] - cuts[i - 1] < 1e-9) continue;
        final t = (cuts[i] + cuts[i - 1]) / 2;
        if (containsPointStrict(e.a.x + t * (e.b.x - e.a.x), e.a.y + t * (e.b.y - e.a.y))) return true;
      }
    }
    final aSample = rings.length > 0 ? interiorSample(rings[0]) : null;
    if (aSample != null && other.containsPointStrict(aSample.x, aSample.y)) return true;
    final bSample = other.rings.length > 0 ? interiorSample(other.rings[0]) : null;
    return bSample != null && containsPointStrict(bSample.x, bSample.y);
  }

  /** Whether every point of `inner` lies inside or on the boundary of this footprint. */
  public function containsFootprint(inner:GradeFootprint):Bool {
    for (ring in inner.rings) {
      for (p in ring) {
        if (!containsPoint(p.x, p.y)) return false;
      }
    }
    for (e in inner.edges) {
      final cuts = segmentHits(e.a, e.b, edges);
      for (i in 1...cuts.length) {
        if (cuts[i] - cuts[i - 1] < 1e-9) continue;
        final t = (cuts[i] + cuts[i - 1]) / 2;
        if (!containsPoint(e.a.x + t * (e.b.x - e.a.x), e.a.y + t * (e.b.y - e.a.y))) return false;
      }
    }
    if (!disjoint && rings.length > 1) {
      for (i in 1...rings.length) {
        final hole = GradeFootprint([rings[i]]);
        if (hole.overlapsInterior(inner)) return false;
      }
    }
    final sample = inner.rings.length > 0 ? interiorSample(inner.rings[0]) : null;
    return sample == null || containsPoint(sample.x, sample.y);
  }

  /** Minimum Euclidean distance between two footprints in mm (0 if touching or overlapping). */
  public function distanceTo(other:GradeFootprint):Float {
    if (overlaps(other)) return 0.0;
    var best = Math.POSITIVE_INFINITY;
    for (ring in rings) {
      for (p in ring) {
        for (e in other.edges)
          best = Math.min(best, pointToSegmentDistance(p.x, p.y, e.a, e.b));
      }
    }
    for (ring in other.rings) {
      for (p in ring) {
        for (e in edges)
          best = Math.min(best, pointToSegmentDistance(p.x, p.y, e.a, e.b));
      }
    }
    return best.isFinite() ? best : 0.0;
  }

  /** Ear-clipping triangulation into convex CCW triangles covering the footprint area. */
  internal function triangles():Array<Array<Vertex>> {
    final result:Array<Array<Vertex>> = [];
    final outerCount = disjoint ? rings.length : 1;
    for (r in 0...outerCount) {
      final source = rings[r];
      if (source.length < 3) continue;
      final poly = source.copy();
      var signed = 0.0;
      for (i in 0...poly.length) signed += cross(poly[0], poly[i], poly[(i + 1) % poly.length]);
      if (signed < 0) poly.reverse();
      var guard = poly.length * poly.length + 10;
      while (poly.length > 3 && guard-- > 0) {
        var clipped = false;
        final n = poly.length;
        for (i in 0...n) {
          final prev = poly[(i + n - 1) % n];
          final curr = poly[i];
          final next = poly[(i + 1) % n];
          if (cross(prev, curr, next) <= 1e-8) continue;
          var empty = true;
          for (j in 0...n) {
            if (j == i || j == (i + n - 1) % n || j == (i + 1) % n) continue;
            final pt = poly[j];
            if (cross(prev, curr, pt) >= -1e-8 && cross(curr, next, pt) >= -1e-8
              && cross(next, prev, pt) >= -1e-8) {
              empty = false;
              break;
            }
          }
          if (empty) {
            result.push([prev, curr, next]);
            poly.splice(i, 1);
            clipped = true;
            break;
          }
        }
        if (!clipped) break;
      }
      if (poly.length == 3 && cross(poly[0], poly[1], poly[2]) > 1e-8) result.push([poly[0], poly[1], poly[2]]);
    }
    if (!disjoint && rings.length > 1) {
      var cells = result;
      for (i in 1...rings.length) {
        final hole = GradeFootprint([rings[i]]);
        final nextCells:Array<Array<Vertex>> = [];
        for (cell in cells) {
          for (piece in hole.split(cell)) {
            if (hole.region(piece) != -1) nextCells.push(piece);
          }
        }
        cells = nextCells;
      }
      return cells;
    }
    return result;
  }

  public function validate():Result<Bool, String> {
    if (treatments.length != edges.length
      || treatments.exists(m -> (switch m {
        case "" | "vertical" | "batter" | "retained": false;
        default: true;
      }))) {
      return Err("Choose vertical, batter or retained for each platform edge");
    }
    if (rings.length == 0 || edges.length > 256) return Err("Use a platform with up to 256 total corners");
    var start = 0;
    for (ring in rings) {
      final n = ring.length;
      if (n < 3) return Err("Each platform or exclusion needs at least three corners");
      for (i in 0...n) {
        final a = ring[i];
        final b = ring[(i + 1) % n];
        final prev = ring[(i + n - 1) % n];
        if (!a.x.isFinite() || !a.y.isFinite() || (a.x == b.x && a.y == b.y))
          return Err("Invalid or repeated platform corner");
        if (cross(prev, a, b) == 0 && (prev.x - a.x) * (b.x - a.x) + (prev.y - a.y) * (b.y - a.y) > 0)
          return Err("Platform edges cannot double back");
        for (j in 0...start + i) {
          if ((j == start + i - 1 && i > 0) || (j == start && i == n - 1)) continue;
          final c = edges[j].a;
          final d = edges[j].b;
          if (!separate(a.x, b.x, c.x, d.x) && !separate(a.y, b.y, c.y, d.y)
            && cross(a, b, c) * cross(a, b, d) <= 0 && cross(c, d, a) * cross(c, d, b) <= 0) {
            return Err("Platform and exclusion edges cannot cross or touch");
          }
        }
      }
      start += n;
    }
    for (i in 1...rings.length) {
      final p = rings[i][0];
      if (!inside(rings[0], p.x, p.y)) return Err("Exclusions must be inside the platform");
      for (j in 1...rings.length) {
        if (i != j && inside(rings[j], p.x, p.y))
          return Err("Exclusions cannot contain each other");
      }
    }
    if (areaM2 <= 0 || !areaM2.isFinite()) return Err("Platform needs positive area");
    return Ok(true);
  }

  public function region(poly:Array<Vertex>):Int {
    var x = 0.0;
    var y = 0.0;
    for (p in poly) {
      x += p.x;
      y += p.y;
    }
    if (disjoint) {
      x /= poly.length;
      y /= poly.length;
      var hit = false;
      for (e in edges) {
        final a = e.a;
        final b = e.b;
        if ((a.y > y) != (b.y > y) && x < a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y)) hit = !hit;
      }
      return hit ? -1 : 0;
    }
    // -1 is graded, 0 is exterior, positive indices identify exclusions.
    for (i in 0...rings.length) {
      if (inside(rings[i], x / poly.length, y / poly.length) != (i == 0)) return i;
    }
    return -1;
  }

  // Split convex survey cells on the supporting lines of nearby edges.
  // The resulting cells never straddle a boundary, even at reentrant corners.
  public function split(poly:Array<Vertex>):Array<Array<Vertex>> {
    var cells = [poly];
    final zero = Surface(0, 0, 0);
    for (edge in edges) {
      final a = edge.a;
      final b = edge.b;
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final len = Math.sqrt(dx * dx + dy * dy);
      final side = Surface(-dy / len, dx / len, (dy * a.x - dx * a.y) / len);
      final next:Array<Array<Vertex>> = [];
      for (cell in cells) {
        if (cell.exists(p -> side.value(p) > 1e-7) && cell.exists(p -> side.value(p) < -1e-7)
          && cell.exists(p -> (p.x - a.x) * dx + (p.y - a.y) * dy >= -1e-7)
          && cell.exists(p -> (p.x - b.x) * dx + (p.y - b.y) * dy <= 1e-7)) {
          next.push(Patch.half(cell, side, zero));
          next.push(Patch.half(cell, zero, side));
        } else {
          next.push(cell);
        }
      }
      cells = next;
    }
    return cells;
  }
}
