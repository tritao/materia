package materia.spatial;

/**
 * Immutable 3D rigid transform value struct: translation `(x, y, z)` plus unit
 * quaternion `(qx, qy, qz, qw)` in xyzw order.
 * `parent.compose(child)` computes `parent · child`, expressing `child` in
 * `parent`'s frame.
 */
struct Transform3 implements Hashable {

  public function new(public final x:Float = 0.0,
      public final y:Float = 0.0,
      public final z:Float = 0.0,
      public final qx:Float = 0.0,
      public final qy:Float = 0.0,
      public final qz:Float = 0.0,
      public final qw:Float = 1.0) {}

  public static function identity():Transform3 return Transform3(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0);

  public static function fromTranslation(x:Float, y:Float, z:Float):Transform3 return Transform3(x,
    y,
    z,
    0.0,
    0.0,
    0.0,
    1.0);

  public static function from(translation:Vec3, rotation:Quat):Transform3 return Transform3(translation.x,
    translation.y,
    translation.z,
    rotation.x,
    rotation.y,
    rotation.z,
    rotation.w);

  /** Builds a transform from raw 3-element `position` and 4-element xyzw `rotation` arrays. */
  public static function fromArrays(position:Array<Float>, rotation:Array<Float>):Transform3 {
    if (position == null || position.length != 3) throw "Transform3 position requires exactly three components";
    if (rotation == null || rotation.length != 4) throw "Transform3 rotation requires exactly four components";
    return Transform3(position[0], position[1], position[2], rotation[0], rotation[1], rotation[2], rotation[3]);
  }

  /** Rotation of `angle` radians about a unit axis `(ax, ay, az)`. */
  public static function axisAngle(ax:Float, ay:Float, az:Float, angle:Float):Transform3 {
    final half = angle * 0.5;
    final s = Math.sin(half);
    return Transform3(0.0, 0.0, 0.0, ax * s, ay * s, az * s, Math.cos(half));
  }

  /** Rotation of `angleDeg` degrees about `axis` (normalized internally); returns identity for zero axis/angle. */
  public static function fromAxisAngleDeg(axis:Vec3, angleDeg:Float):Transform3 {
    final lenSq = axis.lengthSquared();
    if (lenSq <= 1e-18 || angleDeg == 0.0) return identity();
    final invLen = 1.0 / Math.sqrt(lenSq);
    return axisAngle(axis.x * invLen, axis.y * invLen, axis.z * invLen, angleDeg * (Math.PI / 180.0));
  }

  /** Rigid rotation of `angleDeg` degrees about `axis` passing through `pivot`. */
  public static function rotationAroundAxisDeg(pivot:Vec3, axis:Vec3, angleDeg:Float):Transform3 {
    final lenSq = axis.lengthSquared();
    if (lenSq <= 1e-18 || angleDeg == 0.0) return identity();
    final invLen = 1.0 / Math.sqrt(lenSq);
    final q = Quat.axisAngle(axis.x * invLen, axis.y * invLen, axis.z * invLen, angleDeg * (Math.PI / 180.0));
    final rp = q.rotate(pivot);
    return Transform3(pivot.x - rp.x, pivot.y - rp.y, pivot.z - rp.z, q.x, q.y, q.z, q.w);
  }

  /**
   * Builds a transform from translation `(x, y, z)` and intrinsic Z-Y-X Euler angles in degrees
   * (`R = Rz(yawDeg) * Ry(pitchDeg) * Rx(rollDeg)`).
   */
  public static function fromEulerDeg(x:Float, y:Float, z:Float, yawDeg:Float, pitchDeg:Float,
      rollDeg:Float):Transform3 {
    if (yawDeg == 0.0 && pitchDeg == 0.0 && rollDeg == 0.0) return fromTranslation(x, y, z);
    final degToRad = Math.PI / 180.0;
    final q = Quat.fromRollPitchYaw(rollDeg * degToRad, pitchDeg * degToRad, yawDeg * degToRad);
    return Transform3(x, y, z, q.x, q.y, q.z, q.w);
  }

  /** Builds a transform from `origin` and orthonormal right-handed basis columns `(xAxis, yAxis, zAxis)`. */
  public static function fromBasis(origin:Vec3, xAxis:Vec3, yAxis:Vec3, zAxis:Vec3):Transform3 {
    final q = Quat.fromColumnMajorMatrix([
      xAxis.x,
      xAxis.y,
      xAxis.z,
      yAxis.x,
      yAxis.y,
      yAxis.z,
      zAxis.x,
      zAxis.y,
      zAxis.z
    ]);
    return Transform3(origin.x, origin.y, origin.z, q.x, q.y, q.z, q.w);
  }

  /**
   * Builds a transform from translation `(x, y, z)` and a row-major 3x3 proper rotation matrix
   * (orthonormal columns, determinant +1 within `tolerance`).
   */
  public static function fromRowMajorMatrix(x:Float, y:Float, z:Float, matrix:Array<Float>,
      tolerance:Float = 1e-6):Transform3 {
    final q = Quat.fromCheckedRowMajorMatrix(matrix, tolerance);
    return Transform3(x, y, z, q.x, q.y, q.z, q.w);
  }

  /** Reads a 12-float frame `[ox, oy, oz, xx, xy, xz, yx, yy, yz, zx, zy, zz]` (column-major basis) from `values`. */
  public static function fromFlat12(values:Array<Float>, offset:Int = 0):Transform3 {
    if (values == null || offset < 0 || offset + 12 > values.length) {
      throw "Transform3.fromFlat12 requires at least 12 values from offset";
    }
    final q = Quat.fromColumnMajorMatrix([
      values[offset + 3],
      values[offset + 4],
      values[offset + 5],
      values[offset + 6],
      values[offset + 7],
      values[offset + 8],
      values[offset + 9],
      values[offset + 10],
      values[offset + 11]
    ]);
    return Transform3(values[offset], values[offset + 1], values[offset + 2], q.x, q.y, q.z, q.w);
  }

  /** Builds a frame at `origin` whose local +Y axis points along `direction`. */
  public static function fromAxisY(origin:Vec3, direction:Vec3):Transform3 {
    final length = direction.length();
    if (!Math.isFinite(length) || length < 1e-9) throw "Transform3 axis has zero length";
    final ux = direction.x / length;
    final uy = direction.y / length;
    final uz = direction.z / length;
    if (uy < -0.999999) return Transform3(origin.x, origin.y, origin.z, 1.0, 0.0, 0.0, 0.0);
    final factor = Math.sqrt(2.0 * (1.0 + uy));
    return Transform3(origin.x, origin.y, origin.z, uz / factor, 0.0, -ux / factor, factor * 0.5);
  }

  /** Builds a right-handed frame at `origin` whose local +Z axis points along `normal`. */
  public static function fromAxisZ(origin:Vec3, normal:Vec3):Transform3 {
    final n = normal.normalized();
    final rawX = Math.abs(n.z) < 0.9 ? Vec3(-n.y, n.x, 0.0) : Vec3(n.z, 0.0, -n.x);
    final xAxis = rawX.normalized();
    final yAxis = n.cross(xAxis).normalized();
    return fromBasis(origin, xAxis, yAxis, n);
  }

  /** Planar Z-up pose at `(x, y, z)` with heading `yaw` radians about +Z. */
  public static function fromPlanar(x:Float, y:Float, yaw:Float, z:Float = 0.0):Transform3 {
    final half = yaw * 0.5;
    return Transform3(x, y, z, 0.0, 0.0, Math.sin(half), Math.cos(half));
  }

  /**
   * Rejects non-finite values and a quaternion whose squared norm differs from
   * one by more than `tolerance`; returns the transform with its quaternion normalized.
   */
  public static function checked(value:Transform3, what:String = "Transform3", tolerance:Float = 1e-4):Transform3 {
    if (!Math.isFinite(value.x) || !Math.isFinite(value.y) || !Math.isFinite(value.z) || !Math.isFinite(value.qx)
      || !Math.isFinite(value.qy) || !Math.isFinite(value.qz) || !Math.isFinite(value.qw)) {
      throw '$what must be finite';
    }
    final squared = value.qx * value.qx + value.qy * value.qy + value.qz * value.qz + value.qw * value.qw;
    if (Math.abs(squared - 1.0) > tolerance) throw '$what rotation must be a unit quaternion';
    final norm = Math.sqrt(squared);
    if (norm == 1.0) return value;
    return Transform3(value.x,
      value.y,
      value.z,
      value.qx / norm,
      value.qy / norm,
      value.qz / norm,
      value.qw / norm);
  }

  /** Reads seven floats `(x, y, z, qx, qy, qz, qw)` from `src` starting at `offset`. */
  public static function readFlat(src:Array<Float>, offset:Int):Transform3 return Transform3(src[offset],
    src[offset + 1],
    src[offset + 2],
    src[offset + 3],
    src[offset + 4],
    src[offset + 5],
    src[offset + 6]);

  public function translation():Vec3 return Vec3(x, y, z);

  public function rotation():Quat return Quat(qx, qy, qz, qw);

  public function positionArray():Array<Float> return [x, y, z];

  public function rotationArray():Array<Float> return [qx, qy, qz, qw];

  /** Projects the local +X heading onto a Z-up planar yaw angle in radians. */
  public function toYaw():Float return Math.atan2(2.0 * (qw * qz + qx * qy), 1.0 - 2.0 * (qy * qy + qz * qz));

  /** Extracts intrinsic Z-Y-X Euler angles in degrees (`yaw`, `pitch`, `roll`) matching `fromEulerDeg`. */
  public function toEulerDeg():{yaw:Float, pitch:Float, roll:Float} {
    final m = rotation().normalized().toColumnMajorMatrix();
    final radToDeg = 180.0 / Math.PI;
    final rawSp = -m[2];
    final sp = if (rawSp < -1.0) -1.0 else if (rawSp > 1.0) 1.0 else rawSp;
    final pitchRad = Math.asin(sp);
    final cp = Math.cos(pitchRad);
    var yawDeg = 0.0;
    var rollDeg = 0.0;
    if (Math.abs(cp) > 1e-6) {
      yawDeg = Math.atan2(m[1], m[0]) * radToDeg;
      rollDeg = Math.atan2(m[5], m[8]) * radToDeg;
    } else {
      yawDeg = Math.atan2(-m[3], m[4]) * radToDeg;
    }
    final pitchDeg = pitchRad * radToDeg;
    return {
      yaw: Math.abs(yawDeg) < 1e-9 ? 0.0 : yawDeg,
      pitch: Math.abs(pitchDeg) < 1e-9 ? 0.0 : pitchDeg,
      roll: Math.abs(rollDeg) < 1e-9 ? 0.0 : rollDeg
    };
  }

  /** Local +X basis axis expressed in the parent frame. */
  public function basisX():Vec3 return transformVector(1.0, 0.0, 0.0);

  /** Local +Y basis axis expressed in the parent frame. */
  public function basisY():Vec3 return transformVector(0.0, 1.0, 0.0);

  /** Local +Z basis axis expressed in the parent frame. */
  public function basisZ():Vec3 return transformVector(0.0, 0.0, 1.0);

  /** Row-major 3x3 rotation matrix (9 values). */
  public function toRowMajorMatrix():Array<Float> return rotation().normalized().toRowMajorMatrix();

  /** 12-float frame `[x, y, z, xx, xy, xz, yx, yy, yz, zx, zy, zz]` (origin + column-major 3x3 basis). */
  public function toFlat12():Array<Float> {
    final m = rotation().normalized().toColumnMajorMatrix();
    return [x, y, z, m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8]];
  }

  /** Column-major 4x4 homogeneous matrix (16 values). */
  public function toColumnMajorArray():Array<Float> {
    final r = rotation().toColumnMajorMatrix();
    return [
      r[0],
      r[1],
      r[2],
      0.0,
      r[3],
      r[4],
      r[5],
      0.0,
      r[6],
      r[7],
      r[8],
      0.0,
      x,
      y,
      z,
      1.0
    ];
  }

  /** Composes `child` in this transform's frame (`this · child`). */
  public function compose(child:Transform3):Transform3 {
    final tx = 2.0 * (qy * child.z - qz * child.y);
    final ty = 2.0 * (qz * child.x - qx * child.z);
    final tz = 2.0 * (qx * child.y - qy * child.x);
    return Transform3(child.x + qw * tx + qy * tz - qz * ty + x,
      child.y + qw * ty + qz * tx - qx * tz + y,
      child.z + qw * tz + qx * ty - qy * tx + z,
      qw * child.qx + qx * child.qw + qy * child.qz - qz * child.qy,
      qw * child.qy - qx * child.qz + qy * child.qw + qz * child.qx,
      qw * child.qz + qx * child.qy - qy * child.qx + qz * child.qw,
      qw * child.qw - qx * child.qx - qy * child.qy - qz * child.qz);
  }

  public function inverse():Transform3 {
    final ix = -qx;
    final iy = -qy;
    final iz = -qz;
    final px = -x;
    final py = -y;
    final pz = -z;
    final tx = 2.0 * (iy * pz - iz * py);
    final ty = 2.0 * (iz * px - ix * pz);
    final tz = 2.0 * (ix * py - iy * px);
    return Transform3(px + qw * tx + iy * tz - iz * ty,
      py + qw * ty + iz * tx - ix * tz,
      pz + qw * tz + ix * ty - iy * tx,
      ix,
      iy,
      iz,
      qw);
  }

  /** Maps a point `(px, py, pz)` in this frame into the parent frame. */
  public function transformPoint(px:Float, py:Float, pz:Float):Vec3 {
    final tx = 2.0 * (qy * pz - qz * py);
    final ty = 2.0 * (qz * px - qx * pz);
    final tz = 2.0 * (qx * py - qy * px);
    return Vec3(px + qw * tx + qy * tz - qz * ty + x,
      py + qw * ty + qz * tx - qx * tz + y,
      pz + qw * tz + qx * ty - qy * tx + z);
  }

  /** Maps a point `p` in this frame into the parent frame. */
  public function transformPointVec(p:Vec3):Vec3 return transformPoint(p.x, p.y, p.z);

  /** Rotates a free vector `(vx, vy, vz)` (no translation) into the parent frame. */
  public function transformVector(vx:Float, vy:Float, vz:Float):Vec3 {
    final tx = 2.0 * (qy * vz - qz * vy);
    final ty = 2.0 * (qz * vx - qx * vz);
    final tz = 2.0 * (qx * vy - qy * vx);
    return Vec3(vx + qw * tx + qy * tz - qz * ty,
      vy + qw * ty + qz * tx - qx * tz,
      vz + qw * tz + qx * ty - qy * tx);
  }

  /** Rotates a free vector `v` (no translation) into the parent frame. */
  public function transformVectorVec(v:Vec3):Vec3 return transformVector(v.x, v.y, v.z);

  /** Returns a copy with translation shifted by `(dx, dy, dz)` in the parent frame. */
  public function translated(dx:Float, dy:Float, dz:Float):Transform3 return Transform3(x + dx,
    y + dy,
    z + dz,
    qx,
    qy,
    qz,
    qw);

  /** Returns a copy with translation replaced by `(tx, ty, tz)`. */
  public function withTranslation(tx:Float, ty:Float, tz:Float):Transform3 return Transform3(tx,
    ty,
    tz,
    qx,
    qy,
    qz,
    qw);

  /** Returns a copy with translation scaled by `factor` and rotation unchanged. */
  public function scaled(factor:Float):Transform3 return Transform3(x * factor,
    y * factor,
    z * factor,
    qx,
    qy,
    qz,
    qw);

  /** Euclidean distance between this transform's translation and `other`'s translation. */
  public function positionError(other:Transform3):Float {
    final dx = x - other.x;
    final dy = y - other.y;
    final dz = z - other.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  /** Geodesic SO(3) rotation angle error in radians between this transform and `other`. */
  public function rotationErrorRad(other:Transform3):Float return rotation().angularDistance(other.rotation());

  /** True when translation distance <= `posTol` and geodesic rotation error <= `rotTol` radians. */
  public function closeTo(other:Transform3, posTol:Float = 1e-6, rotTol:Float = 1e-6):Bool
    return positionError(other) <= posTol && rotationErrorRad(other) <= rotTol;

  /** True when all components are finite and the quaternion norm is within `tolerance` of 1. */
  public function isValid(tolerance:Float = 1e-3):Bool {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z) || !Math.isFinite(qx)
      || !Math.isFinite(qy) || !Math.isFinite(qz) || !Math.isFinite(qw)) {
      return false;
    }
    final squared = qx * qx + qy * qy + qz * qz + qw * qw;
    return Math.isFinite(squared) && Math.abs(Math.sqrt(squared) - 1.0) <= tolerance;
  }

  /** Zero-allocation flat 7-float composition: `out[oi..] = a[ai..] · b[bi..]`; `out` may alias either input. */
  public static function composeFlat(a:Array<Float>, ai:Int, b:Array<Float>, bi:Int, out:Array<Float>, oi:Int):Void {
    final ax = a[ai];
    final ay = a[ai + 1];
    final az = a[ai + 2];
    final aqx = a[ai + 3];
    final aqy = a[ai + 4];
    final aqz = a[ai + 5];
    final aqw = a[ai + 6];
    final bx = b[bi];
    final by = b[bi + 1];
    final bz = b[bi + 2];
    final bqx = b[bi + 3];
    final bqy = b[bi + 4];
    final bqz = b[bi + 5];
    final bqw = b[bi + 6];
    final tx = 2.0 * (aqy * bz - aqz * by);
    final ty = 2.0 * (aqz * bx - aqx * bz);
    final tz = 2.0 * (aqx * by - aqy * bx);
    out[oi] = bx + aqw * tx + aqy * tz - aqz * ty + ax;
    out[oi + 1] = by + aqw * ty + aqz * tx - aqx * tz + ay;
    out[oi + 2] = bz + aqw * tz + aqx * ty - aqy * tx + az;
    out[oi + 3] = aqw * bqx + aqx * bqw + aqy * bqz - aqz * bqy;
    out[oi + 4] = aqw * bqy - aqx * bqz + aqy * bqw + aqz * bqx;
    out[oi + 5] = aqw * bqz + aqx * bqy - aqy * bqx + aqz * bqw;
    out[oi + 6] = aqw * bqw - aqx * bqx - aqy * bqy - aqz * bqz;
  }

  /** Zero-allocation flat rotation: `out[oi..oi+2] = R(a[ai..]) · (vx, vy, vz)`. */
  public static function rotateFlat(a:Array<Float>, ai:Int, vx:Float, vy:Float, vz:Float, out:Array<Float>,
      oi:Int):Void {
    final aqx = a[ai + 3];
    final aqy = a[ai + 4];
    final aqz = a[ai + 5];
    final aqw = a[ai + 6];
    final tx = 2.0 * (aqy * vz - aqz * vy);
    final ty = 2.0 * (aqz * vx - aqx * vz);
    final tz = 2.0 * (aqx * vy - aqy * vx);
    out[oi] = vx + aqw * tx + aqy * tz - aqz * ty;
    out[oi + 1] = vy + aqw * ty + aqz * tx - aqx * tz;
    out[oi + 2] = vz + aqw * tz + aqx * ty - aqy * tx;
  }

  /** Zero-allocation flat inverse rotation: `out[oi..oi+2] = R(a[ai..])ᵀ · (vx, vy, vz)`. */
  public static function rotateInverseFlat(a:Array<Float>, ai:Int, vx:Float, vy:Float, vz:Float, out:Array<Float>,
      oi:Int):Void {
    final aqx = -a[ai + 3];
    final aqy = -a[ai + 4];
    final aqz = -a[ai + 5];
    final aqw = a[ai + 6];
    final tx = 2.0 * (aqy * vz - aqz * vy);
    final ty = 2.0 * (aqz * vx - aqx * vz);
    final tz = 2.0 * (aqx * vy - aqy * vx);
    out[oi] = vx + aqw * tx + aqy * tz - aqz * ty;
    out[oi + 1] = vy + aqw * ty + aqz * tx - aqx * tz;
    out[oi + 2] = vz + aqw * tz + aqx * ty - aqy * tx;
  }

  /** Appends the seven numbers `(x, y, z, qx, qy, qz, qw)` to `out`. */
  public function writeTo(out:Array<Float>):Void {
    out.push(x);
    out.push(y);
    out.push(z);
    out.push(qx);
    out.push(qy);
    out.push(qz);
    out.push(qw);
  }

  /** Writes the seven numbers `(x, y, z, qx, qy, qz, qw)` into `out` starting at `offset`. */
  public function writeFlat(out:Array<Float>, offset:Int):Void {
    out[offset] = x;
    out[offset + 1] = y;
    out[offset + 2] = z;
    out[offset + 3] = qx;
    out[offset + 4] = qy;
    out[offset + 5] = qz;
    out[offset + 6] = qw;
  }
}
