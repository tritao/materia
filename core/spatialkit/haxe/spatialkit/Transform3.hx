package spatialkit;

/**
 * Immutable 3D rigid transform value struct: translation `(x, y, z)` plus unit
 * quaternion `(qx, qy, qz, qw)` in xyzw order.
 * `parent.compose(child)` computes `parent · child`, expressing `child` in
 * `parent`'s frame.
 */
struct Transform3 implements Hashable {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final qx:Float;
  public final qy:Float;
  public final qz:Float;
  public final qw:Float;

  public function new(x:Float = 0.0,
      y:Float = 0.0,
      z:Float = 0.0,
      qx:Float = 0.0,
      qy:Float = 0.0,
      qz:Float = 0.0,
      qw:Float = 1.0) {
    this.x = x;
    this.y = y;
    this.z = z;
    this.qx = qx;
    this.qy = qy;
    this.qz = qz;
    this.qw = qw;
  }

  public static function identity():Transform3 return new Transform3(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0);

  public static function fromTranslation(x:Float, y:Float, z:Float):Transform3 return new Transform3(x,
    y,
    z,
    0.0,
    0.0,
    0.0,
    1.0);

  public static function from(translation:Vec3, rotation:Quat):Transform3 return new Transform3(translation.x,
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
    return new Transform3(position[0], position[1], position[2], rotation[0], rotation[1], rotation[2], rotation[3]);
  }

  /** Rotation of `angle` radians about a unit axis `(ax, ay, az)`. */
  public static function axisAngle(ax:Float, ay:Float, az:Float, angle:Float):Transform3 {
    var half = angle * 0.5;
    var s = Math.sin(half);
    return new Transform3(0.0, 0.0, 0.0, ax * s, ay * s, az * s, Math.cos(half));
  }

  /** Planar Z-up pose at `(x, y, z)` with heading `yaw` radians about +Z. */
  public static function fromPlanar(x:Float, y:Float, yaw:Float, z:Float = 0.0):Transform3 {
    var half = yaw * 0.5;
    return new Transform3(x, y, z, 0.0, 0.0, Math.sin(half), Math.cos(half));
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
    var squared = value.qx * value.qx + value.qy * value.qy + value.qz * value.qz + value.qw * value.qw;
    if (Math.abs(squared - 1.0) > tolerance) throw '$what rotation must be a unit quaternion';
    var norm = Math.sqrt(squared);
    if (norm == 1.0) return value;
    return new Transform3(value.x,
      value.y,
      value.z,
      value.qx / norm,
      value.qy / norm,
      value.qz / norm,
      value.qw / norm);
  }

  /** Reads seven floats `(x, y, z, qx, qy, qz, qw)` from `src` starting at `offset`. */
  public static function readFlat(src:Array<Float>, offset:Int):Transform3 return new Transform3(src[offset],
    src[offset + 1],
    src[offset + 2],
    src[offset + 3],
    src[offset + 4],
    src[offset + 5],
    src[offset + 6]);

  public function translation():Vec3 return new Vec3(x, y, z);

  public function rotation():Quat return new Quat(qx, qy, qz, qw);

  public function positionArray():Array<Float> return [x, y, z];

  public function rotationArray():Array<Float> return [qx, qy, qz, qw];

  /** Projects the local +X heading onto a Z-up planar yaw angle in radians. */
  public function toYaw():Float return Math.atan2(2.0 * (qw * qz + qx * qy), 1.0 - 2.0 * (qy * qy + qz * qz));

  /** Column-major 4x4 homogeneous matrix (16 values). */
  public function toColumnMajorArray():Array<Float> {
    var r = rotation().toColumnMajorMatrix();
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
    var tx = 2.0 * (qy * child.z - qz * child.y);
    var ty = 2.0 * (qz * child.x - qx * child.z);
    var tz = 2.0 * (qx * child.y - qy * child.x);
    return new Transform3(child.x + qw * tx + qy * tz - qz * ty + x,
      child.y + qw * ty + qz * tx - qx * tz + y,
      child.z + qw * tz + qx * ty - qy * tx + z,
      qw * child.qx + qx * child.qw + qy * child.qz - qz * child.qy,
      qw * child.qy - qx * child.qz + qy * child.qw + qz * child.qx,
      qw * child.qz + qx * child.qy - qy * child.qx + qz * child.qw,
      qw * child.qw - qx * child.qx - qy * child.qy - qz * child.qz);
  }

  public function inverse():Transform3 {
    var ix = -qx, iy = -qy, iz = -qz;
    var px = -x, py = -y, pz = -z;
    var tx = 2.0 * (iy * pz - iz * py);
    var ty = 2.0 * (iz * px - ix * pz);
    var tz = 2.0 * (ix * py - iy * px);
    return new Transform3(px + qw * tx + iy * tz - iz * ty,
      py + qw * ty + iz * tx - ix * tz,
      pz + qw * tz + ix * ty - iy * tx,
      ix,
      iy,
      iz,
      qw);
  }

  /** Maps a point `(px, py, pz)` in this frame into the parent frame. */
  public function transformPoint(px:Float, py:Float, pz:Float):Vec3 {
    var tx = 2.0 * (qy * pz - qz * py);
    var ty = 2.0 * (qz * px - qx * pz);
    var tz = 2.0 * (qx * py - qy * px);
    return new Vec3(px + qw * tx + qy * tz - qz * ty + x,
      py + qw * ty + qz * tx - qx * tz + y,
      pz + qw * tz + qx * ty - qy * tx + z);
  }

  /** Maps a point `p` in this frame into the parent frame. */
  public function transformPointVec(p:Vec3):Vec3 return transformPoint(p.x, p.y, p.z);

  /** Rotates a free vector `(vx, vy, vz)` (no translation) into the parent frame. */
  public function transformVector(vx:Float, vy:Float, vz:Float):Vec3 {
    var tx = 2.0 * (qy * vz - qz * vy);
    var ty = 2.0 * (qz * vx - qx * vz);
    var tz = 2.0 * (qx * vy - qy * vx);
    return new Vec3(vx + qw * tx + qy * tz - qz * ty,
      vy + qw * ty + qz * tx - qx * tz,
      vz + qw * tz + qx * ty - qy * tx);
  }

  /** Rotates a free vector `v` (no translation) into the parent frame. */
  public function transformVectorVec(v:Vec3):Vec3 return transformVector(v.x, v.y, v.z);

  /** Returns a copy with translation scaled by `factor` and rotation unchanged. */
  public function scaled(factor:Float):Transform3 return new Transform3(x * factor,
    y * factor,
    z * factor,
    qx,
    qy,
    qz,
    qw);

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
