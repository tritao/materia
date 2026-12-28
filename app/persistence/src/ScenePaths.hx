package app.persistence;

import std.fs.Files;
import std.fs.Path;

/** Resolves the file names in and of scene documents. */
class ScenePaths {
  /** Whether `path` points to a prebuilt `.mtrg` binary artifact rather than a source project. */
  public static function isPrebuilt(path:String):Bool return path.toLowerCase().endsWith(".mtrg");

  /** The file that a scene document at `absolute` calls `reference`. */
  public static function referenced(absolute:String, reference:String):String {
    if (Path.of(reference).isAbsolute()) return reference;
    final parent = Path.of(absolute).parent();
    return parent == null ? reference : parent.join(reference).toString();
  }

  /** An absolute path for the name the user gave, which need not exist yet. */
  public static function checked(value:String):String {
    if (value.trim() == "" || SceneCodec.containsNul(value)) throw "Choose a valid scene filename";
    // fullPath/realpath requires an existing destination; Save As does not.
    return Path.of(value).isAbsolute() ? value : Files.workingDirectory().toString() + "/" + value;
  }
}
