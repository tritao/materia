package machinekit.component;


import std.text.StringBuilder;
/** Compact geometry identities; human role text and exact defining inputs have separate jobs. */
class PartNumbers {
  public static function geometry(family:String, role:String, definingKey:String):String {
    if (definingKey == null || definingKey == "") throw "A geometry number needs defining inputs";
    var prefix = token(family);
    var purpose = token(role);
    var available = PartNumberLint.MAX_LENGTH - prefix.byteLength() - 10;
    if (available < 1) throw "Part-number family leaves no room for a role";
    purpose = takePrefix(purpose, available);
    while (purpose.endsWith("-")) purpose = purpose.slice(purpose.startIndex(),
      purpose.indexBefore(purpose.endIndex()));
    if (purpose == "") throw "Part-number role must not be empty";
    var digest = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(definingKey)).toHex();
    return prefix + "-" + purpose + "-"
      + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(8)).toUpperCase();
  }

  /**
   * A readable number composed from its inputs when it fits; otherwise as much of its start as fits, then a hash of the
   * whole readable number, so two numbers that differed still differ.
   */
  public static function bounded(readable:String):String {
    if (readable.byteLength() <= PartNumberLint.MAX_LENGTH) return readable;
    var start = takePrefix(readable, PartNumberLint.MAX_LENGTH - 9);
    while (start.endsWith("-")) start = start.slice(start.startIndex(), start.indexBefore(start.endIndex()));
    var digest = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(readable)).toHex();
    return start + "-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(8)).toUpperCase();
  }

  /** Canonical records of defining scalar inputs; binary64 numbers never use display rounding. */
  public static function exactKey(value:Null<Any>):String {
    if (value == null) return "n";
    if (value is std.json.JsonValue) return exactJsonKey(value);
    final text = value as? String;
    if (text != null) {
      return "s" + text.byteLength() + ":" + text;
    }
    if (value is Bool) return value ? "b1" : "b0";
    if (value is Float) {
      return "f" + ComponentNumberKey.encode(value) + ";";
    }
    final items = value as? Array;
    if (items != null) {
      return "a[" + [for (item in items) exactKey(item)].join("") + "]";
    }
    return exactJsonKey(materia.project.CanonicalJson.toJsonValue(value));
  }

  static function exactJsonKey(value:std.json.JsonValue):String return switch value {
    case Null:
      "n";
    case Text(text):
      "s" + text.byteLength() + ":" + text;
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

  static function takePrefix(text:String, maxBytes:Int):String {
    var bytes = text.utf8Bytes();
    if (bytes.length <= maxBytes) return text;
    var cut = maxBytes;
    while (cut > 0 && (bytes.get(cut) & 0xc0) == 0x80) cut--;
    return text.slice(text.startIndex(), bytes.textIndex(cut));
  }

  static function token(text:String):String {
    if (text == null || text == "") throw "Part-number family and role must not be empty";
    var result = new StringBuilder();
    var separator = false;
    for (code in text.toUpperCase().codePoints()) {
      if ((code >= 65 && code <= 90) || (code >= 48 && code <= 57)) {
        if (separator && result.length > 0) result.append("-");
        result.appendChar(code);
        separator = false;
      } else separator = true;
    }
    var value = result.toString();
    if (value == "") throw "Part-number family and role need letters or digits";
    return value;
  }
}
