package cadkit.cache;

import cadkit.Shape;
import materia.project.FileAccess;
import std.build.CodeIdentity;

/**
 * The native build a stored CadKit result came from, as one text for the key of every persistent cache: the content hash of the
 * loaded CadKit library, the identity stamp of the OCCT install the loaded OCCT libraries came from (`occt.identity` beside its
 * `lib` directory, written by `cadkit/scripts/build-occt-prefix.sh`) and the naming-scheme version. Null when either cannot be
 * found, which turns the persistent tiers off, with a line on stderr that names what is missing.
 */
class NativeIdentity {
  /** The file in an OCCT install that identifies its build. */
  public static inline var OCCT_STAMP = "occt.identity";

  @:processWide("set once value is, which every thread computes alike")
  static var resolved = false;
  @:processWide("the identity of the loaded native libraries, which cannot change")
  static var value:Null<String>;

  public static function get():Null<String> {
    if (!resolved) {
      // The flag goes last: another thread that sees it set must also see the value.
      value = compute();
      resolved = true;
    }
    return value;
  }

  static function compute():Null<String> {
    // The first CadKit call loads the native library and with it OCCT's, so make it before asking what is loaded.
    Shape.occtVersion();
    var cadkit = CodeIdentity.loadedLibrariesContent("libcadkit");
    if (cadkit == null) return off("the loaded CadKit library could not be identified");
    var stamps:Array<String> = [];
    for (library in CodeIdentity.mappedLibraries("libTK")) {
      var stamp = std.fs.Path.of(({var _p = std.fs.Path.of(({var _p = std.fs.Path.of(library).parent();
      _p == null ? "" : _p.toString();
      })).parent();
      _p == null ? "" : _p.toString();
      })).join(OCCT_STAMP).toString();
      if (stamps.indexOf(stamp) >= 0) continue;
      if (!std.fs.Files.metadata(stamp).isOk())
        return off("the OCCT install has no " + OCCT_STAMP + " (" + stamp + ")");
      stamps.push(stamp);
    }
    if (stamps.length == 0) return off("no OCCT library is loaded");
    std.Comparison.sort(stamps);
    return "cadkit:" + cadkit + "|occt:"
      + [for (stamp in stamps) FileAccess.readText(stamp).trim()].join("+")
      + "|naming:"
      + Shape.namingScheme();
  }

  static function off(reason:String):Null<String> {
    _ = std.io.Stdio.stderr().writeText("kernel cache off: no native identity (" + reason + ")\n");
    return null;
  }
}
