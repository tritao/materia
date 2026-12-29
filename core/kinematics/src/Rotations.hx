package materia.kinematics;

/** Rotation helpers on raw quaternion components (x, y, z, w), writing into caller arrays. */
class Rotations {
  /**
   * Rotation vector (axis × angle, angle in [0, π]) of the normalized product
   * `a · b` (or `a · b*` when `conjugateB` is true), reading quaternions `(x, y, z, w)`
   * at `a[ai..ai+3]` and `b[bi..bi+3]` into `out[oi..oi+2]`. Below a half-angle sine of
   * 1e-9 it is zero. This is the orientation error RobotKit's DLS IK has always used,
   * with `a` the target and `b` the current orientation (`conjugateB = true`).
   */
  public static function logOfProduct(a:Array<Float>,
      ai:Int,
      b:Array<Float>,
      bi:Int,
      out:Array<Float>,
      oi:Int,
      conjugateB:Bool = false):Void {
    final ax = a[ai];
    final ay = a[ai + 1];
    final az = a[ai + 2];
    final aw = a[ai + 3];
    final sign = conjugateB ? -1.0 : 1.0;
    final bx = sign * b[bi];
    final by = sign * b[bi + 1];
    final bz = sign * b[bi + 2];
    final bw = b[bi + 3];
    var x = aw * bx + ax * bw + ay * bz - az * by;
    var y = aw * by - ax * bz + ay * bw + az * bx;
    var z = aw * bz + ax * by - ay * bx + az * bw;
    var w = aw * bw - ax * bx - ay * by - az * bz;
    final norm = Math.sqrt(x * x + y * y + z * z + w * w);
    x /= norm;
    y /= norm;
    z /= norm;
    w /= norm;
    if (w < 0.0) {
      x = -x;
      y = -y;
      z = -z;
      w = -w;
    }
    final sinHalf = Math.sqrt(x * x + y * y + z * z);
    if (sinHalf < 1e-9) {
      out[oi] = 0.0;
      out[oi + 1] = 0.0;
      out[oi + 2] = 0.0;
      return;
    }
    final angle = 2.0 * Math.atan2(sinHalf, w);
    out[oi] = x / sinHalf * angle;
    out[oi + 1] = y / sinHalf * angle;
    out[oi + 2] = z / sinHalf * angle;
  }

  /**
   * Rotation vector of `first⁻¹ · second` in `first`'s frame (flat poses at
   * `fi`/`si`), into `out[oi..oi+2]`: the shortest rotation taking `first`
   * to `second`. Matches CadKit's closure residual.
   */
  public static function relativeRotationVector(first:Array<Float>,
      fi:Int,
      second:Array<Float>,
      si:Int,
      out:Array<Float>,
      oi:Int):Void {
    final ax = first[fi + 3];
    final ay = first[fi + 4];
    final az = first[fi + 5];
    final aw = first[fi + 6];
    final bx = second[si + 3];
    final by = second[si + 4];
    final bz = second[si + 5];
    final bw = second[si + 6];
    var x = aw * bx - ax * bw - ay * bz + az * by;
    var y = aw * by + ax * bz - ay * bw - az * bx;
    var z = aw * bz - ax * by + ay * bx - az * bw;
    var w = aw * bw + ax * bx + ay * by + az * bz;
    if (w < 0) {
      x = -x;
      y = -y;
      z = -z;
      w = -w;
    }
    final sine = Math.sqrt(x * x + y * y + z * z);
    if (sine < 1e-12) {
      out[oi] = 2 * x;
      out[oi + 1] = 2 * y;
      out[oi + 2] = 2 * z;
      return;
    }
    final angle = 2 * Math.atan2(sine, w);
    final scale = angle / sine;
    out[oi] = x * scale;
    out[oi + 1] = y * scale;
    out[oi + 2] = z * scale;
  }

  /**
   * Two unit vectors perpendicular to the unit `axis` and to each other,
   * into `out[oi..oi+5]` (u then v): `u = axis × r / |axis × r|`,
   * `v = axis × u / |axis × u|`, with `r` the X axis unless `axis` is close
   * to it (then Y).
   */
  public static function perpendicularBasis(x:Float, y:Float, z:Float, out:Array<Float>, oi:Int):Void {
    var rx = 1.0;
    var ry = 0.0;
    final rz = 0.0;
    if (!(Math.abs(x) < 0.8)) {
      rx = 0.0;
      ry = 1.0;
    }
    var ux = y * rz - z * ry;
    var uy = z * rx - x * rz;
    var uz = x * ry - y * rx;
    var length = Math.sqrt(ux * ux + uy * uy + uz * uz);
    if (length < 1e-12) throw "Degenerate axis";
    ux /= length;
    uy /= length;
    uz /= length;
    final vx = y * uz - z * uy;
    final vy = z * ux - x * uz;
    final vz = x * uy - y * ux;
    length = Math.sqrt(vx * vx + vy * vy + vz * vz);
    if (length < 1e-12) throw "Degenerate axis";
    out[oi] = ux;
    out[oi + 1] = uy;
    out[oi + 2] = uz;
    out[oi + 3] = vx / length;
    out[oi + 4] = vy / length;
    out[oi + 5] = vz / length;
  }

  /**
   * Applies the inverse left Jacobian of SO(3) at rotation vector `phi[pi..pi+2]`
   * to `v[vi..vi+2]`, into `out[oi..oi+2]`: how the rotation vector of `R` changes
   * when `R` is perturbed on the left by a small rotation `v`.
   */
  public static function inverseLeftJacobian(phi:Array<Float>,
      pi:Int,
      v:Array<Float>,
      vi:Int,
      out:Array<Float>,
      oi:Int):Void {
    final px = phi[pi];
    final py = phi[pi + 1];
    final pz = phi[pi + 2];
    final vx = v[vi];
    final vy = v[vi + 1];
    final vz = v[vi + 2];
    final theta2 = px * px + py * py + pz * pz;
    // [φ]× v and [φ]×² v.
    final cx = py * vz - pz * vy;
    final cy = pz * vx - px * vz;
    final cz = px * vy - py * vx;
    final ccx = py * cz - pz * cy;
    final ccy = pz * cx - px * cz;
    final ccz = px * cy - py * cx;
    var coefficient:Float;
    if (theta2 < 1e-8) {
      coefficient = 1.0 / 12.0;
    }
    else {
      final theta = Math.sqrt(theta2);
      final sine = Math.sin(theta);
      // At θ = π the (1 + cos θ) / sin θ term tends to zero.
      coefficient = sine < 1e-9 ? 1.0 / theta2 : 1.0 / theta2 - (1.0 + Math.cos(theta)) / (2.0 * theta * sine);
    }
    out[oi] = vx - 0.5 * cx + coefficient * ccx;
    out[oi + 1] = vy - 0.5 * cy + coefficient * ccy;
    out[oi + 2] = vz - 0.5 * cz + coefficient * ccz;
  }
}
