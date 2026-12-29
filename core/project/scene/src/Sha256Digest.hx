package materia.project.scene;

/** Checks for the lowercase hexadecimal SHA-256 digests used in project and script identities. */
class Sha256Digest {
  public static function isHex(value:Null<String>):Bool {
    if (value == null) return false;
    final bytes = value.utf8Bytes();
    if (bytes.length != 64) return false;
    for (index in 0...64) {
      final code = bytes.get(index);
      if (!((code >= "0".code && code <= "9".code) || (code >= "a".code && code <= "f".code))) return false;
    }
    return true;
  }
}
