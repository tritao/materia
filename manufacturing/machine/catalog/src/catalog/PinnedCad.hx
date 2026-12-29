package materia.machine.catalog;

import materia.project.FileAccess;
import std.text.StringBuilder;
/** Reviewed supplier CAD files pinned by content: geometry loads only a file whose SHA-256 matches its review. */
class PinnedCad {
  /** Lower-case hex SHA-256 of the file at `path`. */
  public static function sha256(path:String):String {
    final digest = std.crypto.Sha256.digest(FileAccess.read(path));
    final hex = StringBuilder();
    for (i in 0...digest.length) hex.append(std.text.Format.hex(digest.get(i), 2));
    return hex.toString();
  }

  /** `path`, once it exists and matches `digest`; `prepare` says how to fetch it. */
  public static function require(path:String, digest:String, prepare:String):String {
    if (!std.fs.Files.metadata(path).isOk()) throw 'Missing pinned CAD $path; run $prepare';
    if (sha256(path) != digest) throw 'Unreviewed CAD $path: its digest differs from the pinned reference';
    return path;
  }
}
