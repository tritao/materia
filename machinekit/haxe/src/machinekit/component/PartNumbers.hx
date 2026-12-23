package machinekit.component;


import std.text.StringBuilder;
/** Compact geometry identities; human role text and exact defining inputs have separate jobs. */
class PartNumbers {
  public static function geometry(family:String, role:String, definingKey:String):String {
    if (definingKey == null || definingKey.length == 0) throw "A geometry number needs defining inputs";
    var prefix = token(family);
    var purpose = token(role);
    var available = PartNumberLint.MAX_LENGTH - prefix.length - 10;
    if (available < 1) throw "Part-number family leaves no room for a role";
    if (purpose.length > available) purpose = purpose.substr(0, available);
    while (purpose.endsWith("-")) purpose = purpose.substr(0, purpose.length - 1);
    if (purpose.length == 0) throw "Part-number role must not be empty";
    return prefix + "-" + purpose + "-"
      + std.crypto.Sha256.digest(std.bytes.Bytes.ofString(definingKey)).toHex().substr(0, 8).toUpperCase();
  }

  /**
   * A readable number composed from its inputs when it fits; otherwise as much of its start as fits, then a hash of the
   * whole readable number, so two numbers that differed still differ.
   */
  public static function bounded(readable:String):String {
    if (readable.length <= PartNumberLint.MAX_LENGTH) return readable;
    var start = readable.substr(0, PartNumberLint.MAX_LENGTH - 9);
    while (start.endsWith("-")) start = start.substr(0, start.length - 1);
    return start + "-" + std.crypto.Sha256.digest(std.bytes.Bytes.ofString(readable)).toHex().substr(0,
      8).toUpperCase();
  }

  /** Canonical records of defining scalar inputs; binary64 numbers never use display rounding. */
  public static function exactKey(value:Dynamic):String {
    if (value == null) return "n";
    if ((value is std.json.JsonValue)) return exactJsonKey(cast(value, std.json.JsonValue));
    if ((value is String)) {
      var text = cast(value, String);
      return "s" + text.length + ":" + text;
    }
    if ((value is Bool)) return value ? "b1" : "b0";
    if ((value is Int) || (value is Float)) {
      var number:Float = value;
      return "f" + ComponentNumberKey.encode(number) + ";";
    }
    if ((value is Array)) {
      var items = (cast value:Array<Dynamic>);
      return "a[" + items.map(exactKey).join("") + "]";
    }
    return exactJsonKey(materia.project.CanonicalJson.toJsonValue(value));
  }

  static function exactJsonKey(value:std.json.JsonValue):String return switch value {
    case Null:
      "n";
    case Text(text):
      "s" + text.length + ":" + text;
    case Bool(flag):
      flag ? "b1" : "b0";
    case Integer(number):
      "f" + ComponentNumberKey.encode(number.toFloat()) + ";";
    case Number(number):
      "f" + ComponentNumberKey.encode(number) + ";";
    case List(items):
      "a[" + items.map(exactJsonKey).join("") + "]";
    case Object(obj):
      var entries = [for (entry in obj) if (entry.value != std.json.JsonValue.Null) entry];
      entries.sort((a, b) -> std.Comparison.compare(a.name, b.name));
      "o{" + [for (entry in entries) exactKey(entry.name) + exactJsonKey(entry.value)].join("") + "}";
  };

  static function token(text:String):String {
    if (text == null || text.length == 0) throw "Part-number family and role must not be empty";
    var result = new StringBuilder();
    var separator = false;
    for (index in 0...text.length) {
      var c = text.charAt(index).toUpperCase();
      var code = c.charCodeAt(0);
      if ((code >= 65 && code <= 90) || (code >= 48 && code <= 57)) {
        if (separator && result.length > 0) result.append("-");
        result.append(c);
        separator = false;
      } else separator = true;
    }
    var value = result.toString();
    if (value.length == 0) throw "Part-number family and role need letters or digits";
    return value;
  }
}
