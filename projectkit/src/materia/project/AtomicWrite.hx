package materia.project;

import std.bytes.Bytes;
import std.fs.Files;

/** Whole-file writes a reader sees all or nothing of; a failure throws its reason. */
class AtomicWrite {
  /** Replaces the file `path` with `content` at once: a reader sees the old file or the new one. */
  public static function bytes(path:String, content:Bytes):Void
    switch Files.writeAtomic(path, content) {
      case Ok(_):
      case Err(error): throw 'Could not write $path: $error';
    }

  public static function text(path:String, content:String):Void bytes(path, Bytes.ofString(content));

  /** Creates the file `path` holding `content`; throws when anything is already there, which is left as it was. */
  public static function create(path:String, content:String):Void
    switch Files.create(path, Bytes.ofString(content)) {
      case Ok(_):
      case Err(error): throw 'Could not create $path: $error';
    }
}
