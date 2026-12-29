package materia.process.work;

import materia.spatial.Vec2;

/** Axis-aligned bounding box of a Polygon2, in its own plane. */
struct PolygonBounds {
  public final minX:Float;
  public final minY:Float;
  public final maxX:Float;
  public final maxY:Float;
}

/** Immutable simple polygon in a WorkSurface's own XY plane; vertices counter-clockwise. */
class Polygon2 {
  final points:Array<Vec2>;

  public function new(points:Array<Vec2>) {
    if (points == null || points.length < 3) throw "A polygon requires at least three points";
    this.points = [];
    var twiceArea = 0.0;
    for (index in 0...points.length) {
      final point = points[index];
      final next = points[(index + 1) % points.length];
      if (!point.isFinite() || !next.isFinite()) throw "WorkSurface points must be finite";
      this.points.push(point);
      twiceArea += point.x * next.y - next.x * point.y;
    }
    if (!Math.isFinite(twiceArea) || twiceArea <= 1e-9) throw "Polygon must have positive counter-clockwise area";
  }

  public function vertices():Array<Vec2> return [for (point in points) Vec2(point.x, point.y)];

  public function area():Float {
    var twiceArea = 0.0;
    for (index in 0...points.length) {
      final point = points[index];
      final next = points[(index + 1) % points.length];
      twiceArea += point.x * next.y - next.x * point.y;
    }
    return twiceArea * 0.5;
  }

  public function bounds():PolygonBounds {
    var minX = points[0].x;
    var maxX = points[0].x;
    var minY = points[0].y;
    var maxY = points[0].y;
    for (point in points) {
      if (point.x < minX) minX = point.x;
      if (point.x > maxX) maxX = point.x;
      if (point.y < minY) minY = point.y;
      if (point.y > maxY) maxY = point.y;
    }
    return PolygonBounds(minX, minY, maxX, maxY);
  }

  /** X-intervals (ascending, non-overlapping) where the horizontal line at `y` is inside this polygon. */
  public function scanlineIntervals(y:Float):Array<Array<Float>> {
    final xs:Array<Float> = [];
    for (index in 0...points.length) {
      final a = points[index];
      final b = points[(index + 1) % points.length];
      if ((a.y <= y && b.y > y) || (b.y <= y && a.y > y)) {
        final t = (y - a.y) / (b.y - a.y);
        xs.push(a.x + t * (b.x - a.x));
      }
    }
    xs.sort((left, right) -> std.Comparison.compare(left, right));
    final intervals:Array<Array<Float>> = [];
    var i = 0;
    while (i + 1 < xs.length) {
      intervals.push([xs[i], xs[i + 1]]);
      i += 2;
    }
    return intervals;
  }

  /** Point-in-polygon test (even-odd rule); boundary points are treated as outside. */
  public function contains(point:Vec2):Bool {
    var inside = false;
    for (index in 0...points.length) {
      final a = points[index];
      final b = points[(index + 1) % points.length];
      if ((a.y > point.y) != (b.y > point.y)) {
        final t = (point.y - a.y) / (b.y - a.y);
        final xCross = a.x + t * (b.x - a.x);
        if (point.x < xCross) inside = !inside;
      }
    }
    return inside;
  }

  /** Point-in-polygon with a finite distance tolerance around the boundary. */
  public function containsOrWithin(point:Vec2, tolerance:Float):Bool {
    if (!point.isFinite()) throw "WorkSurface points must be finite";
    if (!Math.isFinite(tolerance)
      || tolerance < 0.0) {
      throw "Polygon containment tolerance must be finite and non-negative";
    }
    if (contains(point)) return true;
    if (tolerance == 0.0) return false;
    final limitSquared = tolerance * tolerance;
    for (index in 0...points.length) {
      final a = points[index];
      final b = points[(index + 1) % points.length];
      if (segmentDistanceSquared(point, a, b) <= limitSquared) return true;
    }
    return false;
  }

  static function segmentDistanceSquared(point:Vec2, a:Vec2, b:Vec2):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final lengthSquared = dx * dx + dy * dy;
    var t = lengthSquared <= 1e-12 ? 0.0 : ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared;
    if (t < 0.0) t = 0.0;
    if (t > 1.0) t = 1.0;
    final x = a.x + t * dx;
    final y = a.y + t * dy;
    final offsetX = point.x - x;
    final offsetY = point.y - y;
    return offsetX * offsetX + offsetY * offsetY;
  }
}
