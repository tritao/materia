package materia.machine.testing;

/**
 * A null where the type promises a value, as native or decoded data can still deliver. It lets a test reach the null
 * guard of a constructor or a protocol without weakening the types of the code under test.
 */
class MissingValue {
  /** Null with the type of `sample`, which only states the type and is not changed. */
  public static function like<T>(sample:T):T {
    final holder = {value: sample};
    runtime.DynamicAccess.setField(holder, "value", null);
    return holder.value;
  }
}
