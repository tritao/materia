package materia.machine.component;

struct CollisionBore implements Hashable {

  public function new(public final x:Float, public final y:Float, public final radius:Float) {}
}

private typedef Point2 = {
  x:Float,
  y:Float
};

/**
 * Conservative convex solids for drilled stock. Units follow the component's CAD frame.
 * Bores use inscribed polygons; outer cylinders use circumscribed polygons. Thus the
 * approximation encloses the material, and its radial excess is bounded by `error`.
 * This preserves small holes deterministically without voxel decomposition or inflation.
 */
class DrilledCollision {
  public static function plate(width:Float,
      depth:Float,
      z0:Float,
      z1:Float,
      bores:Array<CollisionBore>,
      error:Float = 0.01):Array<Array<Float>> {
    positive(width);
    positive(depth);
    interval(z0, z1);
    positive(error);
    if (bores == null) throw "Drilled collision needs an explicit bore list";
    for (bore in bores) {
      if (!Math.isFinite(bore.x) || !Math.isFinite(bore.y)) throw "Invalid collision bore centre";
      positive(bore.radius);
    }
    var polygons = boreCells(width, depth, bores);
    for (bore in bores) {
      final n = segments(bore.radius, error);
      final hole = circle(bore.x, bore.y, bore.radius, n);
      final centre:Point2 = {x: bore.x, y: bore.y};
      final next:Array<Array<Point2>> = [];
      for (polygon in polygons) {
        if (!overlaps(polygon, bore)) {
          next.push(polygon);
          continue;
        }
        // Do not fragment a cell which does not intersect the hole itself.
        var inside = polygon;
        for (i in 0...n) {
          inside = clip(inside, hole[i], hole[(i + 1) % n], true);
          if (area(inside) <= 1e-12) break;
        }
        if (area(inside) <= 1e-12) {
          next.push(polygon);
          continue;
        }
        // The angular wedges partition the cell; intersecting
        // each with the outside of its hole edge gives convex pieces whose
        // union removes exactly the same inscribed polygon as before.
        for (i in 0...n) {
          final a = hole[i];
          final b = hole[(i + 1) % n];
          final wedge = clip(clip(clip(polygon, centre, a, true), centre, b, false), a, b, false);
          if (area(wedge) > 1e-12) next.push(wedge);
        }
      }
      polygons = next;
    }
    final result:Array<Array<Float>> = [];
    for (polygon in polygons) {
      // Native convex shapes support at most 64 vertices, including both end faces.
      if (polygon.length <= 32) result.push(extrude(polygon, z0, z1));
      else for (i in 1...polygon.length - 1) result.push(extrude([polygon[0], polygon[i], polygon[i + 1]], z0, z1));
    }
    if (result.length == 0) throw "Bores removed the entire collision plate";
    return result;
  }

  /**
   * Convex nearest-centre cells keep radial cuts away from neighbouring bores.
   * Every bore is subsequently subtracted from every intersecting cell, so this
   * partition does not assume that holes are separate or have equal radii.
   */
  static function boreCells(width:Float, depth:Float, bores:Array<CollisionBore>):Array<Array<Point2>> {
    final stock:Array<Point2> = [
      {x: -width / 2, y: -depth / 2},
      {x: width / 2, y: -depth / 2},
      {x: width / 2, y: depth / 2},
      {x: -width / 2, y: depth / 2}
    ];
    if (bores.length == 0) return [stock];
    final result:Array<Array<Point2>> = [];
    for (i in 0...bores.length) {
      var cell = stock;
      final own = bores[i];
      for (j in 0...bores.length) {
        if (i == j) continue;
        final other = bores[j];
        if (own.x == other.x && own.y == other.y) {
          if (j < i) {
            cell = [];
            break;
          }
          continue;
        }
        var dx = other.x / 2 - own.x / 2;
        var dy = other.y / 2 - own.y / 2;
        final scale = Math.max(Math.abs(dx), Math.abs(dy));
        if (!(scale > 0)) throw "Collision bore centres are too close to partition";
        dx /= scale;
        dy /= scale;
        final mx = own.x / 2 + other.x / 2;
        final my = own.y / 2 + other.y / 2;
        final clipped:Array<Point2> = [];
        if (cell.length == 0) break;
        var p = cell[cell.length - 1];
        var pd = dx * (mx - p.x) + dy * (my - p.y);
        for (q in cell) {
          final qd = dx * (mx - q.x) + dy * (my - q.y);
          if ((pd >= 0) != (qd >= 0)) {
            final t = pd / (pd - qd);
            pushDistinct(clipped, {x: p.x + t * (q.x - p.x), y: p.y + t * (q.y - p.y)});
          }
          if (qd >= 0) pushDistinct(clipped, q);
          p = q;
          pd = qd;
        }
        if (clipped.length > 1 && same(clipped[0], clipped[clipped.length - 1])) clipped.pop();
        cell = clipped;
      }
      if (area(cell) > 1e-12) result.push(cell);
    }
    return result;
  }

  public static function tube(outer:Float,
      inner:Float,
      z0:Float,
      z1:Float,
      error:Float = 0.01):Array<Array<Float>> {
    positive(outer);
    positive(inner);
    positive(error);
    interval(z0, z1);
    if (inner >= outer) throw "Collision tube needs positive wall thickness";
    final n = segments(outer, error);
    final radius = outer / Math.cos(Math.PI / n);
    final outside = circle(0, 0, radius, n);
    final inside = circle(0, 0, inner, n);
    return [for (i in 0...n) extrude([inside[i], outside[i], outside[(i + 1) % n], inside[(i + 1) % n]], z0, z1)];
  }

  static function segments(radius:Float, error:Float):Int {
    // Bound both the inscribed hole's deficit and a circumscribed cylinder's excess.
    final raw = Math.PI / Math.acos(radius / (radius + error));
    if (!Math.isFinite(raw) || raw > 4096) throw "Collision radial error requires more than 4096 segments";
    var n = Math.ceil(raw);
    if (n < 8) n = 8;
    if (n > 4096) throw "Collision radial error requires more than 4096 segments";
    return Math.ceil(n / 4.0) * 4;
  }

  static function circle(x:Float, y:Float, radius:Float, n:Int):Array<Point2> return [for (i in 0...n) {
    x: x + radius * Math.cos(2 * Math.PI * i / n),
    y: y + radius * Math.sin(2 * Math.PI * i / n)
  }];

  static function extrude(polygon:Array<Point2>, z0:Float, z1:Float):Array<Float> {
    final result:Array<Float> = [];
    for (z in [z0, z1]) {
      for (p in polygon) {
        result.push(p.x);
        result.push(p.y);
        result.push(z);
      }
    }
    return result;
  }

  static function clip(polygon:Array<Point2>, a:Point2, b:Point2, left:Bool):Array<Point2> {
    final result:Array<Point2> = [];
    if (polygon.length == 0) return result;
    var p = polygon[polygon.length - 1];
    var pd = cross(a, b, p) * (left ? 1 : -1);
    for (q in polygon) {
      final qd = cross(a, b, q) * (left ? 1 : -1);
      if ((pd >= 0) != (qd >= 0)) {
        final t = pd / (pd - qd);
        pushDistinct(result, {x: p.x + t * (q.x - p.x), y: p.y + t * (q.y - p.y)});
      }
      if (qd >= 0) pushDistinct(result, q);
      p = q;
      pd = qd;
    }
    if (result.length > 1 && same(result[0], result[result.length - 1])) result.pop();
    return result;
  }

  static function pushDistinct(points:Array<Point2>, p:Point2):Void {
    if (points.length == 0 || !same(points[points.length - 1], p)) points.push(p);
  }

  static function same(a:Point2, b:Point2):Bool return Math.abs(a.x - b.x) < 1e-10 && Math.abs(a.y - b.y) < 1e-10;
  static function cross(a:Point2, b:Point2,
      p:Point2):Float return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);

  static function area(polygon:Array<Point2>):Float {
    var sum = 0.0;
    for (i in 0...polygon.length) {
      final p = polygon[i];
      final q = polygon[(i + 1) % polygon.length];
      sum += p.x * q.y - p.y * q.x;
    }
    return Math.abs(sum) / 2;
  }

  static function overlaps(points:Array<Point2>, bore:CollisionBore):Bool {
    var xmin = Math.POSITIVE_INFINITY;
    var ymin = xmin;
    var xmax = Math.NEGATIVE_INFINITY;
    var ymax = xmax;
    for (p in points) {
      xmin = Math.min(xmin, p.x);
      xmax = Math.max(xmax, p.x);
      ymin = Math.min(ymin, p.y);
      ymax = Math.max(ymax, p.y);
    }
    return xmin < bore.x + bore.radius && xmax > bore.x - bore.radius
      && ymin < bore.y + bore.radius && ymax > bore.y - bore.radius;
  }

  static function positive(value:Float):Void {
    if (!Math.isFinite(value) || value <= 0) throw "Collision dimensions must be finite and positive";
  }

  static function interval(z0:Float, z1:Float):Void {
    if (!Math.isFinite(z0) || !Math.isFinite(z1)
      || z0 >= z1) {
      throw "Collision extrusion needs increasing finite heights";
    }
  }
}
