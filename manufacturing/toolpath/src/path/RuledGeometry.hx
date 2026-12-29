package materia.toolpath.path;

import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;

typedef StationPoints = {
  final a:Vec3;
  final b:Vec3;
}

/**
  Exact queries in the wire frame's local coordinates. A side is a planar
  Line or Arc. A stationary Line permits a pivot; both sides cannot stop.
 **/
class RuledGeometry {
  public static function sides(geometry:PathGeometry):{a:PathGeometry, b:PathGeometry} return switch geometry {
    case Ruled(a, b):
      {a: a, b: b};
    case _:
      throw "Expected paired wire station geometry";
  };

  public static function sideLength(side:PathGeometry):Float {
    final length = switch side {
      case Line(a, b):
        finite(a);
        finite(b);
        if (Math.abs(a.z - b.z) > 1e-12) throw "Wire side must lie on one local station plane";
        a.distanceTo(b);
      case Arc(center, radius, start, sweep):
        finite(center);
        if (!Math.isFinite(radius) || radius <= 0 || !Math.isFinite(start) || !Math.isFinite(sweep) || sweep == 0)
          throw "Wire side needs a finite positive radius and nonzero sweep";
        if (!Math.isFinite(start + sweep) || !Math.isFinite(center.x + radius) || !Math.isFinite(center.x - radius)
          || !Math.isFinite(center.y + radius) || !Math.isFinite(center.y - radius)) {
          throw "Wire arc coordinates and angles must remain finite";
        }
        radius * Math.abs(sweep);
      case _:
        throw "Wire sides must be local XY lines or arcs, without nested ruled paths";
    };
    if (!Math.isFinite(length)) throw "Wire side length must be finite";
    return length;
  }

  public static function length(geometry:PathGeometry):Float {
    final pair = sides(geometry);
    final length = Math.max(sideLength(pair.a), sideLength(pair.b));
    if (!(length > 0)) throw "A ruled move needs motion on at least one station";
    return length;
  }

  public static function pointsAt(geometry:PathGeometry, distance:Float):StationPoints {
    final pair = sides(geometry);
    final total = checkedDistance(geometry, distance);
    final fraction = distance / total;
    return {
      a: GeometryTools.pointAt(pair.a, sideLength(pair.a) * fraction),
      b: GeometryTools.pointAt(pair.b, sideLength(pair.b) * fraction)
    };
  }

  /** dA/ds and dB/ds, where s measures distance on the longer station curve. */
  public static function ratesAt(geometry:PathGeometry, distance:Float):StationPoints {
    final pair = sides(geometry);
    final total = checkedDistance(geometry, distance);
    return {
      a: derivative(pair.a, distance / total, total, false),
      b: derivative(pair.b, distance / total, total, false)
    };
  }

  public static function curvatureAt(geometry:PathGeometry, distance:Float):StationPoints {
    final pair = sides(geometry);
    final total = checkedDistance(geometry, distance);
    return {
      a: derivative(pair.a, distance / total, total, true),
      b: derivative(pair.b, distance / total, total, true)
    };
  }

  /** Speed normal to the wire at each face, for a common path speed in m/s. */
  public static function normalSpeeds(geometry:PathGeometry, distance:Float, speed:Float):{a:Float, b:Float} {
    if (!Math.isFinite(speed) || speed < 0) throw "Wire path speed must be finite and nonnegative";
    final points = pointsAt(geometry, distance), rates = ratesAt(geometry, distance);
    final x = points.b.x - points.a.x, y = points.b.y - points.a.y, z = points.b.z - points.a.z;
    final squared = x * x + y * y + z * z;
    if (!(squared > 0) || !Math.isFinite(squared)) throw "Wire station points must be distinct and finite";
    function normal(rate:Vec3):Float {
      // The cross product preserves a small cutting component when the
      // velocity is nearly parallel to the wire. Subtracting squared
      // along-wire speed loses that component through cancellation.
      final cx = rate.y * z - rate.z * y;
      final cy = rate.z * x - rate.x * z;
      final cz = rate.x * y - rate.y * x;
      return speed * Math.sqrt(cx * cx + cy * cy + cz * cz) / Math.sqrt(squared);
    }
    return {a: normal(rates.a), b: normal(rates.b)};
  }

  static function derivative(side:PathGeometry, fraction:Float, total:Float, second:Bool):Vec3 return switch side {
    case Line(a, b):
      second ? Vec3(0, 0, 0) : Vec3((b.x - a.x) / total, (b.y - a.y) / total, 0);
    case Arc(_, radius, start, sweep):
      final angle = start + sweep * fraction;
      final rate = sweep / total;
      second ? Vec3(-radius * Math.cos(angle) * rate * rate,
        -radius * Math.sin(angle) * rate * rate,
        0) : Vec3(-radius * Math.sin(angle) * rate, radius * Math.cos(angle) * rate, 0);
    case _:
      throw "Wire derivative needs a line or arc";
  };

  static function checkedDistance(geometry:PathGeometry, distance:Float):Float {
    final total = length(geometry);
    if (!Math.isFinite(distance) || distance < 0 || distance > total) throw "Wire path distance is outside its span";
    return total;
  }

  static function finite(point:Vec3):Void {
    if (!Math.isFinite(point.x) || !Math.isFinite(point.y) || !Math.isFinite(point.z))
      throw "Wire geometry needs finite station points";
  }
}
