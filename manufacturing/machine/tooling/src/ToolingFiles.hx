package materia.machine.tooling;

import materia.project.FileAccess;

/** Generated output trees also work in fresh checkouts with no prior tooling build. */
class ToolingFiles {
  public static function directory(path:String):Void {
    if (std.fs.Files.metadata(path).isOk()) {
      if (!(switch std.fs.Files.metadata(path) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) {
        throw "Tooling output path is not a directory: " + path;
      }
      return;
    }
    final parent = ({final _p = std.fs.Path.of(path).parent();
    _p?.toString() ?? "";
    });
    if (parent != "" && parent != path) directory(parent);
    FileAccess.createDirectory(path);
    if (!std.fs.Files.metadata(path).isOk()
      || !(switch std.fs.Files.metadata(path) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) {
      throw "Could not create tooling output directory: " + path;
    }
  }
}
