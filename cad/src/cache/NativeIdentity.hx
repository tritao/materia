package materia.cad.cache;

import materia.cad.Shape;
import materia.project.FileAccess;
import std.build.CodeIdentity;
import std.thread.Once;

/**
 * The native build a stored CadKit result came from, as one text for the key of every persistent cache: the content hash of the
 * loaded CadKit library, the identity stamp of the OCCT install the loaded OCCT libraries came from (`occt.identity` above its
 * libraries, written by `cad/scripts/build-occt-prefix.sh`) and the naming-scheme version. Null when either cannot be
 * found, which turns the persistent tiers off, with a line on stderr that names what is missing.
 */
class NativeIdentity {
  /** The file in an OCCT install that identifies its build. */
  public static inline final OCCT_STAMP = "occt.identity";

  static final value = Once<Null<String>>();

  public static function get():Null<String> return value.get(compute);

  static function compute():Null<String> {
    // The first CadKit call loads the native library and with it OCCT's, so make it before asking what is loaded.
    Shape.occtVersion();
    final cadkit = CodeIdentity.loadedLibrariesContent("libcadkit");
    if (cadkit == null) return off("the loaded CadKit library could not be identified");
    final stamps:Array<String> = [];
    for (library in occtLibraries()) {
      final stamp = findStamp(library);
      if (stamp == null) return off("the OCCT install of " + library + " has no " + OCCT_STAMP);
      if (stamps.contains(stamp)) continue;
      stamps.push(stamp);
    }
    if (stamps.length == 0) return off("no OCCT library is loaded");
    std.Comparison.sort(stamps);
    return "cadkit:" + cadkit + "|occt:"
      + [for (stamp in stamps) FileAccess.readText(stamp).trim()].join("+")
      + "|naming:"
      + Shape.namingScheme();
  }

  /**
   * The loaded OCCT libraries: `libTK*` on Linux and macOS, `TK*.dll` on Windows, which has no `lib` prefix. The second
   * search is limited to DLLs so that an unrelated library starting with `TK` does not count as OCCT.
   */
  static function occtLibraries():Array<String> {
    final prefixed = CodeIdentity.mappedLibraries("libTK");
    if (prefixed.length > 0) return prefixed;
    return [
      for (library in CodeIdentity.mappedLibraries("TK"))
        if (library.toLowerCase().endsWith(".dll")) library
    ];
  }

  /**
   * The stamp of the install that `library` is in: the nearest one up to four directories above it, which reaches the
   * prefix from `lib/` (Linux, macOS), `bin/` and `win64/vc14/bin/` (Windows).
   */
  static function findStamp(library:String):Null<String> {
    var directory = std.fs.Path.of(library).parent();
    for (_ in 0...4) {
      final current = directory;
      if (current == null) break;
      final stamp = current.join(OCCT_STAMP).toString();
      if (std.fs.Files.metadata(stamp).isOk()) return stamp;
      directory = current.parent();
    }
    return null;
  }

  static function off(reason:String):Null<String> {
    _ = std.io.Stdio.stderr().writeText("kernel cache off: no native identity (" + reason + ")\n");
    return null;
  }
}
