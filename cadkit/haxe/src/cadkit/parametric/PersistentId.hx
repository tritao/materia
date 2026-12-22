package cadkit.parametric;

import cadkit.parametric.ParametricError;

/** Process-independent opaque identifiers used by persisted document records. */
class PersistentId {
  private static var sequence:Int = 0;

  public static function create(prefix:String):String {
    sequence++;
    var time = Std.int((std.time.Clock.unixTime() * 1000) % 0x3fffffff);
    return prefix + "-" + std.text.Format.hex(time, 8) + std.text.Format.hex(Std.random(0x3fffffff),
      8) + std.text.Format.hex(sequence, 8);
  }

  public static function validate(value:String, label:String):String {
    if (value == null || value.trim() == "") throw new ParametricError(label + " must not be empty");
    return value;
  }
}
