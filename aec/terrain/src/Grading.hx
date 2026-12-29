package materia.terrain;

import materia.terrain.Earthworks.Excavation;
import materia.terrain.Terrain.Vertex;

struct WallBaseSpec {
  public final thickness:Float;
  public final toe:Float;
  public final heel:Float;
}

/** Local bounds in mm. Slopes in percent. Batter ratios are horizontal / vertical. */
struct Grading {
  public final bounded:Bool;
  public final west:Float;
  public final south:Float;
  public final width:Float;
  public final depth:Float;
  public final slopeX:Float;
  public final slopeY:Float;
  public final edge:String;
  public final batter:Float;
  public final thickness:Float;
  public final pitBatter:Float;
  public final footprint:Null<GradeFootprint> = null;
  public final base:Null<WallBaseSpec> = null;

  // Either side may retain soil along a sloping run.
  public function envelope():Float return thickness + (base == null ? 0 : 2 * Math.max(base.toe, base.heel));

  public function east():Float return west + width;
  public function north():Float return south + depth;

  public function validate():Result<Bool, String> {
    if (pitBatter < 0 || !pitBatter.isFinite()) return Err("Excavation batter must be nonnegative");
    if (!bounded) return Ok(true);
    if ((switch edge {
      case "vertical" | "batter" | "retained": false;
      default: true;
    })) {
      return Err("Choose vertical, batter or retained edges");
    }
    final bank = footprint?.uses("batter", edge) ?? edge == "batter";
    final wall = footprint?.uses("retained", edge) ?? edge == "retained";
    if (bank && (!batter.isFinite() || batter <= 0)) return Err("Platform batter must be positive");
    if (wall && (!thickness.isFinite() || thickness <= 0)) return Err("Wall thickness must be positive");
    if (wall && base != null && (!base.thickness.isFinite() || base.thickness <= 0 || !base.toe.isFinite()
      || !base.heel.isFinite() || base.toe < 0 || base.heel < 0)) {
      return Err("Use a positive wall base thickness and nonnegative toe and heel projections");
    }
    if (footprint != null) {
      _ = try footprint.validate();
      if (wall) _ = try footprint.checkWalls(envelope(), edge);
      // The cut and fill envelopes must straddle the extended grade plane
      // along every edge normal, including at the ends of short edges.
      if (bank && Math.sqrt(slopeX * slopeX + slopeY * slopeY) * batter >= 100)
        return Err("Use a steeper batter or reduce the platform slope");
      return Ok(true);
    }
    if (width <= 0 || depth <= 0) return Err("Platform width and depth must be positive");
    if (edge == "retained" && envelope() >= Math.min(width, depth))
      return Err("Wall including its base must be smaller than the platform");
    return Ok(true);
  }
}

/** One bounded grade in the project frame. */
class Platform {
  public final spec:Grading;
  public final shape:GradeFootprint;
  internal final plane:Surface;

  public function new(public final id:String, public final level:Float, g:Grading) {
    shape = g.footprint ?? GradeFootprint([[
      Vertex(g.west, g.south, 0),
      Vertex(g.east(), g.south, 0),
      Vertex(g.east(), g.north(), 0),
      Vertex(g.west, g.north(), 0)
    ]]);
    spec = Grading(true, g.west, g.south, g.width, g.depth, g.slopeX, g.slopeY, g.edge, g.batter, g.thickness,
      g.pitBatter, shape, g.base);
    final sx = g.slopeX / 100;
    final sy = g.slopeY / 100;
    plane = Surface(sx, sy, level - sx * shape.west - sy * shape.south);
  }
}

/** An affine elevation over one survey facet. Ground reads the original Z. */
internal struct Surface {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final ground:Bool = false;
  public final channel:Int = 0; // Positive path ID or negative wall base panel ID, both 1-based

  public function value(p:Vertex):Float return ground ? p.z : x * p.x + y * p.y + z;
  public function plus(b:Surface, k:Float):Surface return Surface(x + k * b.x, y + k * b.y, z + k * b.z);
}

/** Grading inputs for `Patch.form`. */
typedef PatchGradeSpec = {
  mx:Float,
  my:Float,
  grade:Null<Float>,
  grading:Grading,
  pits:Array<Excavation>,
  limit:Float,
  region:Int,
  pads:Array<Platform>,
  owner:Int
} internal struct Patch {
  public final poly:Array<Vertex>;
  public final plane:Surface;

  // Keep the side where a >= b. New vertices retain surveyed elevations.
  public static function half(points:Array<Vertex>, a:Surface, b:Surface):Array<Vertex> {
    final result:Array<Vertex> = [];
    var p = points[points.length - 1];
    var d = a.value(p) - b.value(p);
    for (q in points) {
      final e = a.value(q) - b.value(q);
      if (d * e < 0) {
        final t = d / (d - e);
        result.push(Vertex(p.x + t * (q.x - p.x), p.y + t * (q.y - p.y), p.z + t * (q.z - p.z)));
      }
      if (e >= 0) result.push(q);
      d = e;
      p = q;
    }
    return result;
  }

  /** Select the lower or higher surface, splitting only where they cross. */
  public function select(other:Surface, lower:Bool, out:Array<Patch>):Void {
    final a = lower ? other : plane;
    final b = lower ? plane : other;
    if (!poly.exists(p -> a.value(p) < b.value(p))) out.push(this);
    else if (!poly.exists(p -> a.value(p) > b.value(p))) {
      out.push(Patch(poly, other));
    }
    else {
      out.push(Patch(half(poly, a, b), plane));
      out.push(Patch(half(poly, b, a), other));
    }
  }

  /** Axis cuts already isolate the rectangle. Beyond a corner the two
      perpendicular slopes meet at a mitre, along the equal-distance line. */
  public function ramp(r:Excavation, midX:Float, midY:Float, ratio:Float, platform:Bool, out:Array<Patch>):Void {
    final dx = if (midX < r.west) Surface(-1, 0, r.west) else if (midX > r.east) Surface(1, 0, -r.east) else Surface(0,
      0, 0);
    final dy = if (midY < r.south) Surface(0, -1, r.south) else if (midY > r.north) Surface(0, 1,
      -r.north) else Surface(0, 0, 0);
    final distances:Array<Patch> = [];
    Patch(poly, dx).select(dy, false, distances);
    for (d in distances) {
      if (platform) {
        // Clamp the survey between the falling fill and rising cut planes.
        final upper:Array<Patch> = [];
        Patch(d.poly, Surface(0, 0, 0, true)).select(plane.plus(d.plane, 1 / ratio), true, upper);
        for (u in upper) u.select(plane.plus(d.plane, -1 / ratio), false, out);
      } else {
        final cap = Surface(0, 0, r.bottom).plus(d.plane, 1 / ratio);
        Patch(d.poly, plane).select(cap, true, out);
      }
    }
  }

  // Intersect a convex patch with the region where all four edge planes
  // improve the current elevation. Outside this region the old plane wins.
  function envelope(planes:Array<Surface>, cut:Bool, out:Array<Patch>):Void {
    var cell = poly;
    final unchanged:Array<Patch> = [];
    for (s in planes) {
      final a = cut ? plane : s;
      final b = cut ? s : plane;
      if (!cell.exists(p -> a.value(p) - b.value(p) > 1e-7)) {
        out.push(this);
        return;
      }
      if (cell.exists(p -> b.value(p) - a.value(p) > 1e-7)) {
        unchanged.push(Patch(half(cell, b, a), plane));
        cell = half(cell, a, b);
      }
    }
    for (piece in unchanged) out.push(piece);
    var inside = [Patch(cell, planes[0])];
    for (i in 1...planes.length) {
      final next:Array<Patch> = [];
      for (part in inside) part.select(planes[i], !cut, next);
      inside = next;
    }
    for (piece in inside) out.push(piece);
  }

  // Each finite edge contributes a rising cut and falling fill surface.
  // Normal planes follow the edge grade. End planes stop a short segment
  // from influencing distant ground along its infinite supporting line.
  static function banks(input:Array<Patch>, pad:Surface, shape:GradeFootprint, ratio:Float, region:Int, fallback:String,
      passes:Array<Bool>):Array<Patch> {
    var parts = input;
    for (i in 0...shape.edges.length) {
      if (shape.owners[i] != region || shape.treatment(i, fallback) != "batter") continue;
      final e = shape.edges[i];
      final dx = e.b.x - e.a.x;
      final dy = e.b.y - e.a.y;
      final len = Math.sqrt(dx * dx + dy * dy);
      final x = dx / len;
      final y = dy / len;
      final along = Surface(x, y, -x * e.a.x - y * e.a.y);
      final normal = Surface(-y, x, y * e.a.x - x * e.a.y);
      final start = Surface(0, 0, pad.value(e.a));
      final end = Surface(0, 0, pad.value(e.b));
      final grade = start.plus(along, pad.x * x + pad.y * y);
      for (cut in passes) {
        final k = (cut ? 1 : -1) / ratio;
        final planes = [
          grade.plus(normal, k),
          grade.plus(normal, -k),
          start.plus(along, -k),
          end.plus(Surface(x, y, along.z - len), k)
        ];
        final next:Array<Patch> = [];
        for (part in parts) part.envelope(planes, cut, next);
        parts = next;
      }
    }
    return parts;
  }

  // Apply the highest fill, then the lowest cut. Where they disagree
  // there is no surface that can satisfy both requested batter ratios.
  static function combine(poly:Array<Vertex>, pads:Array<Platform>, owner:Int):Result<Array<Patch>, String> {
    if (owner >= 0) return Ok([Patch(poly, pads[owner].plane)]);
    var parts = [Patch(poly, Surface(0, 0, 0, true))];
    final regions = [for (p in pads) p.shape.region(poly)];
    for (cut in [false, true]) {
      for (i in 0...pads.length) {
        final p = pads[i];
        parts = banks(parts, p.plane, p.shape, p.spec.batter, regions[i], p.spec.edge, [cut]);
      }
    }
    for (i in 0...pads.length) {
      final p = pads[i];
      for (part in parts) {
        final test = banks([part], p.plane, p.shape, p.spec.batter, regions[i], p.spec.edge, [false]);
        for (piece in test) {
          if (piece.poly.exists(v -> piece.plane.value(v) - part.plane.value(v) > 1e-5))
            return Err("Platform batters conflict. Increase spacing, steepen the slopes or use a retaining wall");
        }
      }
    }
    return Ok(parts);
  }

  public static function form(poly:Array<Vertex>, spec:PatchGradeSpec):Result<Array<Patch>, String> {
    final mx = spec.mx;
    final my = spec.my;
    final grade = spec.grade;
    final g = spec.grading;
    final pits = spec.pits;
    final limit = spec.limit;
    final region = spec.region;
    final pads = spec.pads;
    final owner = spec.owner;
    final ground = Surface(0, 0, 0, true);
    var parts:Array<Patch> = [];
    if (pads.length > 0) parts = try combine(poly, pads, owner);
    else if (grade == null) parts.push(Patch(poly, ground));
    else if (!g.bounded) parts.push(Patch(poly, Surface(0, 0, grade)));
    else if (g.footprint != null) {
      final sx = g.slopeX / 100;
      final sy = g.slopeY / 100;
      final pad = Surface(sx, sy, grade - sx * g.footprint.west - sy * g.footprint.south);
      if (region >= 0) {
        parts = banks([Patch(poly, ground)], pad, g.footprint, g.batter, region, g.edge, [
          true,
          false
        ]);
      }
      else {
        parts.push(Patch(poly, pad));
      }
    } else {
      final x = if (mx < g.west) g.west else if (mx > g.east()) g.east() else mx;
      final y = if (my < g.south) g.south else if (my > g.north()) g.north() else my;
      final sx = x == mx ? g.slopeX / 100 : 0.0;
      final sy = y == my ? g.slopeY / 100 : 0.0;
      final base = grade + (x - g.west) * g.slopeX / 100 + (y - g.south) * g.slopeY / 100;
      final pad = Patch(poly, Surface(sx, sy, base - sx * mx - sy * my));
      if (mx == x && my == y) parts.push(pad);
      else if (g.edge == "batter") {
        pad.ramp(Excavation(g.west, g.south, g.east(), g.north(), grade), mx, my,
          g.batter, true, parts);
      }
      else {
        parts.push(Patch(poly, ground));
      }
    }
    if (limit.isFinite()) {
      final capped:Array<Patch> = [];
      for (part in parts) part.select(Surface(0, 0, limit), true, capped);
      parts = capped;
    }
    if (g.pitBatter > 0) {
      for (pit in pits) {
        if (pit.bottom >= limit) continue;
        final next:Array<Patch> = [];
        for (part in parts) {
          if (part.poly.exists(p -> part.plane.value(p) > pit.bottom))
            part.ramp(pit, mx, my, g.pitBatter, false, next);
          else next.push(part);
        }
        parts = next;
      }
    }
    return Ok(parts);
  }

  internal static function trenchBanks(parts:Array<Patch>, shape:GradeFootprint, bottom:Float, ratio:Float):Array<Patch>
    return banks(parts, Surface(0, 0, bottom), shape, ratio, 0, "batter", [true]);

  public function splitDepth():Array<Patch> {
    final ground = Surface(0, 0, 0, true);
    if (plane.ground || !poly.exists(p -> p.z < plane.value(p))
      || !poly.exists(p -> p.z > plane.value(p))) {
      return [this];
    }
    return [Patch(half(poly, ground, plane), plane), Patch(half(poly, plane, ground), plane)];
  }
}
