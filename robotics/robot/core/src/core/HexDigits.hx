package materia.robot.core;

/** Fixed-length hexadecimal identities: SHA-256 digests (64 digits) and controller ids (32). */
class HexDigits {
  /** Whether `text` is exactly `length` hexadecimal digits, of either case. */
  public static function matches(text:String, length:Int):Bool return isLower(text.toLowerCase(), length);

  /** Whether `text` is exactly `length` hexadecimal digits, with no capital letters. */
  public static function isLower(text:String, length:Int):Bool {
    final bytes = text.utf8Bytes();
    if (bytes.length != length) return false;
    for (i in 0...length) {
      final code = bytes.get(i);
      if (!((code >= "0".code && code <= "9".code) || (code >= "a".code && code <= "f".code))) return false;
    }
    return true;
  }
}
