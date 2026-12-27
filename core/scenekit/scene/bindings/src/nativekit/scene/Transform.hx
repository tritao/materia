package nativekit.scene;

import NativeKitScene;
import spatialkit.Transform3;

/** Small value builder for column-major scene transforms. */
class Transform {
  final value:nkscene_transform;

  public function new() {
    value = new nkscene_transform();
    resetIdentity();
  }

  public static function identity():Transform return Transform();

  /** Build a column-major 4x4 scene transform from a rigid `spatialkit.Transform3`. */
  public static function fromRigidTransform(transform:Transform3):Transform {
    return Transform().setRigidTransform(transform);
  }

  /** Overwrite this matrix in place with the rigid `spatialkit.Transform3`. */
  public function setRigidTransform(transform:Transform3):Transform {
    final x = transform.qx;
    final y = transform.qy;
    final z = transform.qz;
    final w = transform.qw;
    final xx = x * x;
    final yy = y * y;
    final zz = z * z;
    final xy = x * y;
    final xz = x * z;
    final yz = y * z;
    final wx = w * x;
    final wy = w * y;
    final wz = w * z;
    value.set_matrix(0, 1.0 - 2.0 * (yy + zz));
    value.set_matrix(1, 2.0 * (xy + wz));
    value.set_matrix(2, 2.0 * (xz - wy));
    value.set_matrix(3, 0.0);
    value.set_matrix(4, 2.0 * (xy - wz));
    value.set_matrix(5, 1.0 - 2.0 * (xx + zz));
    value.set_matrix(6, 2.0 * (yz + wx));
    value.set_matrix(7, 0.0);
    value.set_matrix(8, 2.0 * (xz + wy));
    value.set_matrix(9, 2.0 * (yz - wx));
    value.set_matrix(10, 1.0 - 2.0 * (xx + yy));
    value.set_matrix(11, 0.0);
    value.set_matrix(12, transform.x);
    value.set_matrix(13, transform.y);
    value.set_matrix(14, transform.z);
    value.set_matrix(15, 1.0);
    return this;
  }

  @:allow(nativekit.scene.SceneNode) static function fromNative(value:nkscene_transform):Transform {
    final result = Transform();
    for (index in 0...16) result.value.set_matrix(index, value.get_matrix(index));
    return result;
  }

  public function set(index:Int, element:Float):Transform {
    if (index < 0 || index >= 16) throw "Transform matrix index must be between 0 and 15";
    value.set_matrix(index, element);
    return this;
  }

  public function identityInPlace():Transform {
    for (index in 0...16) value.set_matrix(index, index % 5 == 0 ? 1.0 : 0.0);
    return this;
  }

  public function translated(x:Float, y:Float, z:Float):Transform {
    value.set_matrix(12, x);
    value.set_matrix(13, y);
    value.set_matrix(14, z);
    return this;
  }

  /** Compose a local transform after this parent/world transform. */
  public function multiplied(local:Transform):Transform {
    final result = Transform();
    for (column in 0...4) {
      for (row in 0...4) {
        var sum = 0.0;
        for (k in 0...4) sum += element(k * 4 + row) * local.element(column * 4 + k);
        result.set(column * 4 + row, sum);
      }
    }
    return result;
  }

  public function element(index:Int):Float {
    if (index < 0 || index >= 16) throw "Transform matrix index must be between 0 and 15";
    return value.get_matrix(index);
  }

  @:allow(nativekit.scene.Transaction, nativekit.scene.SceneView,
    nativekit.scene.TransformUpdate) function nativeValue():nkscene_transform return value;

  private function resetIdentity():Void identityInPlace();
}
