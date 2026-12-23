package materia.project;

import std.bytes.Bytes;
import std.fs.Entry;
import std.fs.Files;
import std.fs.Path;

/** File operations whose failure the caller does not handle: each throws, naming the path and the reason. */
class FileAccess {
  public static function read(path:Path):Bytes return switch Files.read(path) {
    case Ok(content): content;
    case Err(error): throw new Exception('Could not read $path: ${error.describe()}');
  };

  public static function readText(path:Path):String return switch Files.readText(path) {
    case Ok(text): text;
    case Err(error): throw new Exception('Could not read $path: ${error.describe()}');
  };

  public static function write(path:Path, content:Bytes):Void
    switch Files.write(path, content) {
      case Ok(_):
      case Err(error): throw new Exception('Could not write $path: ${error.describe()}');
    }

  public static function writeText(path:Path, text:String):Void
    switch Files.writeText(path, text) {
      case Ok(_):
      case Err(error): throw new Exception('Could not write $path: ${error.describe()}');
    }

  public static function createDirectory(path:Path):Void
    switch Files.createDirectory(path) {
      case Ok(_):
      case Err(error): throw new Exception('Could not create directory $path: ${error.describe()}');
    }

  /** The entries of the directory `path`. */
  public static function list(path:Path):Array<Entry> return switch Files.list(path) {
    case Ok(entries): entries;
    case Err(error): throw new Exception('Could not list $path: ${error.describe()}');
  };

  /** The absolute path of the existing `path`, with its links resolved. */
  public static function canonical(path:Path):Path return switch Files.canonical(path) {
    case Ok(resolved): resolved;
    case Err(error): throw new Exception('Could not resolve $path: ${error.describe()}');
  };
}
