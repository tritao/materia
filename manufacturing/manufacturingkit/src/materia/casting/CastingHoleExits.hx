package materia.casting;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingCavities.FinishedCastingCavity;
import materia.casting.CastingPrism.CastingPoint2;

/** Exact planar exit-disk/material intersection, with contact-only faces excluded.
 * Sections use the authoritative finished cavities; no design cut is clipped here.
 */
class CastingHoleExits {
  public static function intersectsMaterial(body:Array<CastingPrism>,
      cavities:Array<FinishedCastingCavity>,
      features:Array<CastingFeature>,
      exit:AssemblyFrame,
      radius:Float,
      owner:String):Bool {
    var material:Array<Array<CastingPoint2>> = [];
    for (prism in body) {
      final polygon = section(prism, exit);
      if (polygon.length >= 3) material.push(polygon);
    }
    if (material.length == 0) return false;
    for (cavity in cavities) {
      final source = features.filter(feature -> feature.id == cavity.featureId)[0];
      if (source.owner == owner || source.openings.length == 0) continue;
      for (prism in materia.casting.CastingCavities.prisms(cavity)) {
        final opening = section(prism, exit);
        if (opening.length < 3) continue;
        final next:Array<Array<CastingPoint2>> = [];
        for (polygon in material) {
          for (piece in subtract(polygon, opening)) next.push(piece);
        }
        material = next;
      }
    }
    for (polygon in material) {
      if (meetsDisk(polygon, radius)) return true;
    }
    return false;
  }

  /** Limit section on the outgoing side: a solid ending at this plane is contact. */
  static function section(prism:CastingPrism, exit:AssemblyFrame):Array<CastingPoint2> {
    final transform = F.compose(F.inverse(exit), prism.pose);
    final low = [for (p in prism.profile) F.transformPoint(transform, p.x, p.y, 0)];
    final high = [for (p in prism.profile) F.transformPoint(transform, p.x, p.y, prism.height)];
    var maximum = Math.NEGATIVE_INFINITY;
    var minimum = Math.POSITIVE_INFINITY;
    for (p in low.concat(high)) {
      maximum = Math.max(maximum, p.z);
      minimum = Math.min(minimum, p.z);
    }
    if (maximum <= 1e-9 || minimum > 1e-9) return [];
    final points:Array<CastingPoint2> = [];
    for (i in 0...low.length) {
      final j = (i + 1) % low.length;
      for (edge in [[low[i], low[j]], [high[i], high[j]], [low[i], high[i]]]) {
        final a = edge[0];
        final b = edge[1];
        if (Math.abs(a.z) <= 1e-9) points.push({x: a.x, y: a.y});
        if (a.z * b.z < 0) {
          final t = a.z / (a.z - b.z);
          points.push({x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y)});
        }
      }
    }
    if (points.length < 3) return [];
    var x = 0.0;
    var y = 0.0;
    for (p in points) {
      x += p.x;
      y += p.y;
    }
    x /= points.length;
    y /= points.length;
    points.sort((a, b) -> std.Comparison.compare(Math.atan2(a.y - y, a.x - x), Math.atan2(b.y - y, b.x - x)));
    final clean = CastingPolygons.clean(points);
    return clean.length >= 3 && CastingPolygons.area(clean) > 1e-9 ? clean : [];
  }

  static function subtract(polygon:Array<CastingPoint2>, opening:Array<CastingPoint2>):Array<Array<CastingPoint2>> {
    final result:Array<Array<CastingPoint2>> = [];
    var inside = polygon;
    for (i in 0...opening.length) {
      final p = opening[i];
      final q = opening[(i + 1) % opening.length];
      final a = q.y - p.y;
      final b = p.x - q.x;
      final c = a * p.x + b * p.y;
      final outside = CastingPolygons.halfPlane(inside, -a, -b, -c);
      if (outside.length >= 3 && CastingPolygons.area(outside) > 1e-9) result.push(outside);
      inside = CastingPolygons.halfPlane(inside, a, b, c);
      if (inside.length < 3) break;
    }
    return result;
  }

  static function meetsDisk(polygon:Array<CastingPoint2>, radius:Float):Bool {
    var inside = true;
    var nearest = Math.POSITIVE_INFINITY;
    for (i in 0...polygon.length) {
      final a = polygon[i];
      final b = polygon[(i + 1) % polygon.length];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      if (dx * -a.y - dy * -a.x < -1e-9) inside = false;
      final t = Math.max(0, Math.min(1, -(a.x * dx + a.y * dy) / (dx * dx + dy * dy)));
      final x = a.x + t * dx;
      final y = a.y + t * dy;
      nearest = Math.min(nearest, x * x + y * y);
    }
    return inside || nearest < radius * radius - 1e-9;
  }
}
