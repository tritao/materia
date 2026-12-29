package materia.sim.assembly;

import materia.component.Blueprint.BlueprintPose;
import materia.spatial.Quat;
import materia.spatial.Transform3;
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
 * and simulation `Transform3` (SI metres + xyzw unit quaternion), backed by `materia.spatial.Transform3`.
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

  /** Converts a millimetre `BlueprintPose` into an SI metre `Transform3` with canonical xyzw quaternion. */
  public static function blueprintPoseToTransform3(pose:BlueprintPose):Transform3
    return pose.toTransform3(MM_TO_M);

  /** Converts an SI metre `Transform3` into a millimetre `BlueprintPose`. */
  public static function transform3ToBlueprintPose(t:Transform3):BlueprintPose
    return BlueprintPose.fromTransform3(t, M_TO_MM);

  /** Composes `parent * child` in millimetre `BlueprintPose` coordinates. */
  public static inline function composeBlueprintPose(parent:BlueprintPose, child:BlueprintPose):BlueprintPose
    return parent.compose(child);

  /** Typed Euclidean position error (`Length`) between two `BlueprintPose` frames. */
  public static inline function blueprintPosePositionError(a:BlueprintPose, b:BlueprintPose):Length
    return Length.mm(a.positionError(b));

  /** Typed geodesic rotation error (`Angle`) between two `BlueprintPose` frames. */
  public static inline function blueprintPoseRotationError(a:BlueprintPose, b:BlueprintPose):Angle
    return Angle.rad(a.rotationErrorRad(b));

  /** Euclidean position error in metres between two transforms. */
  public static function positionDistanceM(a:Transform3, b:Transform3):Float
    return a.positionError(b);

  /** Typed Euclidean position error (`Length`) between two transforms. */
  public static function positionErrorLength(a:Transform3, b:Transform3):Length
    return Length.m(a.positionError(b));

  /** Geodesic rotation angle in radians between two transforms' orientations. */
  public static function angularDistanceRad(a:Transform3, b:Transform3):Float
    return a.rotationErrorRad(b);

  /** Typed geodesic rotation error (`Angle`) between two transforms' orientations. */
  public static function rotationErrorAngle(a:Transform3, b:Transform3):Angle
    return Angle.rad(a.rotationErrorRad(b));

  /** Converts a row-major 3x3 orthonormal rotation matrix to a canonical unit xyzw quaternion (`w >= 0`). */
  public static function rotationMatrixToQuat(m:RotationMatrix3):{
    x:Float,
    y:Float,
    z:Float,
    w:Float
  } {
    final q = Quat.fromRowMajorMatrix([m.r00, m.r01, m.r02, m.r10, m.r11, m.r12, m.r20, m.r21, m.r22]).canonical();
    return {x: q.x, y: q.y, z: q.z, w: q.w};
  }
}
