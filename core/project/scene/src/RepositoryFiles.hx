package materia.project.scene;

import materia.project.FileAccess;

/**
 * Files that ship in the Materia repository (examples, worker documents, animation assets), named by their path from the
 * repository root. The root is the nearest directory holding `materia.workspace.toml` above the running program, so these
 * resolve the same whichever directory the app was started from. Paths the user types go through `LaunchPaths` instead.
 */
class RepositoryFiles {
  public static inline final MARKER = "materia.workspace.toml";

  @:processWide("the checkout the program runs from, which every thread finds alike")
  static var found:Null<String> = null;

  /** The repository root, or null when the program runs outside a checkout (an installed build). */
  public static function root():Null<String> {
    #if !wasm
    if (found == null) {
      found =
        search(FileAccess.canonical(std.process.Environment.programPath().toString()).parent()?.toString() ?? "");
    }
    #end
    if (found == null) {
      found =
        search(FileAccess.canonical(std.fs.Files.workingDirectory().toString()).toString());
    }
    return found;
  }

  /** `path` from the repository root; an absolute path, or any path outside a checkout, is returned as it is. */
  public static function resolve(path:String):String {
    if (std.fs.Path.of(path).isAbsolute()) return path;
    final base = root();
    return base == null ? path : std.fs.Path.of(base).join(path).toString();
  }

  public static function exists(path:String):Bool return std.fs.Files.metadata(resolve(path)).isOk();

  static function search(start:Null<String>):Null<String> {
    var directory = start;
    while (directory != null && directory != "") {
      if (std.fs.Files.metadata(std.fs.Path.of(directory).join(MARKER).toString()).isOk()) return directory;
      final parent = ({final _p = std.fs.Path.of(directory).parent();
      _p?.toString() ?? "";
      });
      if (parent == directory) return null;
      directory = parent;
    }
    return null;
  }
}
