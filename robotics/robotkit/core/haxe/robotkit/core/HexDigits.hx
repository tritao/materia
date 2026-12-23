package robotkit.core;

/** Fixed-length hexadecimal identities: SHA-256 digests (64 digits) and controller ids (32). */
class HexDigits {
  /** Whether `text` is exactly `length` hexadecimal digits, of either case. */
  public static function matches(text:String, length:Int):Bool return isLower(text.toLowerCase(), length);

  /** Whether `text` is exactly `length` hexadecimal digits, with no capital letters. */
  public static function isLower(text:String, length:Int):Bool {
    if (text.length != length) return false;
    for (i in 0...length) if (!"0123456789abcdef".contains(text.charAt(i))) return false;
    return true;
  }
}
