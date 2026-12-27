package sensorkit;

import sensorkit.LaserProfile.LaserPoint;
import std.bytes.Bytes;

/** Intersects the calibrated laser sheet with the measured depth surface. */
class DepthLaserProfiler {
  /** Bound the amplification of local surface-normal error at the stripe. */
  public static inline final MAX_NORMAL_AMPLIFICATION:Float = 5;
  /** A local tangent needs smooth direction evidence from three pixels. */
  public static inline final MAX_PATCH_TURN_RADIANS:Float = 0.08726646259971647;
  static final MIN_PATCH_DIRECTION_DOT_SQUARED = Math.cos(MAX_PATCH_TURN_RADIANS) * Math.cos(MAX_PATCH_TURN_RADIANS);

  public final calibration:LaserCalibration;

  public function new(calibration:LaserCalibration) {
    this.calibration = calibration;
  }

  /** Reads normalized GPU R32F depth. Background and invalid pixels provide no points. */
  public function observe(depth:Bytes, frame:String, sequence:Int, captureTime:Float, deliveryTime:Float,
      clock:String):LaserProfile {
    var c = calibration;
    if (depth.length != c.width * c.height * 4) throw "Laser depth dimensions differ from calibration";
    var vertices:Array<Null<LaserPoint>> = [];
    var tangent = Math.tan(c.fovY / 2), aspect = c.width / c.height;
    for (row in 0...c.height) {
      for (column in 0...c.width) {
        var value = depth.getFloat((row * c.width + column) * 4);
        if (!Math.isFinite(value) || value < 0 || value >= 1) {
          vertices.push(null);
          continue;
        }
        var x = 2 * c.nearMeters * c.farMeters
          / (c.farMeters + c.nearMeters - (2 * value - 1) * (c.farMeters - c.nearMeters));
        // Screen right is -Y; image rows increase downwards, opposite camera +Z.
        vertices.push(new LaserPoint(x, -(2 * (column + 0.5) / c.width - 1) * tangent * aspect * x,
          (1 - 2 * (row + 0.5) / c.height) * tangent * x));
      }
    }
    var points:Array<LaserPoint> = [];
    for (row in 0...c.height) {
      for (column in 0...c.width) {
        var point = surfacePoint(vertices, row, column, tangent, aspect);
        if (point != null) points.push(point);
      }
    }
    points.sort((a, b) -> {
      var aa = LaserCalibration.dot(a, c.axis), bb = LaserCalibration.dot(b, c.axis);
      return aa < bb ? -1 : aa > bb ? 1 : 0;
    });
    var distinct:Array<LaserPoint> = [];
    for (point in points) {
      var previous = distinct.length == 0 ? null : distinct[distinct.length - 1];
      if (previous == null || squaredDistance(previous, point) > 1e-16) distinct.push(point);
    }
    return new LaserProfile(frame, sequence, captureTime, deliveryTime, clock, distinct);
  }

  /** Reconstruct each pixel's own surface patch. Nearest one-sided tangents
   * avoid joining unrelated surfaces across a depth edge. The sheet crossing
   * must project inside that pixel's footprint, including silhouette pixels. */
  function surfacePoint(vertices:Array<Null<LaserPoint>>, row:Int, column:Int, tangent:Float,
      aspect:Float):Null<LaserPoint> {
    var c = calibration, index = row * c.width + column, p = vertices[index];
    if (p == null) return null;
    var h = nearest(p, column > 1 ? supported(p, vertices[index - 1], vertices[index - 2]) : null,
      column + 2 < c.width ? supported(p, vertices[index + 1], vertices[index + 2]) : null);
    var v = nearest(p, row > 1 ? supported(p, vertices[index - c.width], vertices[index - 2 * c.width]) : null,
      row + 2 < c.height ? supported(p, vertices[index + c.width], vertices[index + 2 * c.width]) : null);
    if (h == null || v == null) return null;
    var hx = h.x - p.x, hy = h.y - p.y, hz = h.z - p.z;
    var vx = v.x - p.x, vy = v.y - p.y, vz = v.z - p.z;
    var sx = hy * vz - hz * vy, sy = hz * vx - hx * vz, sz = hx * vy - hy * vx;
    var length = Math.sqrt(sx * sx + sy * sy + sz * sz);
    if (length < 1e-12) return null;
    sx /= length;
    sy /= length;
    sz /= length;
    var normal = c.normal, along = normal.x * sx + normal.y * sy + normal.z * sz;
    var gx = normal.x - along * sx, gy = normal.y - along * sy, gz = normal.z - along * sz;
    var denominator = gx * gx + gy * gy + gz * gz;
    // Nearly coplanar illumination cannot define a well-conditioned stripe.
    if (denominator < 1 / (MAX_NORMAL_AMPLIFICATION * MAX_NORMAL_AMPLIFICATION)) return null;
    var distance = (LaserCalibration.dot(normal, p) - c.offsetMeters) / denominator;
    var x = p.x - distance * gx, y = p.y - distance * gy, z = p.z - distance * gz;
    if (x < c.nearMeters || x > c.farMeters) return null;
    var projectedColumn = (1 - y / (tangent * aspect * x)) * c.width / 2 - 0.5;
    var projectedRow = (1 - z / (tangent * x)) * c.height / 2 - 0.5;
    if (Math.abs(projectedColumn - column) > 0.5 + 1e-8 || Math.abs(projectedRow - row) > 0.5 + 1e-8) return null;
    return new LaserPoint(x, y, z);
  }

  /** A nearby pixel on another surface cannot establish a derivative. Require
   * a second adjacent step with consistent direction before using the first. */
  function supported(p:LaserPoint, first:Null<LaserPoint>, second:Null<LaserPoint>):Null<LaserPoint> {
    if (first == null || second == null) return null;
    var maximum = calibration.maxSurfaceStepMeters * calibration.maxSurfaceStepMeters;
    var a = squaredDistance(p, first), b = squaredDistance(first, second);
    if (a < 1e-24 || b < 1e-24 || a > maximum || b > maximum) return null;
    var ax = first.x - p.x, ay = first.y - p.y, az = first.z - p.z;
    var bx = second.x - first.x, by = second.y - first.y, bz = second.z - first.z;
    var dot = ax * bx + ay * by + az * bz;
    if (dot <= 0 || dot * dot < MIN_PATCH_DIRECTION_DOT_SQUARED * a * b) return null;
    return first;
  }

  function nearest(p:LaserPoint, a:Null<LaserPoint>, b:Null<LaserPoint>):Null<LaserPoint> {
    var maximum = calibration.maxSurfaceStepMeters * calibration.maxSurfaceStepMeters;
    var da = a == null ? Math.POSITIVE_INFINITY : squaredDistance(p, a);
    var db = b == null ? Math.POSITIVE_INFINITY : squaredDistance(p, b);
    if (Math.min(da, db) > maximum) return null;
    return da <= db ? a : b;
  }

  static function squaredDistance(a:LaserPoint, b:LaserPoint):Float {
    var x = a.x - b.x, y = a.y - b.y, z = a.z - b.z;
    return x * x + y * y + z * z;
  }
}
