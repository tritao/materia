package materia.stock.ring;

import materia.gear.GearSpec;
import materia.gear.ToothProfile;
import materia.spatial.Vec2;

/** Samples an ideal, undeformed spur gear on an existing ring lattice.
    Only angular crossings are solved; there is no angular tessellation error. */
class RingGearTarget {
  public static function create(grid:RingGrid, spec:GearSpec):RingStock {
    final profile = spec.profile();
    final stock = RingStock.annulus(grid);
    try {
      var first = 0;
      while (first < grid.axialCount && grid.z(first) < 0) first++;
      var end = first;
      while (end < grid.axialCount && grid.z(end) <= spec.faceWidth) end++;
      for (r in 0...grid.radialCount) {
        final cuts:Array<RingCut> = [];
        if (first > 0) cuts.push(RingCut(r, 0, first, 0, 2 * Math.PI, 0, 0));
        if (end < grid.axialCount) cuts.push(RingCut(r, end, grid.axialCount - end, 0, 2 * Math.PI, 0, 0));
        if (end > first) {
          final material = angles(profile, grid.radius(r));
          var cursor = 0.0;
          for (span in material) {
            if (span.lo > cursor) cuts.push(RingCut(r, first, end - first, cursor, span.lo - cursor, 0, 0));
            cursor = span.hi;
          }
          if (cursor < 2 * Math.PI) cuts.push(RingCut(r, first, end - first, cursor, 2 * Math.PI - cursor, 0, 0));
        }
        stock.cutRegion(cuts);
      }
      return stock;
    } catch (error:Exception) {
      stock.dispose();
      throw error;
    }
  }

  static function angles(profile:ToothProfile, radius:Float):Array<RingInterval> {
    final spec = profile.gearSpec();
    final full = 2 * Math.PI;
    if ((!spec.internal
      && radius <= spec.rootRadius()) || (spec.internal && radius >= spec.rootRadius())) {
      return [RingInterval(0,
        full,
        -1,
        -1,
        -1,
        -1)];
    }
    if ((!spec.internal && radius > spec.tipRadius()) || (spec.internal && radius < spec.tipRadius())) return [];
    final lo = Math.min(profile.rootJoinRadius(), profile.tipJoinRadius());
    final hi = Math.max(profile.rootJoinRadius(), profile.tipJoinRadius());
    var point:Vec2;
    if (radius >= lo && radius <= hi) {
      point = profile.flankAtRadius(radius);
    }
    else {
      final root = spec.sign() * (radius - profile.rootJoinRadius()) < 0;
      var a = 0.0;
      var b = 1.0;
      // Root parameter runs flank->root; tip parameter runs flank->tip.
      final increasing = root ? spec.internal : !spec.internal;
      for (_ in 0...64) {
        final t = (a + b) / 2;
        final p = root ? profile.rootFillet(t) : profile.tipFillet(t);
        if ((p.norm() < radius) == increasing) a = t;
        else b = t;
      }
      point = root ? profile.rootFillet((a + b) / 2) : profile.tipFillet((a + b) / 2);
    }
    final half = Math.atan2(point.x, point.y);
    final pitch = full / spec.teeth;
    final spans:Array<RingInterval> = [];
    for (tooth in 0...spec.teeth) {
      final centre = (Math.PI / 2 + tooth * pitch) % full;
      final left = centre - half;
      final right = centre + half;
      if (left < 0) {
        spans.push(RingInterval(0, right, -1, -1, -1, -1));
        spans.push(RingInterval(left + full, full, -1, -1, -1, -1));
      } else if (right > full) {
        spans.push(RingInterval(left, full, -1, -1, -1, -1));
        spans.push(RingInterval(0, right - full, -1, -1, -1, -1));
      } else {
        spans.push(RingInterval(left, right, -1, -1, -1, -1));
      }
    }
    spans.sort((a, b) -> std.Comparison.compare(a.lo, b.lo));
    return spans;
  }
}
