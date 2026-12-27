package cadkit.parametric;

import cadkit.Shape;
import materia.project.FileAccess;
import std.text.StringBuilder;

/**
 * Where a document's pinned assets (`PinnedAssetFeature`) are found. A document names an asset by its library and the
 * SHA-256 of its file, never by a path or by its contents; the program that evaluates documents says where each library
 * lives (`setResolver`). A file is read once per process, checked against its digest, and every evaluation gets its own
 * copy of the shape.
 */
class PinnedAssets {
  @:processWide("where the host keeps its libraries, one function replaced whole")
  static var resolver:Null<(String, String) -> String> = null;
  @:processWide("shapes of files named by their digest, under lock and handed out as copies")
  static final loaded:Map<String, Shape> = new Map();
  @:processWide("guards loaded")
  static final lock = new std.thread.Mutex();

  /** Install how a library and digest become a file path (the host's supplier libraries). */
  public static function setResolver(resolve:(String, String) -> String):Void resolver = resolve;

  /** The file of `sha256` in `library`. */
  public static function path(library:String, sha256:String):String {
    var resolve = resolver;
    if (resolve == null)
      throw new ParametricError('no resolver for pinned assets: cannot find "$library" asset $sha256');
    return resolve(library, sha256);
  }

  /** A new owned copy of the asset's shape, read from its file once and checked against its digest. */
  public static function shape(library:String, sha256:String):Shape {
    var file = path(library, sha256);
    lock.acquire();
    defer lock.release();
    var shape = loaded.get(file);
    if (shape == null) {
      shape = read(file, sha256);
      loaded.set(file, shape);
    }
    var copy = shape.cloneShape();
    return copy;
  }

  static function read(file:String, sha256:String):Shape {
    if (!std.fs.Files.metadata(file).isOk()) throw new ParametricError('pinned asset $sha256 is missing: $file');
    var digest = std.crypto.Sha256.digest(FileAccess.read(file)), hex = new StringBuilder();
    for (i in 0...digest.length) hex.append(std.text.Format.hex(digest.get(i), 2));
    if (hex.toString() != sha256) throw new ParametricError('pinned asset $file does not match its digest $sha256');
    var shape = Shape.importStep(file);
    try {
      if (shape.subshapeCount(CadKit.ShapeKind.Solid) == 0 || CadKit.shapeValidChecked(shape.borrowHandle()) == 0)
        throw new ParametricError('pinned asset $sha256 has no valid solid');
      return shape;
    } catch (error:Exception) {
      shape.close();
      throw error;
    }
  }
}
