package materia.project;

import std.fs.Files;
import std.fs.Path;

/**
 * Paths given on a program's command line mean the directory the user started it from. `haxeon run` runs a program with its
 * project's directory as the working directory and tells it where the user was in `HAXEON_INVOKED_FROM`; a program started any
 * other way has no such variable, and its working directory is where it was started.
 */
class LaunchPaths {
  public static final variable = "HAXEON_INVOKED_FROM";

  /** The directory the user started the program from. */
  public static function invokedFrom():String {
    var value = (#if wasm (null:Null<String>) #else std.process.Environment.variable(variable) #end);
    return value != null && value != "" ? value : std.fs.Files.workingDirectory().toString();
  }

  /** Lexically normalizes `path`, collapsing `.` and `..` segments without touching the filesystem. */
  public static function normalize(path:String):String {
    var normalized = Path.of(path).toString();
    var absolute = normalized.startsWith("/");
    var stack:Array<String> = [];
    for (part in normalized.split("/")) {
      if (part == "" || part == ".") continue;
      if (part == "..") {
        if (stack.length > 0 && stack[stack.length - 1] != "..") stack.pop();
        else if (!absolute) stack.push("..");
      } else stack.push(part);
    }
    var joined = stack.join("/");
    return absolute ? "/" + joined : (joined == "" ? "." : joined);
  }

  /** `path` as an absolute, normalised path, taking a relative one from the start directory. A path that does not exist still resolves. */
  public static function resolve(path:Null<String>):String {
    if (path == null || path == "") return "";
    var absolute = Path.of(path).isAbsolute() ? path : Path.of(invokedFrom()).join(path).toString();
    var result = normalize(absolute);
    while (result != "/" && result.endsWith("/")) result = result.slice(result.startIndex(),
      result.indexBefore(result.endIndex()));
    return result;
  }

  /** The real path of `path` when it exists, else what `resolve` gives: never null, so a message about a missing file can name it. */
  public static function existing(path:Null<String>):String {
    var resolved = resolve(path);
    if (resolved == "" || !Files.metadata(resolved).isOk()) return resolved;
    return FileAccess.canonical(resolved).toString();
  }
}
