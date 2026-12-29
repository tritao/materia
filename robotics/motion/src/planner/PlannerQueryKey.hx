package materia.motion.planner;

import std.bytes.Bytes;
/** Exact IEEE-754 keys: nearby configurations must never share collision answers. */
class PlannerQueryKey {
  public static function of(values:Array<Float>, start:Int = 0, ?count:Int):String {
    final length = count ?? values.length - start;
    final bytes = Bytes.alloc(length * 8);
    for (i in 0...length) {
      final value = values[start + i];
      if (!Math.isFinite(value)) throw "Planner query coordinates must be finite";
      bytes.setDouble(i * 8, value);
    }
    return std.encoding.Base64.encode(bytes);
  }
}
