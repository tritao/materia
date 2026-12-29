import CadKit;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.parametric.AssetStore;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.recording.DocumentBuilder;
import std.text.StringBuilder;

/** A pinned asset: a document names a model by library and digest, finds it through an explicit AssetStore and checks it. */
class PinnedAssetSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "pinned asset: " + message;
  }

  internal static function digest(path:String):String {
    final bytes = std.crypto.Sha256.digest(std.fs.Files.read(path).unwrap());
    final hex = StringBuilder();
    for (i in 0...bytes.length) hex.append(std.text.Format.hex(bytes.get(i), 2));
    return hex.toString();
  }

  /** A supplier's STEP block loses its bore and grows by 5 mm on one side. */
  static function editedImport():Void {
    final before = CadKit.resourceCountsGetChecked();
    final path = std.fs.Path.of(std.process.Environment.variable("TMPDIR") ?? "/tmp")
      .join('cadkit-edited-import-${std.random.Random.fromEntropy().int(1000000000)}.step').toString();
    final bored =
      DocumentHxon.parse('part "Vendor" #v {
  block "Blank" #b1 { x = 40mm y = 30mm z = 20mm }
  hole "Bore" #h1 { target = "b1" face_axis = [0, 0, 1] diameter = 8mm mode = "through-all" }
}')
      .unwrap();
    final less = bored.document.result().volume();
    bored.document.result().exportStep(path);
    bored.close();
    defer std.fs.Files.delete(path).unwrap();
    check(Math.abs(less - (24000.0 - Math.PI * 16.0 * 20.0)) < 1e-6, "the vendor's block has a bore");
    final store = AssetStore.fromResolver((_library, _hash, _format) -> Ok(path), false);
    final source =
      'part "Edited" #p {
  import "Vendor" #i1 { asset = "test" sha256 = "${digest(path)}" }
  delete_face "No bore" #d1 { source = "i1" select = "hole" }
  offset_face "Wider" #o1 { source = "d1" select = "right" distance = 5mm }
}';
    final edited = DocumentHxon.parse(source, null, null, null, null, store).unwrap();
    final healed = edited.document.featureByTag("hxon-d1")?.currentShape()?.volume() ?? 0.0;
    check(Math.abs(healed - 24000.0) < 1e-6, 'deleting the bore restores the block: $healed');
    final wider = edited.document.result();
    check(Math.abs(wider.volume() - 45.0 * 30.0 * 20.0) < 1e-6, 'the wall moves by 5 mm: ${wider.volume()}');
    check(CadKit.shapeValidChecked(wider.borrowHandle()) != 0
      && wider.subshapeCount(CadKit.ShapeKind.Face) == 6, "the edited import is a whole block");
    edited.close();
    // The store keeps the shapes it read until it closes.
    store.close();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(), "editing an import leaks shapes");
  }

  public static function run():Void {
    editedImport();
    final directory =
      std.fs.Path.of(std.process.Environment.variable("TMPDIR") ?? "/tmp").join("cadkit-pinned-asset-"
      + std.random.Random.fromEntropy().int(1000000000)).toString();
    std.fs.Files.createDirectory(directory).unwrap();
    // A two-solid file: a 10 mm cube beside a 2 mm cube, as a supplier's model with a loose part beside the unit.
    final big = Shape.box(10, 10, 10);
    final small = Shape.box(2, 2, 2);
    final smallMoved = small.translate(materia.cad.modeling.Vector(20, 0, 0).native());
    final pair = Shape.compound([big, smallMoved]);
    final file = std.fs.Path.of(directory).join("pair.step").toString();
    pair.exportStep(file);
    for (shape in [big, small, smallMoved, pair]) shape.close();
    final sha = digest(file);
    final store = AssetStore.fromResolver((library, hash, _fmt) -> {
      if (library != "test") return Err('unknown library $library');
      return Ok(std.fs.Path.of(directory).join(hash == sha ? "pair.step" : hash + ".step").toString());
    }, false);
    defer store.close();

    final whole = DocumentBuilder.build(b -> b.output(b.pinnedAsset("test", sha)), store);
    check(Math.abs(whole.result().volume() - 1008) < 1e-6, "the whole file: " + whole.result().volume());
    final unit = DocumentBuilder.build(b -> b.output(b.placeFrame(b.pinnedAsset("test", sha, 1),
      AssemblyFrame(5, 0, 0, 0, 0, 0, 1))), store);
    check(Math.abs(unit.result().volume() - 1000) < 1e-6, "only the unit's first solid: " + unit.result().volume());
    check(Math.abs(unit.result().bounds().get_min().get_x() - 5) < 1e-6, "placed by its frame");

    // The document holds the reference, not the model, and evaluates the same after a save.
    final text = DocumentCodec.encode(unit);
    check(text.contains(sha) && !text.contains("ISO-10303"),
      "the document names the digest and carries no STEP text");
    final reloaded = DocumentCodec.decode(text, false, true, doc -> doc.assetStore = store);
    check(Math.abs(reloaded.result().volume() - 1000) < 1e-6, "a saved pinned asset evaluates the same");

    // A wrong digest names a file that is missing; a file whose digest differs is refused.
    var refused = 0;
    try DocumentBuilder.build(b -> b.output(b.pinnedAsset("test", "".padStart(64, "0"))), store).close()
    catch (_:Exception) refused++;
    std.fs.Files.write(std.fs.Path.of(directory).join("".padStart(64, "1") + ".step").toString(),
      std.fs.Files.read(file).unwrap()).unwrap();
    try DocumentBuilder.build(b -> b.output(b.pinnedAsset("test", "".padStart(64, "1"))), store).close()
    catch (_:Exception) refused++;
    check(refused == 2, "a missing file and a file that does not match its digest are refused");

    for (document in [whole, unit, reloaded]) document.close();
    for (name in [for (_e in std.fs.Files.list(directory).unwrap()) _e.name])
      std.fs.Files.delete(std.fs.Path.of(directory).join(name).toString()).unwrap();
    std.fs.Files.delete(directory).unwrap();
  }
}
