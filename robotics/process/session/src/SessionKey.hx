package materia.process.session;

/**
 * A typed slot in a session build: one provider (or the builder) puts a value under it and others read
 * it back with its type, so providers share what they built without naming each other.
 */
class SessionKey<T> {
  final pack:(escaping value:T) -> Any;
  final unpack:(Any) -> Null<T>;

  public function new(public final name:String, escaping unpack:(Any) -> Null<T>,
      escaping ?pack:(escaping value:T) -> Any) {
    this.unpack = unpack;
    this.pack = pack ?? (value -> value);
  }

  internal function encode(escaping value:T):Any return pack(value);

  @:borrowed internal function decode(raw:Any):Null<T> return unpack(raw);
}
