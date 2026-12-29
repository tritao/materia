package materia.cad.parametric;

/** Process-independent opaque identifiers used by persisted document records. */
class PersistentId {
  @:processWide("lock-free monotonic sequence counter via AtomicInt")
  static final sequence = std.thread.AtomicInt();

  public static function create(prefix:String):String {
    final ordinal = sequence.increment();
    final time = ((std.time.Clock.unixTime() * 1000) % 0x3fffffff).toInt();
    return prefix + "-" + std.text.Format.hex(time,
      8) + std.text.Format.hex(std.random.Random.fromEntropy().int(0x3fffffff),
      8) + std.text.Format.hex(ordinal, 8);
  }

  public static function validate(value:String, label:String):String {
    if (value == null || value.trim() == "") throw ParametricError(label + " must not be empty");
    return value;
  }
}
