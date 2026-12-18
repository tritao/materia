import cadkit.Shape;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.PinnedAssets;
import cadkit.parametric.recording.DocumentBuilder;

/** A pinned asset: a document names a model by library and digest, finds it through the resolver and checks it. */
class PinnedAssetSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "pinned asset: " + message;
  }

  static function digest(path:String):String {
    var bytes = haxe.crypto.Sha256.make(sys.io.File.getBytes(path)), hex = new StringBuf();
    for (i in 0...bytes.length) hex.add(StringTools.hex(bytes.get(i), 2).toLowerCase());
    return hex.toString();
  }

  public static function run():Void {
    var directory = haxe.io.Path.join([Sys.getEnv("TMPDIR") ?? "/tmp",
      "cadkit-pinned-asset-" + Std.random(1000000000)]);
    sys.FileSystem.createDirectory(directory);
    // A two-solid file: a 10 mm cube beside a 2 mm cube, as a supplier's model with a loose part beside the unit.
    var big = Shape.box(10, 10, 10),
      small = Shape.box(2, 2, 2),
      smallMoved = small.translate(new cadkit.modeling.Vector(20, 0, 0).native());
    var pair = Shape.compound([big, smallMoved]);
    var file = haxe.io.Path.join([directory, "pair.step"]);
    pair.exportStep(file);
    for (shape in [big, small, smallMoved, pair]) shape.close();
    var sha = digest(file);
    PinnedAssets.setResolver((library, hash) -> {
      if (library != "test") throw 'unknown library $library';
      return haxe.io.Path.join([directory, hash == sha ? "pair.step" : hash + ".step"]);
    });

    var whole = DocumentBuilder.build(b -> b.output(b.pinnedAsset("test", sha)));
    check(Math.abs(whole.result().volume() - 1008) < 1e-6, "the whole file: " + whole.result().volume());
    var unit = DocumentBuilder.build(b -> b.output(b.placeFrame(b.pinnedAsset("test", sha, 1), {
      x: 5,
      y: 0,
      z: 0,
      qx: 0,
      qy: 0,
      qz: 0,
      qw: 1
    })));
    check(Math.abs(unit.result().volume() - 1000) < 1e-6, "only the unit's first solid: " + unit.result().volume());
    check(Math.abs(unit.result().bounds().get_min().get_x() - 5) < 1e-6, "placed by its frame");

    // The document holds the reference, not the model, and evaluates the same after a save.
    var text = DocumentCodec.encode(unit);
    check(text.indexOf(sha) >= 0 && text.indexOf("ISO-10303") < 0,
      "the document names the digest and carries no STEP text");
    var reloaded = DocumentCodec.decode(text);
    reloaded.recompute();
    check(Math.abs(reloaded.result().volume() - 1000) < 1e-6, "a saved pinned asset evaluates the same");

    // A wrong digest names a file that is missing; a file whose digest differs is refused.
    var refused = 0;
    try DocumentBuilder.build(b -> b.output(b.pinnedAsset("test", StringTools.lpad("", "0", 64)))).close()
    catch (_:Dynamic) refused++;
    sys.io.File.saveBytes(haxe.io.Path.join([directory, StringTools.lpad("", "1", 64) + ".step"]),
      sys.io.File.getBytes(file));
    try DocumentBuilder.build(b -> b.output(b.pinnedAsset("test", StringTools.lpad("", "1", 64)))).close()
    catch (_:Dynamic) refused++;
    check(refused == 2, "a missing file and a file that does not match its digest are refused");

    for (document in [whole, unit, reloaded]) document.close();
    for (name in sys.FileSystem.readDirectory(directory))
      sys.FileSystem.deleteFile(haxe.io.Path.join([directory, name]));
    sys.FileSystem.deleteDirectory(directory);
  }
}
