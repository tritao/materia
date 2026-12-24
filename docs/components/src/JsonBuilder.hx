import std.Int64;
import std.collections.ReadonlyArray;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** The fields of a JSON object, written in the order they are put. */
class JsonBuilder {
  final fields:Array<JsonField> = [];

  public function new() {}

  public function put(name:String, value:JsonValue):JsonBuilder {
    fields.push(new JsonField(name, value));
    return this;
  }

  public function text(name:String, value:Null<String>):JsonBuilder return put(name, optionalText(value));

  public function number(name:String, value:Float):JsonBuilder return put(name, numberValue(value));

  public function build():JsonValue return JsonValue.Object(JsonObject.of(fields));

  public static function optionalText(value:Null<String>):JsonValue
    return value == null ? JsonValue.Null : JsonValue.Text(value);

  public static function texts(values:ReadonlyArray<String>):JsonValue
    return JsonValue.List([for (value in values) JsonValue.Text(value)]);

  public static function numbers(values:Array<Float>):JsonValue
    return JsonValue.List([for (value in values) numberValue(value)]);

  /** A whole number within the 32-bit range is written as an integer, without a fraction. */
  public static function numberValue(value:Float):JsonValue {
    if (Math.isFinite(value) && value >= -2147483648.0 && value <= 2147483647.0 && value.truncate() == value)
      return JsonValue.Integer(Int64.ofInt(value.toInt()));
    return JsonValue.Number(value);
  }
}
