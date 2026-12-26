package simkit.assembly;

import componentkit.Blueprint.BlueprintPose;
import spatialkit.Transform3;
import std.units.Angle;
import std.units.Length;

/**
 * Pure-math conversions between authoring `BlueprintPose` (millimetres + orthonormal 3x3 basis)
 * and simulation `Transform3` (SI metres + xyzw unit quaternion).
 */
class AssemblyPoseMath {
  public static inline final MM_TO_M:Float = 0.001;
  public static inline final M_TO_MM:Float = 1000.0;
  public static inline final DEG_TO_RAD:Float = Math.PI / 180.0;
  public static inline final RAD_TO_DEG:Float = 180.0 / Math.PI;

  /** Converts an authoring millimetre value into a typed `Length`. */
  public static inline function fromMm(mm:Float):Length return Length.mm(mm);

  /** Converts a typed `Length` into authoring millimetres. */
  public static inline function toMm(length:Length):Float return length.toMm();

  /** Converts an authoring degree value into a typed `Angle`. */
  public static inline function fromDeg(deg:Float):Angle return Angle.deg(deg);

  /** Converts a typed `Angle` into authoring degrees. */
  public static inline function toDeg(angle:Angle):Float return angle.toDeg();

  /** Converts a millimetre `BlueprintPose` into an SI metre `Transform3` with normalized xyzw quaternion. */
  public static function blueprintPoseToTransform3(pose:BlueprintPose):Transform3 {
    final q = rotationMatrixToQuat(pose.xx, pose.yx, pose.zx, pose.xy, pose.yy, pose.zy, pose.xz, pose.yz, pose.zz);
    return new Transform3(Length.mm(pose.ox).toM(), Length.mm(pose.oy).toM(), Length.mm(pose.oz).toM(), q.x, q.y, q.z,
      q.w);
  }

  /** Converts an SI metre `Transform3` into a millimetre `BlueprintPose`. */
  public static function transform3ToBlueprintPose(t:Transform3):BlueprintPose {
    final len = Math.sqrt(t.qx * t.qx + t.qy * t.qy + t.qz * t.qz + t.qw * t.qw);
    final inv = len > 1e-12 ? (1.0 / len) : 1.0;
    final x = len > 1e-12 ? t.qx * inv : 0.0;
    final y = len > 1e-12 ? t.qy * inv : 0.0;
    final z = len > 1e-12 ? t.qz * inv : 0.0;
    final w = len > 1e-12 ? t.qw * inv : 1.0;
    final xx = x * x, yy = y * y, zz = z * z;
    final xy = x * y, xz = x * z, yz = y * z;
    final wx = w * x, wy = w * y, wz = w * z;
    return new BlueprintPose(Length.m(t.x).toMm(), Length.m(t.y).toMm(), Length.m(t.z).toMm(),
      1.0 - 2.0 * (yy + zz), 2.0 * (xy + wz), 2.0 * (xz - wy),
      2.0 * (xy - wz), 1.0 - 2.0 * (xx + zz), 2.0 * (yz + wx),
      2.0 * (xz + wy), 2.0 * (yz - wx), 1.0 - 2.0 * (xx + yy));
  }

  /** Composes `parent * child` in millimetre `BlueprintPose` coordinates. */
  public static function composeBlueprintPose(parent:BlueprintPose, child:BlueprintPose):BlueprintPose {
    final ox = parent.ox + parent.xx * child.ox + parent.yx * child.oy + parent.zx * child.oz;
    final oy = parent.oy + parent.xy * child.ox + parent.yy * child.oy + parent.zy * child.oz;
    final oz = parent.oz + parent.xz * child.ox + parent.yz * child.oy + parent.zz * child.oz;
    final xx = parent.xx * child.xx + parent.yx * child.xy + parent.zx * child.xz;
    final xy = parent.xy * child.xx + parent.yy * child.xy + parent.zy * child.xz;
    final xz = parent.xz * child.xx + parent.yz * child.xy + parent.zz * child.xz;
    final yx = parent.xx * child.yx + parent.yx * child.yy + parent.zx * child.yz;
    final yy = parent.xy * child.yx + parent.yy * child.yy + parent.zy * child.yz;
    final yz = parent.xz * child.yx + parent.yz * child.yy + parent.zz * child.yz;
    final zx = parent.xx * child.zx + parent.yx * child.zy + parent.zx * child.zz;
    final zy = parent.xy * child.zx + parent.yy * child.zy + parent.zy * child.zz;
    final zz = parent.xz * child.zx + parent.yz * child.zy + parent.zz * child.zz;
    return new BlueprintPose(ox, oy, oz, xx, xy, xz, yx, yy, yz, zx, zy, zz);
  }

  /** Euclidean position error in metres between two transforms. */
  public static function positionDistanceM(a:Transform3, b:Transform3):Float {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    final dz = a.z - b.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  /** Typed Euclidean position error (`Length`) between two transforms. */
  public static function positionErrorLength(a:Transform3, b:Transform3):Length {
    return Length.m(positionDistanceM(a, b));
  }

  /** Geodesic rotation angle in radians between two transforms' orientations. */
  public static function angularDistanceRad(a:Transform3, b:Transform3):Float {
    var dot = Math.abs(a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw);
    if (dot > 1.0) dot = 1.0;
    return 2.0 * Math.acos(dot);
  }

  /** Typed geodesic rotation error (`Angle`) between two transforms' orientations. */
  public static function rotationErrorAngle(a:Transform3, b:Transform3):Angle {
    return Angle.rad(angularDistanceRad(a, b));
  }

  /**
   * Shepperd's method converting a row-major 3x3 orthonormal rotation matrix
   * `(r00, r01, r02, r10, r11, r12, r20, r21, r22)` to a unit xyzw quaternion.
   */
  public static function rotationMatrixToQuat(r00:Float, r01:Float, r02:Float, r10:Float, r11:Float, r12:Float,
      r20:Float, r21:Float, r22:Float):{
        x:Float,
        y:Float,
        z:Float,
        w:Float
      } {
    var qx:Float;
    var qy:Float;
    var qz:Float;
    var qw:Float;
    final trace = r00 + r11 + r22;
    if (trace > 0.0) {
      final s = Math.sqrt(trace + 1.0) * 2.0;
      qw = 0.25 * s;
      qx = (r21 - r12) / s;
      qy = (r02 - r20) / s;
      qz = (r10 - r01) / s;
    } else if (r00 > r11 && r00 > r22) {
      final s = Math.sqrt(1.0 + r00 - r11 - r22) * 2.0;
      qw = (r21 - r12) / s;
      qx = 0.25 * s;
      qy = (r01 + r10) / s;
      qz = (r02 + r20) / s;
    } else if (r11 > r22) {
      final s = Math.sqrt(1.0 + r11 - r00 - r22) * 2.0;
      qw = (r02 - r20) / s;
      qx = (r01 + r10) / s;
      qy = 0.25 * s;
      qz = (r12 + r21) / s;
    } else {
      final s = Math.sqrt(1.0 + r22 - r00 - r11) * 2.0;
      qw = (r10 - r01) / s;
      qx = (r02 + r20) / s;
      qy = (r12 + r21) / s;
      qz = 0.25 * s;
    }
    final norm = Math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
    if (!Math.isFinite(norm) || norm <= 1e-12) return {x: 0.0, y: 0.0, z: 0.0, w: 1.0};
    final inv = 1.0 / norm;
    // Canonical hemisphere (qw >= 0) for deterministic comparisons.
    if (qw < 0.0) return {x: -qx * inv, y: -qy * inv, z: -qz * inv, w: -qw * inv};
    return {x: qx * inv, y: qy * inv, z: qz * inv, w: qw * inv};
  }
}
