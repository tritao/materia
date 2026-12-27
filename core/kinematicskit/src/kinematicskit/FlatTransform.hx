package kinematicskit;

import spatialkit.Transform3;

/**
 * Rigid-transform arithmetic on flat arrays, seven floats per transform
 * (x, y, z, qx, qy, qz, qw), so hot loops allocate nothing. Same formulas
 * as `Transform3`.
 */
class FlatTransform {
  /** `out[oi..] = a[ai..] · b[bi..]`; `out` may alias either input. */
  public static function compose(a:Array<Float>, ai:Int, b:Array<Float>, bi:Int, out:Array<Float>, oi:Int):Void {
    final x = a[ai];
    final y = a[ai + 1];
    final z = a[ai + 2];
    final qx = a[ai + 3];
    final qy = a[ai + 4];
    final qz = a[ai + 5];
    final qw = a[ai + 6];
    final bx = b[bi];
    final by = b[bi + 1];
    final bz = b[bi + 2];
    final bqx = b[bi + 3];
    final bqy = b[bi + 4];
    final bqz = b[bi + 5];
    final bqw = b[bi + 6];
    final tx = 2.0 * (qy * bz - qz * by);
    final ty = 2.0 * (qz * bx - qx * bz);
    final tz = 2.0 * (qx * by - qy * bx);
    out[oi] = bx + qw * tx + qy * tz - qz * ty + x;
    out[oi + 1] = by + qw * ty + qz * tx - qx * tz + y;
    out[oi + 2] = bz + qw * tz + qx * ty - qy * tx + z;
    out[oi + 3] = qw * bqx + qx * bqw + qy * bqz - qz * bqy;
    out[oi + 4] = qw * bqy - qx * bqz + qy * bqw + qz * bqx;
    out[oi + 5] = qw * bqz + qx * bqy - qy * bqx + qz * bqw;
    out[oi + 6] = qw * bqw - qx * bqx - qy * bqy - qz * bqz;
  }

  /** `out[oi..oi+2]` = the rotation of `a[ai..]` applied to `(vx, vy, vz)`. */
  public static function rotate(a:Array<Float>, ai:Int, vx:Float, vy:Float, vz:Float, out:Array<Float>, oi:Int):Void {
    final qx = a[ai + 3];
    final qy = a[ai + 4];
    final qz = a[ai + 5];
    final qw = a[ai + 6];
    final tx = 2.0 * (qy * vz - qz * vy);
    final ty = 2.0 * (qz * vx - qx * vz);
    final tz = 2.0 * (qx * vy - qy * vx);
    out[oi] = vx + qw * tx + qy * tz - qz * ty;
    out[oi + 1] = vy + qw * ty + qz * tx - qx * tz;
    out[oi + 2] = vz + qw * tz + qx * ty - qy * tx;
  }

  /** `out[oi..oi+2]` = the inverse rotation of `a[ai..]` applied to `(vx, vy, vz)`. */
  public static function rotateInverse(a:Array<Float>,
      ai:Int, vx:Float, vy:Float, vz:Float, out:Array<Float>, oi:Int):Void {
    final qx = -a[ai + 3];
    final qy = -a[ai + 4];
    final qz = -a[ai + 5];
    final qw = a[ai + 6];
    final tx = 2.0 * (qy * vz - qz * vy);
    final ty = 2.0 * (qz * vx - qx * vz);
    final tz = 2.0 * (qx * vy - qy * vx);
    out[oi] = vx + qw * tx + qy * tz - qz * ty;
    out[oi + 1] = vy + qw * ty + qz * tx - qx * tz;
    out[oi + 2] = vz + qw * tz + qx * ty - qy * tx;
  }

  public static function write(value:Transform3, out:Array<Float>, oi:Int):Void {
    value.writeFlat(out, oi);
  }

  public static function read(values:Array<Float>, oi:Int):Transform3 return Transform3.readFlat(values, oi);
}
