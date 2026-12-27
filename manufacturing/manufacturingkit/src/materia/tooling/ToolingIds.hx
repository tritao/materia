package materia.tooling;

import std.crypto.Sha256;
/** IDs share one ASCII vocabulary across source and generated tooling records. */
class ToolingIds {
  public static function validate(value:String):Void {
    if (value == null || value == "" || value.byteLength() > 128) throw "Invalid tooling identifier";
    for (code in value.codePoints()) {
      final ok = (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
        || (code >= 48 && code <= 57) || code == 95 || code == 45;
      if (!ok) throw "Invalid tooling identifier";
    }
  }

  /** Reserve suffix space without losing source identity when an ID is long. */
  public static function derive(prefix:String, source:String, suffix:String = ""):String {
    validate(source);
    var result = prefix + source + suffix;
    final bytes = result.utf8Bytes();
    if (bytes.length > 128) {
      result = result.slice(result.startIndex(),
        bytes.textIndex(63)) + "-" + Sha256.digest(std.bytes.Bytes.ofString(result)).toHex();
    }
    validate(result);
    return result;
  }
}
