package materia.sensor.laser;

import materia.sensor.laser.LaserProfile.LaserPoint;
import std.bytes.Bytes;

/** Intersects the calibrated laser sheet with the measured depth surface. */
class DepthLaserProfiler {
  /** Bound the amplification of local surface-normal error at the stripe. */
  public static inline final MAX_NORMAL_AMPLIFICATION:Float = 5;
  /** A local tangent needs smooth direction evidence from three pixels. */
  public static inline final MAX_PATCH_TURN_RADIANS:Float = 0.08726646259971647;
  static final MIN_PATCH_DIRECTION_DOT_SQUARED = Math.cos(MAX_PATCH_TURN_RADIANS) * Math.cos(MAX_PATCH_TURN_RADIANS);

  public function new(public final calibration:LaserCalibration) {}

  /** Reads normalized GPU R32F depth. Background and invalid pixels provide no points. */
  public function observe(depth:Bytes, frame:String, sequence:Int, captureTime:Float, deliveryTime:Float,
      clock:String):LaserProfile {
    final c = calibration;
    if (depth.length != c.width * c.height * 4) throw "Laser depth dimensions differ from calibration";
    final vertices:Array<Null<LaserPoint>> = [];
    final tangent = Math.tan(c.fovY / 2);
    final aspect = c.width / c.height;
    for (row in 0...c.height) {
      for (column in 0...c.width) {
        final value = depth.getFloat((row * c.width + column) * 4);
        if (!Math.isFinite(value) || value < 0 || value >= 1) {
          vertices.push(null);
          continue;
        }
        final x = 2 * c.nearMeters * c.farMeters
          / (c.farMeters + c.nearMeters - (2 * value - 1) * (c.farMeters - c.nearMeters));
        // Screen right is -Y; image rows increase downwards, opposite camera +Z.
        vertices.push(LaserPoint(x, -(2 * (column + 0.5) / c.width - 1) * tangent * aspect * x,
          (1 - 2 * (row + 0.5) / c.height) * tangent * x));
      }
    }
    final points:Array<LaserPoint> = [];
    for (row in 0...c.height) {
      for (column in 0...c.width) {
        final point = surfacePoint(vertices, row, column, tangent, aspect);
        if (point != null) points.push(point);
      }
    }
    points.sort((a, b) -> {
      final aa = LaserCalibration.dot(a, c.axis), bb = LaserCalibration.dot(b, c.axis);
      return if (aa < bb) -1 else if (aa > bb) 1 else 0;
    });
    final distinct:Array<LaserPoint> = [];
    for (point in points) {
      final previous = distinct.length == 0 ? null : distinct[distinct.length - 1];
      if (previous == null || squaredDistance(previous, point) > 1e-16) distinct.push(point);
    }
    return LaserProfile(frame, sequence, captureTime, deliveryTime, clock, distinct);
  }

  /** Reconstruct each pixel's own surface patch. Nearest one-sided tangents
   * avoid joining unrelated surfaces across a depth edge. The sheet crossing
   * must project inside that pixel's footprint, including silhouette pixels. */
  function surfacePoint(vertices:Array<Null<LaserPoint>>, row:Int, column:Int, tangent:Float,
      aspect:Float):Null<LaserPoint> {
    final c = calibration;
    final index = row * c.width + column;
    final p = vertices[index];
    if (p == null) return null;
    final h = nearest(p, column > 1 ? supported(p, vertices[index - 1], vertices[index - 2]) : null,
      column + 2 < c.width ? supported(p, vertices[index + 1], vertices[index + 2]) : null);
    final v = nearest(p, row > 1 ? supported(p, vertices[index - c.width], vertices[index - 2 * c.width]) : null,
      row + 2 < c.height ? supported(p, vertices[index + c.width], vertices[index + 2 * c.width]) : null);
    if (h == null || v == null) return null;
    final hx = h.x - p.x;
    final hy = h.y - p.y;
    final hz = h.z - p.z;
    final vx = v.x - p.x;
    final vy = v.y - p.y;
    final vz = v.z - p.z;
    var sx = hy * vz - hz * vy;
    var sy = hz * vx - hx * vz;
    var sz = hx * vy - hy * vx;
    final length = Math.sqrt(sx * sx + sy * sy + sz * sz);
    if (length < 1e-12) return null;
    sx /= length;
    sy /= length;
    sz /= length;
    final normal = c.normal;
    final along = normal.x * sx + normal.y * sy + normal.z * sz;
    final gx = normal.x - along * sx;
    final gy = normal.y - along * sy;
    final gz = normal.z - along * sz;
    final denominator = gx * gx + gy * gy + gz * gz;
    // Nearly coplanar illumination cannot define a well-conditioned stripe.
    if (denominator < 1 / (MAX_NORMAL_AMPLIFICATION * MAX_NORMAL_AMPLIFICATION)) return null;
    final distance = (LaserCalibration.dot(normal, p) - c.offsetMeters) / denominator;
    final x = p.x - distance * gx;
    final y = p.y - distance * gy;
    final z = p.z - distance * gz;
    if (x < c.nearMeters || x > c.farMeters) return null;
    final projectedColumn = (1 - y / (tangent * aspect * x)) * c.width / 2 - 0.5;
    final projectedRow = (1 - z / (tangent * x)) * c.height / 2 - 0.5;
    if (Math.abs(projectedColumn - column) > 0.5 + 1e-8 || Math.abs(projectedRow - row) > 0.5 + 1e-8) return null;
    return LaserPoint(x, y, z);
  }

  /** A nearby pixel on another surface cannot establish a derivative. Require
   * a second adjacent step with consistent direction before using the first. */
  function supported(p:LaserPoint, first:Null<LaserPoint>, second:Null<LaserPoint>):Null<LaserPoint> {
    if (first == null || second == null) return null;
    final maximum = calibration.maxSurfaceStepMeters * calibration.maxSurfaceStepMeters;
    final a = squaredDistance(p, first);
    final b = squaredDistance(first, second);
    if (a < 1e-24 || b < 1e-24 || a > maximum || b > maximum) return null;
    final ax = first.x - p.x;
    final ay = first.y - p.y;
    final az = first.z - p.z;
    final bx = second.x - first.x;
    final by = second.y - first.y;
    final bz = second.z - first.z;
    final dot = ax * bx + ay * by + az * bz;
    if (dot <= 0 || dot * dot < MIN_PATCH_DIRECTION_DOT_SQUARED * a * b) return null;
    return first;
  }

  function nearest(p:LaserPoint, a:Null<LaserPoint>, b:Null<LaserPoint>):Null<LaserPoint> {
    final maximum = calibration.maxSurfaceStepMeters * calibration.maxSurfaceStepMeters;
    final da = a == null ? Math.POSITIVE_INFINITY : squaredDistance(p, a);
    final db = b == null ? Math.POSITIVE_INFINITY : squaredDistance(p, b);
    if (Math.min(da, db) > maximum) return null;
    return da <= db ? a : b;
  }

  static function squaredDistance(a:LaserPoint, b:LaserPoint):Float {
    final x = a.x - b.x;
    final y = a.y - b.y;
    final z = a.z - b.z;
    return x * x + y * y + z * z;
  }
}
