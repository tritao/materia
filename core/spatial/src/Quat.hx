package materia.spatial;

/** Pure roll/pitch/yaw angles in radians, ZYX intrinsic order (R = Rz * Ry * Rx). */
struct RollPitchYaw {
  public final roll:Float;
  public final pitch:Float;
  public final yaw:Float;
}

/**
 * Immutable quaternion value struct in (x, y, z, w) component order.
 * Factory methods produce unit quaternions; use `normalized()` or `checked()`
 * when constructing from untrusted components.
 */
struct Quat implements Hashable {

  public function new(public final x:Float = 0.0, public final y:Float = 0.0, public final z:Float = 0.0,
      public final w:Float = 1.0) {}

  public static function identity():Quat return Quat(0.0, 0.0, 0.0, 1.0);

  public static function fromArray(values:Array<Float>):Quat {
    if (values == null || values.length != 4) throw "Quat requires exactly four components (x, y, z, w)";
    return Quat(values[0], values[1], values[2], values[3]);
  }

  /** Rejects non-finite values and non-unit quaternions outside `tolerance` on squared norm; returns normalized. */
  public static function checked(value:Quat, what:String = "Quat", tolerance:Float = 1e-4):Quat {
    if (!value.isFinite()) throw '$what must be finite';
    final squared = value.x * value.x + value.y * value.y + value.z * value.z + value.w * value.w;
    if (Math.abs(squared - 1.0) > tolerance) throw '$what rotation must be a unit quaternion';
    final len = Math.sqrt(squared);
    if (len == 1.0) return value;
    return Quat(value.x / len, value.y / len, value.z / len, value.w / len);
  }

  /** Builds a unit quaternion for a rotation of `angleRadians` about `axis` (normalized internally). */
  public static function fromAxisAngle(axis:Vec3, angleRadians:Float):Quat {
    final unit = axis.normalized();
    final half = angleRadians * 0.5;
    final s = Math.sin(half);
    return Quat(unit.x * s, unit.y * s, unit.z * s, Math.cos(half));
  }

  /** Builds a quaternion for a rotation of `angleRadians` about an already-unit axis `(ax, ay, az)`. */
  public static function axisAngle(ax:Float, ay:Float, az:Float, angleRadians:Float):Quat {
    final half = angleRadians * 0.5;
    final s = Math.sin(half);
    return Quat(ax * s, ay * s, az * s, Math.cos(half));
  }

  /** Roll about X, then pitch about Y, then yaw about Z (R = Rz * Ry * Rx). */
  public static function fromRollPitchYaw(roll:Float, pitch:Float, yaw:Float):Quat {
    final qx = fromAxisAngle(Vec3.unitX(), roll);
    final qy = fromAxisAngle(Vec3.unitY(), pitch);
    final qz = fromAxisAngle(Vec3.unitZ(), yaw);
    return qz.multiply(qy).multiply(qx);
  }

  /** Builds a unit quaternion from a row-major 3x3 rotation matrix (9 values). */
  public static function fromRowMajorMatrix(m:Array<Float>):Quat {
    if (m == null || m.length != 9) throw "Rotation matrix requires exactly nine components";
    return fromMatrixRows(Vec3(m[0], m[1], m[2]), Vec3(m[3], m[4], m[5]), Vec3(m[6], m[7], m[8]));
  }

  /**
   * Builds a unit quaternion from a row-major 3x3 rotation matrix (9 values), verifying that all
   * entries are finite, columns are orthonormal within `tolerance`, and determinant is +1.
   */
  public static function fromCheckedRowMajorMatrix(m:Array<Float>, tolerance:Float = 1e-6):Quat {
    if (m == null || m.length != 9) throw "Rotation matrix requires exactly nine components";
    for (value in m) {
      if (!Math.isFinite(value)) throw "Rotation matrix must be finite";
    }
    var departure = 0.0;
    for (i in 0...3) {
      for (j in 0...3) {
        final dot = m[i] * m[j] + m[3 + i] * m[3 + j] + m[6 + i] * m[6 + j];
        departure = Math.max(departure, Math.abs(dot - (i == j ? 1.0 : 0.0)));
      }
    }
    final determinant = m[0] * (m[4] * m[8] - m[5] * m[7])
      - m[1] * (m[3] * m[8] - m[5] * m[6])
      + m[2] * (m[3] * m[7] - m[4] * m[6]);
    if (departure > tolerance || determinant < 0.0) {
      throw 'Rotation matrix [${m.join(", ")}] is not a proper rotation: columns are $departure from orthonormal'
        + ' and determinant is $determinant';
    }
    return fromRowMajorMatrix(m);
  }

  /** Builds a unit quaternion from a column-major 3x3 rotation matrix (9 values). */
  public static function fromColumnMajorMatrix(m:Array<Float>):Quat {
    if (m == null || m.length != 9) throw "Rotation matrix requires exactly nine components";
    return fromMatrixRows(Vec3(m[0], m[3], m[6]), Vec3(m[1], m[4], m[7]), Vec3(m[2], m[5], m[8]));
  }

  static function fromMatrixRows(r0:Vec3, r1:Vec3, r2:Vec3):Quat {
    final trace = r0.x + r1.y + r2.z;
    if (trace > 0.0) {
      final s = Math.sqrt(trace + 1.0) * 2.0;
      return Quat((r2.y - r1.z) / s, (r0.z - r2.x) / s, (r1.x - r0.y) / s, 0.25 * s).normalized();
    }
    if (r0.x > r1.y && r0.x > r2.z) {
      final s = Math.sqrt(1.0 + r0.x - r1.y - r2.z) * 2.0;
      return Quat(0.25 * s, (r0.y + r1.x) / s, (r0.z + r2.x) / s, (r2.y - r1.z) / s).normalized();
    }
    if (r1.y > r2.z) {
      final s = Math.sqrt(1.0 + r1.y - r0.x - r2.z) * 2.0;
      return Quat((r0.y + r1.x) / s, 0.25 * s, (r1.z + r2.y) / s, (r0.z - r2.x) / s).normalized();
    }
    final s = Math.sqrt(1.0 + r2.z - r0.x - r1.y) * 2.0;
    return Quat((r0.z + r2.x) / s, (r1.z + r2.y) / s, 0.25 * s, (r1.x - r0.y) / s).normalized();
  }

  public function isFinite():Bool return Math.isFinite(x) && Math.isFinite(y) && Math.isFinite(z) && Math.isFinite(w);

  public function norm():Float return Math.sqrt(x * x + y * y + z * z + w * w);

  /** Returns a unit quaternion; throws on zero or non-finite components. */
  public function normalized():Quat {
    if (!isFinite()) throw "Quat components must be finite";
    final len = norm();
    if (!Math.isFinite(len) || len <= 1e-12) throw "Quat cannot be built from a zero-length quaternion";
    return Quat(x / len, y / len, z / len, w / len);
  }

  /** Returns a unit quaternion in the canonical `w >= 0` hemisphere for deterministic comparisons. */
  public function canonical():Quat {
    final unit = normalized();
    return unit.w < 0.0 ? Quat(-unit.x, -unit.y, -unit.z, -unit.w) : unit;
  }

  /** Hamilton product: applies `other` after this rotation (`this * other`). */
  public function multiply(other:Quat):Quat return Quat(w * other.x + x * other.w + y * other.z - z * other.y,
    w * other.y - x * other.z + y * other.w + z * other.x,
    w * other.z + x * other.y - y * other.x + z * other.w,
    w * other.w - x * other.x - y * other.y - z * other.z);

  public function conjugate():Quat return Quat(-x, -y, -z, w);

  public function rotate(v:Vec3):Vec3 {
    final tx = 2.0 * (y * v.z - z * v.y);
    final ty = 2.0 * (z * v.x - x * v.z);
    final tz = 2.0 * (x * v.y - y * v.x);
    return Vec3(v.x + w * tx + y * tz - z * ty, v.y + w * ty + z * tx - x * tz, v.z + w * tz + x * ty - y * tx);
  }

  public function dot(other:Quat):Float return x * other.x + y * other.y + z * other.z + w * other.w;

  /** Angle in radians between the rotations represented by this and `other`. */
  public function angularDistance(other:Quat):Float {
    // Relative quaternion avoids acos magnifying unit-norm roundoff near zero.
    final rx = w * other.x - x * other.w - y * other.z + z * other.y;
    final ry = w * other.y + x * other.z - y * other.w - z * other.x;
    final rz = w * other.z - x * other.y + y * other.x - z * other.w;
    final rw = Math.abs(dot(other));
    return 2.0 * Math.atan2(Math.sqrt(rx * rx + ry * ry + rz * rz), rw);
  }

  public function slerp(other:Quat, t:Float):Quat {
    var cosHalfTheta = dot(other);
    var target = other;
    if (cosHalfTheta < 0.0) {
      target = Quat(-other.x, -other.y, -other.z, -other.w);
      cosHalfTheta = -cosHalfTheta;
    }
    if (cosHalfTheta > 0.9995) {
      return Quat(x + (target.x - x) * t,
        y + (target.y - y) * t,
        z + (target.z - z) * t,
        w + (target.w - w) * t).normalized();
    }
    final halfTheta = Math.acos(cosHalfTheta);
    final sinHalfTheta = Math.sqrt(1.0 - cosHalfTheta * cosHalfTheta);
    final ratioA = Math.sin((1.0 - t) * halfTheta) / sinHalfTheta;
    final ratioB = Math.sin(t * halfTheta) / sinHalfTheta;
    return Quat(x * ratioA + target.x * ratioB,
      y * ratioA + target.y * ratioB,
      z * ratioA + target.z * ratioB,
      w * ratioA + target.w * ratioB).normalized();
  }

  /** Row-major 3x3 rotation matrix (9 values). */
  public function toRowMajorMatrix():Array<Float> {
    final xx = x * x;
    final yy = y * y;
    final zz = z * z;
    final xy = x * y;
    final xz = x * z;
    final yz = y * z;
    final wx = w * x;
    final wy = w * y;
    final wz = w * z;
    return [
      1.0 - 2.0 * (yy + zz),
      2.0 * (xy - wz),
      2.0 * (xz + wy),
      2.0 * (xy + wz),
      1.0 - 2.0 * (xx + zz),
      2.0 * (yz - wx),
      2.0 * (xz - wy),
      2.0 * (yz + wx),
      1.0 - 2.0 * (xx + yy)
    ];
  }

  /** Column-major 3x3 rotation matrix (9 values). */
  public function toColumnMajorMatrix():Array<Float> {
    final xx = x * x;
    final yy = y * y;
    final zz = z * z;
    final xy = x * y;
    final xz = x * z;
    final yz = y * z;
    final wx = w * x;
    final wy = w * y;
    final wz = w * z;
    return [
      1.0 - 2.0 * (yy + zz),
      2.0 * (xy + wz),
      2.0 * (xz - wy),
      2.0 * (xy - wz),
      1.0 - 2.0 * (xx + zz),
      2.0 * (yz + wx),
      2.0 * (xz + wy),
      2.0 * (yz - wx),
      1.0 - 2.0 * (xx + yy)
    ];
  }

  public function toRollPitchYaw():RollPitchYaw {
    final sinRollCosPitch = 2.0 * (w * x + y * z);
    final cosRollCosPitch = 1.0 - 2.0 * (x * x + y * y);
    final roll = Math.atan2(sinRollCosPitch, cosRollCosPitch);

    final sinPitch = 2.0 * (w * y - z * x);
    var pitch:Float;
    if (sinPitch >= 1.0) pitch = Math.PI * 0.5;
    else if (sinPitch <= -1.0) pitch = -Math.PI * 0.5;
    else pitch = Math.atan2(sinPitch, Math.sqrt(1.0 - sinPitch * sinPitch));

    final sinYawCosPitch = 2.0 * (w * z + x * y);
    final cosYawCosPitch = 1.0 - 2.0 * (y * y + z * z);
    final yaw = Math.atan2(sinYawCosPitch, cosYawCosPitch);
    return RollPitchYaw(roll, pitch, yaw);
  }

  /** Yaw heading in radians about +Z. */
  public function toYaw():Float return Math.atan2(2.0 * (w * z + x * y), 1.0 - 2.0 * (y * y + z * z));

  public function toArray():Array<Float> return [x, y, z, w];
}
