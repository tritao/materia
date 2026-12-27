package simkit.assembly;

import componentkit.Blueprint.BlueprintPose;
import spatialkit.Transform3;
import std.units.Angle;
import std.units.Length;

/** Row-major 3x3 orthonormal rotation matrix entries. */
typedef RotationMatrix3 = {
  r00:Float,
  r01:Float,
  r02:Float,
  r10:Float,
  r11:Float,
  r12:Float,
  r20:Float,
  r21:Float,
  r22:Float
}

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
    final q = rotationMatrixToQuat({
      r00: pose.xx,
      r01: pose.yx,
      r02: pose.zx,
      r10: pose.xy,
      r11: pose.yy,
      r12: pose.zy,
      r20: pose.xz,
      r21: pose.yz,
      r22: pose.zz
    });
    return Transform3(Length.mm(pose.ox).toM(), Length.mm(pose.oy).toM(), Length.mm(pose.oz).toM(), q.x, q.y, q.z,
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
    final xx = x * x;
    final yy = y * y;
    final zz = z * z;
    final xy = x * y;
    final xz = x * z;
    final yz = y * z;
    final wx = w * x;
    final wy = w * y;
    final wz = w * z;
    return BlueprintPose(Length.m(t.x).toMm(), Length.m(t.y).toMm(), Length.m(t.z).toMm(),
      1.0 - 2.0 * (yy + zz), 2.0 * (xy + wz), 2.0 * (xz - wy),
      2.0 * (xy - wz), 1.0 - 2.0 * (xx + zz), 2.0 * (yz + wx),
      2.0 * (xz + wy), 2.0 * (yz - wx), 1.0 - 2.0 * (xx + yy));
  }

  /** Composes `parent * child` in millimetre `BlueprintPose` coordinates (delegates to Layer 1 `BlueprintPose.compose`). */
  public static inline function composeBlueprintPose(parent:BlueprintPose, child:BlueprintPose):BlueprintPose {
    return parent.compose(child);
  }

  /** Typed Euclidean position error (`Length`) between two `BlueprintPose` frames via Layer 1 `BlueprintPose.positionError`. */
  public static inline function blueprintPosePositionError(a:BlueprintPose, b:BlueprintPose):Length {
    return Length.mm(a.positionError(b));
  }

  /** Typed geodesic rotation error (`Angle`) between two `BlueprintPose` frames via Layer 1 `BlueprintPose.rotationErrorRad`. */
  public static inline function blueprintPoseRotationError(a:BlueprintPose, b:BlueprintPose):Angle {
    return Angle.rad(a.rotationErrorRad(b));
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
   * to a unit xyzw quaternion.
   */
  public static function rotationMatrixToQuat(m:RotationMatrix3):{
    x:Float,
    y:Float,
    z:Float,
    w:Float
  } {
    var qx:Float;
    var qy:Float;
    var qz:Float;
    var qw:Float;
    final trace = m.r00 + m.r11 + m.r22;
    if (trace > 0.0) {
      final s = Math.sqrt(trace + 1.0) * 2.0;
      qw = 0.25 * s;
      qx = (m.r21 - m.r12) / s;
      qy = (m.r02 - m.r20) / s;
      qz = (m.r10 - m.r01) / s;
    } else if (m.r00 > m.r11 && m.r00 > m.r22) {
      final s = Math.sqrt(1.0 + m.r00 - m.r11 - m.r22) * 2.0;
      qw = (m.r21 - m.r12) / s;
      qx = 0.25 * s;
      qy = (m.r01 + m.r10) / s;
      qz = (m.r02 + m.r20) / s;
    } else if (m.r11 > m.r22) {
      final s = Math.sqrt(1.0 + m.r11 - m.r00 - m.r22) * 2.0;
      qw = (m.r02 - m.r20) / s;
      qx = (m.r01 + m.r10) / s;
      qy = 0.25 * s;
      qz = (m.r12 + m.r21) / s;
    } else {
      final s = Math.sqrt(1.0 + m.r22 - m.r00 - m.r11) * 2.0;
      qw = (m.r10 - m.r01) / s;
      qx = (m.r02 + m.r20) / s;
      qy = (m.r12 + m.r21) / s;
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
