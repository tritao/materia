import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Reads the fields of one JSON object. A required field that is absent, null or of another type throws, naming the
 * field; an `optional` one that is absent or null reads as null.
 */
class TendingRecordReader {
  final fields:JsonObject;
  final path:String;

  public function new(fields:JsonObject, path:String) {
    this.fields = fields;
    this.path = path;
  }

  /** The object JSON `text` holds; `name` is what failures call it. */
  public static function parse(text:String, name:String):TendingRecordReader
    return new TendingRecordReader(cadkit.parametric.DocumentCodec.parseJsonObject(text), name);

  public function text(name:String):String {
    var value = fields.string(name);
    return value == null ? invalid(name, "a string") : value;
  }

  public function optionalText(name:String):Null<String> return present(name) ? text(name) : null;

  public function flag(name:String):Bool {
    var value = fields.bool(name);
    return value == null ? invalid(name, "a boolean") : value;
  }

  public function optionalFlag(name:String):Null<Bool> return present(name) ? flag(name) : null;

  public function number(name:String):Float {
    var value = fields.number(name);
    return value == null ? invalid(name, "a number") : value;
  }

  public function optionalNumber(name:String):Null<Float> return present(name) ? number(name) : null;

  public function integer(name:String):Int {
    var value = fields.int(name);
    return value == null ? invalid(name, "an integer") : value;
  }

  public function optionalInteger(name:String):Null<Int> return present(name) ? integer(name) : null;

  public function texts(name:String):Array<String> return [for (item in items(name)) {
    var value = item.asText();
    value == null ? invalid(name, "an array of strings") : value;
  }];

  public function optionalTexts(name:String):Null<Array<String>> return present(name) ? texts(name) : null;

  public function integers(name:String):Array<Int> return [for (item in items(name)) {
    var value = item.asNumber();
    value == null || value != value.truncate() ? invalid(name, "an array of integers") : value.toInt();
  }];

  public function numbers(name:String):Array<Float> return [for (item in items(name)) coordinate(item, name)];

  /** An array of number arrays, such as joint-space samples. */
  public function samples(name:String):Array<Array<Float>> return [for (item in items(name)) {
    var row = item.asList();
    if (row == null) invalid(name, "an array of number arrays");
    else [for (value in row) coordinate(value, name)];
  }];

  public function optionalSamples(name:String):Null<Array<Array<Float>>> return present(name) ? samples(name) : null;

  public function record(name:String):TendingRecordReader {
    var value = fields.object(name);
    return value == null ? invalid(name, "an object") : new TendingRecordReader(value, '$path.$name');
  }

  public function optionalRecord(name:String):Null<TendingRecordReader> return present(name) ? record(name) : null;

  public function records(name:String):Array<TendingRecordReader> {
    var values = items(name);
    return [for (index in 0...values.length) {
      var value = values[index].asObject();
      if (value == null) invalid(name, "an array of objects");
      else new TendingRecordReader(value, '$path.$name[$index]');
    }];
  }

  public function frame(name:String):AssemblyFrame return record(name).asFrame();

  public function frames(name:String):Array<AssemblyFrame> return [for (item in records(name)) item.asFrame()];

  /** This object itself as a frame. */
  function asFrame():AssemblyFrame return new AssemblyFrame(number("x"), number("y"), number("z"), number("qx"),
    number("qy"), number("qz"), number("qw"));

  function present(name:String):Bool {
    var value = fields.field(name);
    return value != null && value != JsonValue.Null;
  }

  function items(name:String):Array<JsonValue> {
    var value = fields.array(name);
    return value == null ? invalid(name, "an array") : value;
  }

  function coordinate(item:JsonValue, name:String):Float {
    var value = item.asNumber();
    return value == null ? invalid(name, "numbers only") : value;
  }

  function invalid<T>(name:String, expected:String):T throw '$path needs $expected in "$name"';
}
