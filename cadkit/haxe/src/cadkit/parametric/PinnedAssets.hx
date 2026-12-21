package cadkit.parametric;


import cadkit.Shape;
import std.text.StringBuilder;

/**
 * Where a document's pinned assets (`PinnedAssetFeature`) are found. A document names an asset by its library and the
 * SHA-256 of its file, never by a path or by its contents; the program that evaluates documents says where each library
 * lives (`setResolver`). A file is read once per process, checked against its digest, and every evaluation gets its own
 * copy of the shape.
 */
class PinnedAssets {
  static var resolver:Null<String->String->String> = null;
  static final loaded:Map<String, Shape> = new Map();
  static final lock = new std.thread.Mutex();

  /** Install how a library and digest become a file path (the host's supplier libraries). */
  public static function setResolver(resolve:String->String->String):Void resolver = resolve;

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
    try {
      var shape = loaded.get(file);
      if (shape == null) {
        shape = read(file, sha256);
        loaded.set(file, shape);
      }
      var copy = shape.cloneShape();
      lock.release();
      return copy;
    } catch (error:Dynamic) {
      lock.release();
      throw error;
    }
  }

  static function read(file:String, sha256:String):Shape {
    if (!std.fs.Files.metadata(file).isOk()) throw new ParametricError('pinned asset $sha256 is missing: $file');
    var digest = std.crypto.Sha256.digest(std.fs.Files.read(file).unwrap()), hex = new StringBuilder();
    for (i in 0...digest.length) hex.append(StringTools.hex(digest.get(i), 2).toLowerCase());
    if (hex.toString() != sha256) throw new ParametricError('pinned asset $file does not match its digest $sha256');
    var shape = Shape.importStep(file);
    if (shape.subshapeCount(CadKit.ShapeKind.Solid) == 0 || CadKit.shapeValidChecked(shape.borrowHandle()) == 0) {
      shape.close();
      throw new ParametricError('pinned asset $sha256 has no valid solid');
    }
    return shape;
  }
}
