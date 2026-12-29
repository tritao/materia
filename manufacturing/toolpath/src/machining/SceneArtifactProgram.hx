package materia.toolpath.machining;

import materia.toolpath.machining.SceneMachining.SceneArtifactMachining;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.text.StringBuilder;

/** Program dependencies stay outside the bounded geometry metadata section. */
class SceneArtifactProgram {
  public static inline final MAX_BYTES = 64000000;

  public static function validate(job:SceneArtifactMachining):Void {
    if ((job.program
      == null) == (job.programFile == null)) {
      throw "Machining job needs exactly one of program and programFile";
    }
    if (job.programFile != null) {
      final path = job.programFile;
      final pathBytes = path.utf8Bytes();
      if (pathBytes.length == 0 || pathBytes.length > 1024
        || path.contains("\\") || path.contains(":")) {
        throw "Invalid relative machining program path";
      }
      for (i in 0...pathBytes.length) {
        if (pathBytes.get(i) < 32) throw "Invalid relative machining program path";
      }
      for (segment in path.split("/")) {
        if (segment == ""
          || segment == "." || segment == "..") {
          throw "Invalid relative machining program path";
        }
      }
      final sha = job.programSha256;
      if (sha == null || !isLowerHexSha256(sha))
        throw "External machining program needs its SHA-256";
    } else if (job.programSha256 != null) throw "Inline program cannot declare an external digest";
  }

  static function isLowerHexSha256(text:String):Bool {
    final bytes = text.utf8Bytes();
    if (bytes.length != 64) return false;
    for (i in 0...64) {
      final b = bytes.get(i);
      final isDigit = b >= "0".code && b <= "9".code;
      final isHexLower = b >= "a".code && b <= "f".code;
      if (!isDigit && !isHexLower) return false;
    }
    return true;
  }

  public static function digest(bytes:Bytes):String {
    final hash = Sha256.digest(bytes);
    final result = StringBuilder();
    final digits = "0123456789abcdef".utf8Bytes();
    for (i in 0...hash.length) {
      final value = hash.get(i);
      result.appendChar(digits.get(value >> 4));
      result.appendChar(digits.get(value & 15));
    }
    return result.toString();
  }

  public static function resolve(job:SceneArtifactMachining, ?read:(String) -> Bytes):String {
    validate(job);
    if (job.program != null) return job.program;
    if (read == null) throw "No reader for external machining program";
    final programFile = job.programFile;
    if (programFile == null) throw "Missing machining program file";
    final bytes = read(programFile);
    if (bytes == null || bytes.length > MAX_BYTES) throw "Machining program is missing or too large";
    if (digest(bytes) != job.programSha256) throw "Machining program SHA-256 mismatch";
    return bytes.toString();
  }
}
