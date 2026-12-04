package app;

import haxe.io.Path;
import sys.FileSystem;

/**
 * Files that ship in the Materia repository (examples, worker documents, animation assets), named by their path from the
 * repository root. The root is the nearest directory holding `materia.workspace.json` above the running program, so these
 * resolve the same whichever directory the app was started from. Paths the user types go through `LaunchPaths` instead.
 */
class RepositoryFiles {
  public static inline var MARKER = "materia.workspace.json";

  static var found:Null<String> = null;

  /** The repository root, or null when the program runs outside a checkout (an installed build). */
  public static function root():Null<String> {
    if (found == null) found = search(Path.directory(FileSystem.fullPath(Sys.programPath())));
    if (found == null) found = search(FileSystem.fullPath(Sys.getCwd()));
    return found;
  }

  /** `path` from the repository root; an absolute path, or any path outside a checkout, is returned as it is. */
  public static function resolve(path:String):String {
    if (Path.isAbsolute(path)) return path;
    var base = root();
    return base == null ? path : Path.join([base, path]);
  }

  public static function exists(path:String):Bool return FileSystem.exists(resolve(path));

  static function search(start:Null<String>):Null<String> {
    var directory = start;
    while (directory != null && directory != "") {
      if (FileSystem.exists(Path.join([directory, MARKER]))) return directory;
      var parent = Path.directory(directory);
      if (parent == directory) return null;
      directory = parent;
    }
    return null;
  }
}
