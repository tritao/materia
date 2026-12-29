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
    if (path == null || path == "") throw "Vallder library directory is empty";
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

  /** `MATERIA_ZPP_ROOT`, else build/suppliers/zppcnc in the repository. */
  public static function zpp():String return configured("MATERIA_ZPP_ROOT", "build/suppliers/zppcnc");

  /** `MATERIA_EXTRUSION_HARDWARE_ROOT`, else build/extrusion-supplier-research in the repository. */
  public static function extrusionHardware():String
    return configured("MATERIA_EXTRUSION_HARDWARE_ROOT", "build/extrusion-supplier-research");

  /** `MATERIA_DH_GRIPPER_ROOT`, else manufacturing/machinekit/examples/dh-gripper in the repository. */
  public static function dhGripper():String
    return configured("MATERIA_DH_GRIPPER_ROOT", "manufacturing/machinekit/examples/dh-gripper");

  /** The pinned file `sha256` in `library`. */
  public static function asset(library:String, sha256:String):String return library + "/cad/assets/" + sha256 + ".step";

  /** The directory of a named supplier library (`vallder`, `hg`, `hzmotion`, `zeroerr`, `yuheng`, `zpp`, `extrusion-hardware`, `dh-gripper`). */
  public static function root(name:String):String return switch name {
    case "vallder": vallder();
    case "hg": hg();
    case "hzmotion": hzmotion();
    case "zeroerr": zeroerr();
    case "yuheng": yuheng();
    case "zpp": zpp();
    case "extrusion-hardware": extrusionHardware();
    case "dh-gripper": dhGripper();
    case _: throw 'Unknown supplier library "$name"';
  };

  /** True when `directory` exists on disk and is a directory. */
  public static function hasDirectory(directory:String):Bool {
    return switch std.fs.Files.metadata(directory) {
      case Ok(meta): meta.isDirectory();
      case Err(_): false;
    };
  }

  /** True when the named supplier library root exists on disk. */
  public static function isInstalled(name:String):Bool return hasDirectory(root(name));

  /** Explicit `AssetStore` resolving supplier library assets (`<root(library)>/cad/assets/<sha256>.step`). */
  public static function assetStore():materia.cad.parametric.AssetStore {
    return materia.cad.parametric.AssetStore.fromResolver((name, sha256, _fmt) -> {
      try {
        Ok(asset(root(name), sha256));
      } catch (e:Exception) {
        Err(e.message);
      }
    });
  }

  static function configured(variable:String, relative:String):String {
    final value = (#if wasm (null:Null<String>) #else std.process.Environment.variable(variable) #end);
    if (value != null && value != "") return value;
    return RepositoryRoot.path(relative);
  }
}
