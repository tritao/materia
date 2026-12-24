package machinekit.catalog;

/**
 * Where each supplier's prepared CAD library lives: deployment configuration, never saved in recipes. Each library
 * holds hash-addressed files under `cad/assets/<sha256>.step`.
 */
class SupplierLibraries {
  @:processWide("where tests and tools keep the library, one value written whole")
  static var vallderOverride:Null<String>;

  /** For tests and tools that prepare the library elsewhere. */
  public static function setVallderDirectory(path:String):Void {
    if (path == null || path.length == 0) throw "Vallder library directory is empty";
    vallderOverride = path;
  }

  /** `MATERIA_VALLDER_ROOT`, else build/suppliers/vallder in the repository (`RepositoryRoot`: `MATERIA_ROOT`, else found from the working directory). */
  public static function vallder():String {
    if (vallderOverride != null) return vallderOverride;
    return configured("MATERIA_VALLDER_ROOT", "build/suppliers/vallder");
  }

  /** `MATERIA_HZMOTION_ROOT`, else build/suppliers/hzmotion in the repository. */
  public static function hzmotion():String return configured("MATERIA_HZMOTION_ROOT", "build/suppliers/hzmotion");

  /** `MATERIA_ZEROERR_ROOT`, else build/suppliers/zeroerr in the repository. */
  public static function zeroerr():String return configured("MATERIA_ZEROERR_ROOT", "build/suppliers/zeroerr");

  /** `MATERIA_YUHENG_ROOT`, else build/suppliers/yuheng in the repository. Holds the maker's STEP files under their delivered names (`YuhengScaleCad`). */
  public static function yuheng():String return configured("MATERIA_YUHENG_ROOT", "build/suppliers/yuheng");

  /** `MATERIA_HG_REFERENCE`, else build/suppliers/vallder/hg-reference in the repository: the pinned HIWIN HG rails and carriages. */
  public static function hg():String return configured("MATERIA_HG_REFERENCE", "build/suppliers/vallder/hg-reference");

  /** The pinned file `sha256` in `library`. */
  public static function asset(library:String, sha256:String):String return library + "/cad/assets/" + sha256 + ".step";

  /** The directory of a library named as recorded documents name it (`vallder`, `hg`, `hzmotion`, `zeroerr`, `yuheng`). */
  public static function root(name:String):String return switch name {
    case "vallder": vallder();
    case "hg": hg();
    case "hzmotion": hzmotion();
    case "zeroerr": zeroerr();
    case "yuheng": yuheng();
    case _: throw 'Unknown supplier library "$name"';
  };

  /** Let recorded documents find their pinned assets (`cadkit.parametric.PinnedAssets`) in these libraries. */
  public static function installResolver():Void cadkit.parametric.PinnedAssets.setResolver((name,
    sha256) -> asset(root(name), sha256));

  static function configured(variable:String, relative:String):String {
    var value = (#if wasm (null:Null<String>) #else std.process.Environment.variable(variable) #end);
    if (value != null && value.length > 0) return value;
    return RepositoryRoot.path(relative);
  }
}
