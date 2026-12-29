package materia.collision;

import materia.spatial.Transform3;

/** Axis-aligned bounds after a shape pose, with a conservative radius about its origin. */
class CollisionBounds {
  public final centre:{x:Float, y:Float, z:Float};
  public final halfExtents:{x:Float, y:Float, z:Float};

  function new(lo:Array<Float>, hi:Array<Float>, public final radius:Float) {
    centre = {x: (lo[0] + hi[0]) / 2, y: (lo[1] + hi[1]) / 2, z: (lo[2] + hi[2]) / 2};
    halfExtents = {x: (hi[0] - lo[0]) / 2, y: (hi[1] - lo[1]) / 2, z: (hi[2] - lo[2]) / 2};
  }

  /** Eight conservative corners, using the same bounds as placement and motion queries. */
  public function corners():Array<Float> {
    final c = centre;
    final h = halfExtents;
    return [for (i in 0...8) for (a in 0...3)(if (a
      == 0) c.x else if (a == 1) c.y else c.z)
      + (if ((i & (1 << a)) == 0) -1 else 1) * (if (a == 0) h.x else if (a == 1) h.y else h.z)];
  }

  /** How far a shape reaches from its own origin; infinite for height fields and half-spaces. */
  public static function reach(geometry:CollisionGeometry):Float {
    return switch geometry {
      case Box(x, y, z):
        Math.sqrt(x * x + y * y + z * z);
      case Sphere(r):
        r;
      case Capsule(r, h):
        r + h;
      case Cylinder(r, h):
        Math.sqrt(r * r + h * h);
      case Convex(points) | Mesh(points, _):
        var far = 0.0;
        for (i in 0...(points.length / 3).toInt()) {
          final x = points[3 * i];
          final y = points[3 * i + 1];
          final z = points[3 * i + 2];
          far = Math.max(far, Math.sqrt(x * x + y * y + z * z));
        }
        far;
      case HalfSpace(_, _, _, _) | HeightField(_, _, _, _, _):
        Math.POSITIVE_INFINITY;
    }
  }

  public static function of(geometry:CollisionGeometry, pose:Transform3, inflation:Float = 0):CollisionBounds {
    if (geometry == null || !Math.isFinite(inflation)
      || inflation < 0) {
      throw "Collision bounds require geometry, pose and nonnegative inflation";
    }
    for (v in [pose.x, pose.y,
      pose.z, pose.qx, pose.qy, pose.qz, pose.qw]) {
      if (!Math.isFinite(v)) throw "Collision bounds pose must be finite";
    }
    final norm = pose.qx * pose.qx + pose.qy * pose.qy + pose.qz * pose.qz + pose.qw * pose.qw;
    if (Math.abs(norm - 1) > 1e-6) throw "Collision bounds rotation must be unit";
    var lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var hi = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    function point(x:Float, y:Float, z:Float):Void {
      if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) throw "Collision bounds point must be finite";
      final tx = 2 * (pose.qy * z - pose.qz * y);
      final ty = 2 * (pose.qz * x - pose.qx * z);
      final tz = 2 * (pose.qx * y - pose.qy * x);
      final p = [
        pose.x + x + pose.qw * tx + pose.qy * tz - pose.qz * ty,
        pose.y + y + pose.qw * ty + pose.qz * tx - pose.qx * tz,
        pose.z + z + pose.qw * tz + pose.qx * ty - pose.qy * tx
      ];
      for (a in 0...3) {
        lo[a] = Math.min(lo[a], p[a]);
        hi[a] = Math.max(hi[a], p[a]);
      }
    }
    function positive(v:Float):Void if (!Math.isFinite(v)
      || v <= 0) throw "Collision bounds dimensions must be positive";
    var radius = 0.0;
    switch geometry {
      case Box(x, y, z):
        positive(x);
        positive(y);
        positive(z);
        for (sx in [-1, 1]) {
          for (sy in [-1, 1]) {
            for (sz in [-1, 1]) point(sx * x, sy * y, sz * z);
          }
        }
        radius = Math.sqrt(x * x + y * y + z * z);
      case Sphere(r):
        positive(r);
        lo = [pose.x - r, pose.y - r, pose.z - r];
        hi = [pose.x + r, pose.y + r, pose.z + r];
        radius = r;
      case Capsule(r, h), Cylinder(r, h):
        positive(r);
        positive(h);
        final axis = [
          2 * (pose.qx * pose.qz + pose.qw * pose.qy),
          2 * (pose.qy * pose.qz - pose.qw * pose.qx),
          1 - 2 * (pose.qx * pose.qx + pose.qy * pose.qy)
        ];
        final capsule = switch geometry {
          case Capsule(_, _):
            true;
          case _:
            false;
        };
        final c = [pose.x, pose.y, pose.z];
        for (a in 0...3) {
          final extent = h * Math.abs(axis[a]) + r * (capsule ? 1 : Math.sqrt(Math.max(0, 1 - axis[a] * axis[a])));
          lo[a] = c[a] - extent;
          hi[a] = c[a] + extent;
        }
        radius = r + h;
      case Convex(points), Mesh(points, _):
        if (points == null || points.length < 3 || points.length % 3 != 0) throw "Collision bounds need XYZ points";
        for (i in 0...(points.length / 3).toInt()) {
          final x = points[3 * i];
          final y = points[3 * i + 1];
          final z = points[3 * i + 2];
          point(x, y, z);
          radius = Math.max(radius, Math.sqrt(x * x + y * y + z * z));
        }
      case HeightField(x, y, heights, _, min):
        positive(x);
        positive(y);
        if (heights == null || heights.length == 0) throw "Collision bounds need heights";
        var max = min;
        for (h in heights) {
          if (!Math.isFinite(h)) throw "Collision bounds height must be finite";
          max = Math.max(max, h);
        }
        for (sx in [-1, 1]) {
          for (sy in [-1, 1]) {
            for (z in [min, max]) point(sx * x / 2, sy * y / 2, z);
          }
        }
        radius = Math.sqrt(x * x / 4 + y * y / 4 + Math.max(min * min, max * max));
      case HalfSpace(_, _, _, _):
        throw "A half-space has no finite bounds";
    }
    for (a in 0...3) {
      lo[a] -= inflation;
      hi[a] += inflation;
    }
    return CollisionBounds(lo, hi, radius + inflation);
  }
}
