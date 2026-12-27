package machinekit.pressbrake.planning;

import cadkit.modeling.Vector;
import cadkit.sheetmetal.WallOutline;
import spatialkit.Vec2;

/** Y/Z projection clipped to an open bed interval; sub-resolution bevels close outwards. */
class PressPrismSection {
  public static function of(prism:ConvexPrism, first:Float, last:Float, tolerance:Float = 1e-8):Null<WallOutline> {
    if (!Math.isFinite(first)
      || !Math.isFinite(last) || last <= first) {
      throw "Prism section needs a finite positive bed interval";
    }
    var vertices = prism.vertices(), count = (vertices.length / 2).toInt(), points:Array<Vec2> = [];
    var low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY;
    for (point in vertices) {
      low = Math.min(low, point.x);
      high = Math.max(high, point.x);
    }
    if (Math.min(high, last) - Math.max(low, first) <= tolerance) return null;
    for (point in vertices) {
      if (point.x >= first && point.x <= last) points.push(new Vec2(point.y, point.z));
    }
    for (i in 0...count) {
      crossings(points, vertices[i], vertices[(i + 1) % count], first, last);
      crossings(points, vertices[i + count], vertices[(i + 1) % count + count], first, last);
      crossings(points, vertices[i], vertices[i + count], first, last);
    }
    points.sort(function(a:Vec2,
        b:Vec2):Int return a.x < b.x ? -1 : a.x > b.x ? 1 : a.y < b.y ? -1 : a.y > b.y ? 1 : 0);
    var unique:Array<Vec2> = [];
    for (point in points) {
      if (unique.length == 0
        || point.distanceTo(unique[unique.length - 1]) > 0) {
        unique.push(point);
      }
    }
    if (unique.length < 3) return null;
    var lower:Array<Vec2> = [], upper:Array<Vec2> = [];
    for (point in unique) append(lower, point);
    for (i in 0...unique.length) append(upper, unique[unique.length - 1 - i]);
    lower.pop();
    upper.pop();
    for (point in upper) lower.push(point);
    if (lower.length < 3) return null;
    return outline(lower);
  }

  /**
   * Removing a tiny bevel by dropping a vertex shrinks material. Intersect its
   * neighboring supporting lines instead, retaining a circumscribed corner.
   */
  static function outline(points:Array<Vec2>):WallOutline {
    var hull = points.copy(), scale = 1.0;
    for (p in points) scale = Math.max(scale, Math.max(Math.abs(p.x), Math.abs(p.y)));
    while (true) {
      var short = -1, count = hull.length;
      for (i in 0...count) {
        if (hull[i].distanceTo(hull[(i + 1) % count]) <= 1e-9) {
          short = i;
          break;
        }
      }
      if (short < 0) return WallOutline.polygon(hull);
      if (count <= 3) return bounds(points);
      var next = (short + 1) % count, p = hull[(short + count - 1) % count];
      var a = hull[short], b = hull[next], n = hull[(next + 1) % count];
      var ax = a.x - p.x, ay = a.y - p.y, bx = n.x - b.x, by = n.y - b.y;
      var lengthA = Math.sqrt(ax * ax + ay * ay), lengthB = Math.sqrt(bx * bx + by * by);
      var cross = ax * by - ay * bx;
      if (cross == 0 || lengthA == 0 || lengthB == 0) return bounds(points);
      // A few ulps outwards keep roundoff from clipping an original corner.
      var pad = 1e-14 * scale;
      var px = p.x + pad * ay / lengthA, py = p.y - pad * ax / lengthA;
      var qx = b.x + pad * by / lengthB, qy = b.y - pad * bx / lengthB;
      var t = ((qx - px) * by - (qy - py) * bx) / cross;
      var corner = new Vec2(px + t * ax, py + t * ay);
      if (!Math.isFinite(corner.x) || !Math.isFinite(corner.y)) return bounds(points);
      var reduced = [for (i in 0...count) if (i != next) i == short ? corner : hull[i]];
      var enclosed = points.concat(reduced);
      for (i in 0...reduced.length) {
        var ra = reduced[i], rb = reduced[(i + 1) % reduced.length], length = ra.distanceTo(rb);
        for (point in enclosed) {
          if ((rb.x - ra.x) * (point.y - ra.y) - (rb.y - ra.y) * (point.x - ra.x) < -1e-12 * scale
            * length) {
            return bounds(points);
          }
        }
      }
      hull = reduced;
    }
  }

  /** Ill-conditioned support intersections use a containing box, never an empty section. */
  static function bounds(points:Array<Vec2>):WallOutline {
    var x0 = Math.POSITIVE_INFINITY, y0 = Math.POSITIVE_INFINITY;
    var x1 = Math.NEGATIVE_INFINITY, y1 = Math.NEGATIVE_INFINITY;
    for (p in points) {
      x0 = Math.min(x0, p.x);
      y0 = Math.min(y0, p.y);
      x1 = Math.max(x1, p.x);
      y1 = Math.max(y1, p.y);
    }
    if (x1 - x0 < 2e-6) {
      x0 -= 1e-6;
      x1 += 1e-6;
    }
    if (y1 - y0 < 2e-6) {
      y0 -= 1e-6;
      y1 += 1e-6;
    }
    return WallOutline.polygon([new Vec2(x0, y0), new Vec2(x1, y0), new Vec2(x1, y1), new Vec2(x0, y1)]);
  }

  static function append(hull:Array<Vec2>, point:Vec2):Void {
    while (hull.length >= 2) {
      var a = hull[hull.length - 2], b = hull[hull.length - 1];
      if ((b.x - a.x) * (point.y - b.y) - (b.y - a.y) * (point.x - b.x) > 0) break;
      hull.pop();
    }
    hull.push(point);
  }

  static function crossings(points:Array<Vec2>, a:Vector, b:Vector, first:Float, last:Float):Void {
    if (a.x == b.x) return;
    for (x in [first, last]) {
      var fraction = (x - a.x) / (b.x - a.x);
      if (fraction >= 0 && fraction <= 1) {
        points.push(new Vec2(a.y + fraction * (b.y - a.y),
          a.z + fraction * (b.z - a.z)));
      }
    }
  }
}
