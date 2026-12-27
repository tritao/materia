package toolpathkit.setup;

import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;
import toolpathkit.path.RuledGeometry.StationPoints;

/**
  Conservative wire/box clearance, including curved motion and wire radius.
  The station curves are extrapolated to the box's full axial extent, so a
  fixture outside the material faces is checked too. Each bilinear sweep is
  contained by its four-point convex hull. Arc chords inflate that hull by
  their sag bound; hull/box separating axes prove clearance. A possible
  intersection refuses clearance rather than claiming exact contact.
 **/
class WireSweptClearance {
  public static function clear(geometry:PathGeometry,
      frame:WireFrame,
      box:Fixture,
      radius:Float,
      tolerance:Float = 0.000001,
      maxPatches:Int = 100000):Bool {
    if (!Math.isFinite(radius) || radius < 0 || !Math.isFinite(tolerance) || tolerance <= 0 || maxPatches < 1)
      throw "Wire swept clearance needs geometry, a box and finite nonnegative radius/positive budgets";
    var sides = RuledGeometry.sides(geometry);
    var lengthA = RuledGeometry.sideLength(sides.a), lengthB = RuledGeometry.sideLength(sides.b);
    // Clearance queries include a stationary wire, although the motion IR
    // rightly refuses a move with neither station travelling anywhere.
    function at(t:Float):StationPoints return {
      a: GeometryTools.pointAt(sides.a, lengthA * t),
      b: GeometryTools.pointAt(sides.b, lengthB * t)
    };
    var pair = at(0);
    if (Math.abs(pair.a.z - frame.stationA) > 1e-12 || Math.abs(pair.b.z - frame.stationB) > 1e-12)
      throw "Wire swept clearance stations differ from their frame";
    var low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY;
    for (x in [box.minX, box.maxX]) {
      for (y in [box.minY, box.maxY]) {
        for (z in [box.minZ, box.maxZ]) {
          var w = frame.local(p(x, y, z)).z;
          low = Math.min(low, w);
          high = Math.max(high, w);
        }
      }
    }
    var s0 = (low - radius - tolerance - frame.stationA) / (frame.stationB - frame.stationA);
    var s1 = (high + radius + tolerance - frame.stationA) / (frame.stationB - frame.stationA);
    var amplification = Math.max(Math.abs(1 - s0) + Math.abs(s0), Math.abs(1 - s1) + Math.abs(s1)), count = 1.0;
    var curved = false;
    for (side in [sides.a, sides.b]) {
      if (side is Arc(_, r, _, sweep)) {
        curved = true;
        var step = Math.min(Math.PI / 2, 4 * Math.asin(Math.sqrt(Math.min(1.0, tolerance / (2 * r * amplification)))));
        count = Math.max(count, Math.ceil(Math.abs(sweep) / step));
      }
    }
    if (!Math.isFinite(count) || count > maxPatches) throw "Wire swept clearance patch budget exhausted";
    var previous = at(0), patches = count.toInt();
    for (i in 1...patches + 1) {
      var next = at(i / patches);
      var points = [
        frame.point(mix(previous.a, previous.b, s0)),
        frame.point(mix(previous.a, previous.b, s1)),
        frame.point(mix(next.a, next.b, s0)),
        frame.point(mix(next.a, next.b, s1))
      ];
      for (point in points) {
        for (value in [point.x, point.y, point.z]) {
          if (!Math.isFinite(value)) throw "Wire swept clearance arithmetic overflow";
        }
      }
      if (!hullClear(points, box, radius + (curved ? tolerance : 0))) return false;
      previous = next;
    }
    return true;
  }

  public static function hullClear(points:Array<Vec3>, box:Fixture, margin:Float):Bool {
    if (points.length != 4 || !Math.isFinite(margin) || margin < 0)
      throw "Wire hull clearance needs four finite points, a box and nonnegative margin";
    for (point in points) {
      if (!Math.isFinite(point.x) || !Math.isFinite(point.y) || !Math.isFinite(point.z))
        throw "Wire hull clearance needs finite points";
    }
    var axes = [p(1, 0, 0), p(0, 1, 0), p(0, 0, 1)], candidates = axes.copy();
    for (i in 0...4) {
      for (j in i + 1...4) {
        var edge = sub(points[j], points[i]);
        for (axis in axes) candidates.push(cross(edge, axis));
        for (k in j + 1...4) candidates.push(cross(edge, sub(points[k], points[i])));
      }
    }
    var center = p(box.minX / 2 + box.maxX / 2, box.minY / 2 + box.maxY / 2, box.minZ / 2 + box.maxZ / 2);
    var half = p(box.maxX / 2 - box.minX / 2, box.maxY / 2 - box.minY / 2, box.maxZ / 2 - box.minZ / 2);
    for (axis in candidates) {
      var norm = Math.sqrt(dot(axis, axis));
      if (!Math.isFinite(norm)) throw "Wire swept clearance arithmetic overflow";
      if (norm <= 1e-15) continue;
      var low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY;
      for (point in points) {
        var value = dot(point, axis);
        if (!Math.isFinite(value)) throw "Wire swept clearance arithmetic overflow";
        low = Math.min(low, value);
        high = Math.max(high, value);
      }
      var middle = dot(center, axis);
      var reach = half.x * Math.abs(axis.x) + half.y * Math.abs(axis.y) + half.z * Math.abs(axis.z) + margin * norm;
      if (!Math.isFinite(middle) || !Math.isFinite(reach)) throw "Wire swept clearance arithmetic overflow";
      if (low > middle + reach + 1e-12 * norm || high < middle - reach - 1e-12 * norm) return true;
    }
    return false;
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);

  static function sub(a:Vec3, b:Vec3):Vec3 return p(a.x - b.x, a.y - b.y, a.z - b.z);

  static function mix(a:Vec3, b:Vec3, t:Float):Vec3 return p(a.x + (b.x - a.x) * t,
    a.y + (b.y - a.y) * t,
    a.z + (b.z - a.z) * t);

  static function dot(a:Vec3, b:Vec3):Float return a.x * b.x + a.y * b.y + a.z * b.z;

  static function cross(a:Vec3, b:Vec3):Vec3 return p(a.y * b.z - a.z * b.y,
    a.z * b.x - a.x * b.z,
    a.x * b.y - a.y * b.x);
}
