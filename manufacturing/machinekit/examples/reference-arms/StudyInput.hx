import std.json.JsonObject;
import std.json.JsonValue;

/** Values a reference-arm study reads from its JSON inputs; a missing or mistyped one is refused by name, where it is read. */
class StudyInput {
  /** The JSON object the file at `path` holds. */
  public static function read(path:String):JsonObject return parse(std.fs.Files.readText(path).unwrap());

  /** The JSON object `text` holds. */
  public static function parse(text:String):JsonObject return materia.cad.parametric.DocumentCodec
    .parseJsonObject(text);

  public static function object(source:JsonObject, name:String):JsonObject
    return source.object(name) ?? throw missing(name);

  public static function rows(source:JsonObject, name:String):Array<JsonObject>
    return [for (item in source.array(name) ?? throw missing(name)) item.asObject() ?? throw missing(name)];

  public static function text(source:JsonObject, name:String):String return source.string(name) ?? throw missing(name);

  public static function number(source:JsonObject, name:String):Float
    return source.number(name) ?? throw missing(name);

  public static function integer(source:JsonObject, name:String):Int return source.int(name) ?? throw missing(name);

  public static function numbers(source:JsonObject, name:String):Array<Float> return numbersOf(source.field(name),
    name);

  public static function table(source:JsonObject, name:String):Array<Array<Float>>
    return tableOf(source.field(name), name);

  public static function textTable(source:JsonObject, name:String):Array<Array<String>>
    return [for (row in source.array(name) ?? throw missing(name))
      [for (item in row.asList() ?? throw missing(name)) item.asText() ?? throw missing(name)]];

  /** The numbers in the field `name`, or null when it is absent or `null`. */
  public static function optionalNumbers(source:JsonObject, name:String):Null<Array<Float>>
    return has(source, name) ? numbers(source, name) : null;

  /** The rows of numbers `value` holds; `name` is what a refusal calls it. */
  public static function tableOf(value:Null<JsonValue>, name:String):Array<Array<Float>>
    return [for (row in value?.asList() ?? throw missing(name)) numbersOf(row, name)];

  /** Whether the field `name` holds anything but `null`. */
  public static function has(source:JsonObject, name:String):Bool return switch source.field(name) {
    case null | JsonValue.Null: false;
    case _: true;
  };

  static function numbersOf(value:Null<JsonValue>, name:String):Array<Float>
    return [for (item in value?.asList() ?? throw missing(name)) item.asNumber() ?? throw missing(name)];

  static function missing(name:String):String return "Study input lacks " + name;
}
