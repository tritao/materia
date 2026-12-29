package materia.machine.catalog;

import std.fs.Files;
import std.fs.Path;
#if !wasm
import std.process.Environment;
#end

/**
 * Where the repository is, for data that lives in the checkout (`build/suppliers`) and must be found from any working directory:
 * a program runs with its project's directory as its working directory (the editor runs a generated artifact in its example
 * directory), which is not the repository root. `MATERIA_ROOT` wins. Otherwise the root is the nearest directory above the program
 * that holds `manufacturing/machine/src`, so a program built in a checkout uses that checkout's tools and data wherever it is started;
 * else the nearest above the working directory (a generated artifact runs from a temporary directory).
 */
class RepositoryRoot {
  /** A directory is the repository root when it holds this one. */
  public static final marker = "manufacturing/machine/src";

  #if !wasm
  /** The program's path resolved as it starts: a relative one no longer names the program once the working directory moves. */
  static final program = absolute(Environment.programPath());
  #end

  @:processWide("the search of the running program's checkout, written whole; every thread finds alike")
  static var searched:Null<SearchedRoot>;

  /** The root, or null when `MATERIA_ROOT` is unset and no directory above the program or the working directory holds the marker. */
  public static function find():Null<String> {
    #if wasm
    // A browser guest has no checkout, environment or program path: data is found relative to its files.
    return null;
    #else
    final configured = Environment.variable("MATERIA_ROOT");
    if (configured != null && configured != "") return configured;
    var known = searched;
    if (known == null) {
      final directory = program.parent();
      final root = directory == null ? null : search(directory.toString());
      known = SearchedRoot(root ?? search(Files.workingDirectory().toString()));
      searched = known;
    }
    return known.root;
    #end
  }

  /** `relative` inside the repository, else `relative` itself (found from the working directory as before). */
  public static function path(relative:String):String {
    final root = find();
    return root == null ? relative : root + "/" + relative;
  }

  /** The nearest directory at or above `start` that holds the marker, else null; an empty or null start finds nothing. */
  public static function search(start:Null<String>):Null<String> {
    if (start == null || start == "") return null;
    var directory:Null<Path> = absolute(start);
    while (directory != null) {
      switch Files.metadata(directory.join(marker)) {
        case Ok(metadata) if (metadata.isDirectory()): return directory.toString();
        case _:
      }
      directory = directory.parent();
    }
    return null;
  }

  static function absolute(path:Path):Path return path.isAbsolute() ? path : Files.workingDirectory().join(path);

  /** For tests: forget the cached search. */
  public static function reset():Void {
    searched = null;
  }
}

/** A finished search: `root` is null when it found no checkout. */
private class SearchedRoot {
  public function new(public final root:Null<String>) {}
}
