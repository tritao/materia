package processkit.session;

/**
 * A typed slot in a session build: one provider (or the builder) puts a value under it and others read
 * it back with its type, so providers share what they built without naming each other.
 */
class SessionKey<T> {
  public final name:String;

  public function new(name:String) this.name = name;
}
