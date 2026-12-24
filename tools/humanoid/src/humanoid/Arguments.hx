package humanoid;

/** Command-line arguments that must be there and well formed. */
class Arguments {
  /** The whole number `text` holds; throws, naming the argument, when it is not one. */
  public static function int(text:String, name:String):Int return switch Int.parse(text.trim()) {
    case Ok(value): value;
    case Err(_): throw new Exception('$name must be a whole number, not "$text"');
  };
}
