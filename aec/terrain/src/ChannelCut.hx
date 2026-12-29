package materia.terrain;

import materia.terrain.Grading.Patch;
import materia.terrain.Grading.Surface;
import materia.terrain.Terrain.Vertex;

/** Shared dimensions in mm. Batter is horizontal run per unit rise on each bank. */
struct ChannelProfile {
  public final width:Float;
  public final depth:Float;
  public final batter:Float;
}

/** One triangular face of the invert or bank, projected into the grading mesh. */
private class Facet {
  final bounds:GradeFootprint;
  public final plane:Surface;
  final east:Float;
  final north:Float;

  public function new(a:Vertex, b:Vertex, c:Vertex, channel:Int) {
    bounds = GradeFootprint([[a, b, c]]);
    east = Math.max(a.x, Math.max(b.x, c.x));
    north = Math.max(a.y, Math.max(b.y, c.y));
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final dz = b.z - a.z;
    final u = c.x - a.x;
    final v = c.y - a.y;
    final w = c.z - a.z;
    final det = dx * v - dy * u;
    final sx = (dz * v - dy * w) / det;
    final sy = (dx * w - dz * u) / det;
    plane = Surface(sx, sy, a.z - sx * a.x - sy * a.y, false, channel);
  }

  public function overlaps(w:Float, s:Float, e:Float, n:Float):Bool
    return e > bounds.west && w < east && n > bounds.south && s < north;

  public function cut(part:Patch, out:Array<Patch>):Void {
    final poly = part.poly;
    if (!poly.exists(p -> part.plane.value(p) > plane.value(p) + 1e-7)) {
      out.push(part);
      return;
    }
    for (cell in bounds.split(poly)) {
      final piece = Patch(cell, part.plane);
      if (bounds.region(cell) == -1) piece.select(plane, true, out);
      else out.push(piece);
    }
  }
}

/** A sweep along validated finished-grade edges. Shared mitres keep bed
    elevations continuous even when successive legs have different falls. */
class ChannelCut {
  final facets:Array<Facet>;
  internal final outline:GradeFootprint;

  function new(rings:Array<Array<Vertex>>, faces:Array<Facet>) {
    facets = faces;
    outline = GradeFootprint(rings);
  }

  internal static function bases(panels:Array<ChannelVolume>, rings:Array<Array<Vertex>>):ChannelCut {
    final faces:Array<Facet> = [];
    for (panel in panels) faces.push(Facet(panel.poly[0], panel.poly[1], panel.poly[2], -faces.length - 1));
    return ChannelCut(rings, faces);
  }

  internal static function basePanel(a:Vertex, b:Vertex, c:Vertex, depth:Float):ChannelVolume {
    final low = Facet(a, b, c, 0).plane;
    return ChannelVolume(0, [a, b, c], low, Surface(low.x, low.y, low.z + depth));
  }

  public static function create(paths:Array<Array<Vertex>>, spec:ChannelProfile):Result<ChannelCut, String> {
    final half = spec.width / 2;
    final rise = spec.depth;
    final run = rise * spec.batter;
    if (!half.isFinite() || !rise.isFinite() || half <= 0 || rise <= 0)
      return Err("Channel width and depth must be positive");
    if (!run.isFinite() || run < 0) return Err("Channel side slope must be nonnegative");
    final rings:Array<Array<Vertex>> = [];
    final faces:Array<Facet> = [];
    final offsets = run > 0 ? [-half - run, -half, half, half + run] : [-half, half];
    for (path in paths) {
      final channel = rings.length + 1;
      final normals:Array<Vertex> = [];
      for (i in 1...path.length) {
        final dx = path[i].x - path[i - 1].x;
        final dy = path[i].y - path[i - 1].y;
        final length = Math.sqrt(dx * dx + dy * dy);
        if (length < 1e-6) return Err("Choose distinct channel points");
        normals.push(Vertex(-dy / length, dx / length, 0));
      }
      final left:Array<Vertex> = [];
      final right:Array<Vertex> = [];
      var prior:Array<Vertex> = [];
      for (i in 0...path.length) {
        final p = path[i];
        final a = normals[i == 0 ? 0 : i - 1];
        final b = normals[i == normals.length ? i - 1 : i];
        final k = 1 + a.x * b.x + a.y * b.y;
        if (k < 1e-6) return Err("Channel turn is too sharp");
        final row = [for (s in offsets) Vertex(p.x + s * (a.x + b.x) / k, p.y + s * (a.y + b.y) / k,
          Math.abs(s) > half ? p.z : p.z - rise)];
        left.push(row[row.length - 1]);
        right.push(row[0]);
        if (i > 0) {
          for (j in 0...row.length) {
            final dx = row[j].x - prior[j].x;
            final dy = row[j].y - prior[j].y;
            if (dx * a.y - dy * a.x < 1e-6) return Err("Narrow the channel or lengthen the turn");
            if (j == 0) continue;
            faces.push(Facet(prior[j - 1], row[j - 1], row[j], channel));
            faces.push(Facet(prior[j - 1], row[j], prior[j], channel));
          }
        }
        prior = row;
      }
      left.reverse();
      rings.push(right.concat(left));
    }
    return Ok(ChannelCut(rings, faces));
  }

  // Lower the surface only. Adjacent and overlapping paths share one excavation.
  internal function apply(part:Patch):Array<Patch> {
    var west = Math.POSITIVE_INFINITY;
    var south = west;
    var east = -west;
    var north = east;
    for (p in part.poly) {
      west = Math.min(west, p.x);
      east = Math.max(east, p.x);
      south = Math.min(south, p.y);
      north = Math.max(north, p.y);
    }
    var pieces = [part];
    for (facet in facets) {
      if (facet.overlaps(west, south, east, north)) {
        final out:Array<Patch> = [];
        for (piece in pieces) facet.cut(piece, out);
        pieces = out;
      }
    }
    return pieces;
  }
}
