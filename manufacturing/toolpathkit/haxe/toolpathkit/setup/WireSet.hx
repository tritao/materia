package toolpathkit.setup;

import spatialkit.Vec3;
import std.collections.ReadonlyArray;

/**
  Installed wires as fixed translations of the commanded base wire, in
  wire-frame metres. The first entry is the base (zero offset).
**/
class WireSet {
  final values:Array<Vec3>;
  public var count(get, never):Int;
  public var offsets(get, never):ReadonlyArray<Vec3>;

  public function new(offsets:Array<Vec3>) {
    if (offsets.length == 0) throw "Wire set needs a base wire";
    values = offsets.copy();
    for (i in 0...values.length) {
      var point = values[i];
      if (!Math.isFinite(point.x) || !Math.isFinite(point.y) || !Math.isFinite(point.z) || Math.abs(point.z) > 1e-12)
        throw "Wire set offsets must be finite and transverse to the wire";
      if (i == 0 && Math.sqrt(point.x * point.x + point.y * point.y) > 1e-12)
        throw "Wire set starts with its zero-offset base";
      for (j in 0...i) if (point.distanceTo(values[j]) <= 1e-12) throw "Wire set offsets must be distinct";
    }
  }

  public static function single():WireSet return new WireSet([new Vec3(0, 0, 0)]);

  function get_count():Int return values.length;

  function get_offsets():ReadonlyArray<Vec3> return values;
}
