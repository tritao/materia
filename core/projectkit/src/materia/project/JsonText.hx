package materia.project;

import std.json.Json;
import std.json.JsonValue;

/** JSON text whose syntax errors the caller does not handle. */
class JsonText {
  /** The value `text` holds; throws, naming `subject`, when it is not JSON. */
  public static function parse(text:String, subject:String):JsonValue return switch Json.parse(text) {
    case Ok(value): value;
    case Err(error): throw new Exception('Invalid JSON in $subject: $error');
  };
}
