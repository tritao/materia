package nativekit.scene.gizmo;

import materia.spatial.Vec3;

/** Immutable right-handed orthonormal movement axes; scale never changes handle size or snap units. */
class GizmoBasis {
  public function new(public final x:Vec3, public final y:Vec3, public final z:Vec3) {
    if (!x.isFinite() || !y.isFinite() || !z.isFinite()
      || Math.abs(x.dot(x) - 1) > 0.000001 || Math.abs(y.dot(y) - 1) > 0.000001 || Math.abs(z.dot(z) - 1) > 0.000001
      || Math.abs(x.dot(y)) > 0.000001 || Math.abs(x.dot(z)) > 0.000001 || Math.abs(y.dot(z)) > 0.000001
      || x.cross(y).dot(z) < 0.999999) {
      throw "Expected right-handed orthonormal gizmo basis";
    }
  }
  public static function world():GizmoBasis return GizmoBasis(Vec3.unitX(), Vec3.unitY(), Vec3.unitZ());
  /** Rotation only, from a finite nonzero quaternion. Normalize without inheriting object/parent scale. */
  public static function fromQuaternion(qx:Float, qy:Float, qz:Float, qw:Float):GizmoBasis {
    if (!Math.isFinite(qx)
      || !Math.isFinite(qy) || !Math.isFinite(qz) || !Math.isFinite(qw)) {
      throw "Invalid gizmo quaternion";
    }
    final largest = Math.max(Math.max(Math.abs(qx), Math.abs(qy)), Math.max(Math.abs(qz), Math.abs(qw)));
    if (largest == 0) throw "Invalid gizmo quaternion";
    qx /= largest;
    qy /= largest;
    qz /= largest;
    qw /= largest;
    final length = Math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
    qx /= length;
    qy /= length;
    qz /= length;
    qw /= length;
    return GizmoBasis(Vec3(1 - 2 * (qy * qy + qz * qz), 2 * (qx * qy + qw * qz), 2 * (qx * qz - qw * qy)),
      Vec3(2 * (qx * qy - qw * qz), 1 - 2 * (qx * qx + qz * qz), 2 * (qy * qz + qw * qx)),
      Vec3(2 * (qx * qz + qw * qy), 2 * (qy * qz - qw * qx), 1 - 2 * (qx * qx + qy * qy)));
  }
  public function axis(handle:TranslationHandle):Vec3 return switch handle {
    case AxisX:
      x;
    case AxisY:
      y;
    case AxisZ:
      z;
    default:
      throw "Expected translation axis";
  };
  public function planeAxes(handle:TranslationHandle):Array<Vec3> return switch handle {
    case PlaneXY:
      [x, y];
    case PlaneXZ:
      [x, z];
    case PlaneYZ:
      [y, z];
    default:
      throw "Expected translation plane";
  };
}
