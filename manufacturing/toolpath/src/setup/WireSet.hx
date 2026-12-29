package materia.toolpath.setup;

import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/**
  Installed wires as fixed translations of the commanded base wire, in
  wire-frame metres. The first entry is the base (zero offset).
 **/
class WireSet {
  final values:Array<Vec3>;
  public var count:Int {
    get return values.length;
  }
  public var offsets:ReadonlyArray<Vec3> {
    get return values;
  }

  public function new(offsets:Array<Vec3>) {
    if (offsets.length == 0) throw "Wire set needs a base wire";
    values = offsets.copy();
    for (i in 0...values.length) {
      final point = values[i];
      if (!Math.isFinite(point.x) || !Math.isFinite(point.y) || !Math.isFinite(point.z) || Math.abs(point.z) > 1e-12)
        throw "Wire set offsets must be finite and transverse to the wire";
      if (i == 0 && Math.sqrt(point.x * point.x + point.y * point.y) > 1e-12)
        throw "Wire set starts with its zero-offset base";
      for (j in 0...i) {
        if (point.distanceTo(values[j]) <= 1e-12) throw "Wire set offsets must be distinct";
      }
    }
  }

  public static function single():WireSet return WireSet([Vec3(0, 0, 0)]);
}
