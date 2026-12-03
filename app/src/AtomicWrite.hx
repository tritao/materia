package app;

import haxe.io.Bytes;
import std.fs.Files;

/** Replaces a file's whole content at once, so a reader sees the old file or the new one; a failure throws its reason. */
class AtomicWrite {
  public static function bytes(path:String, content:Bytes):Void
    switch Files.writeAtomic(path, content) {
      case Ok(_):
      case Err(error): throw 'Could not write $path: $error';
    }

  public static function text(path:String, content:String):Void bytes(path, Bytes.ofString(content));
}
