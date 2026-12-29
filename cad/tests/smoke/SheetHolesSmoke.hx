import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.HoleSpec.HoleKind;
import materia.cad.parametric.recording.DocumentBuilder;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import materia.assembly.AssemblyFrames as F;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeFeature.SheetSelectedEdge;
import materia.cad.sheetmetal.SheetFeature;

/** Holes cut in the developed blank: the folded solid as a solid cut would make it, the flat pattern with the holes, saved. */
class SheetHolesSmoke {
  static var checks = 0;

  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw "SheetHolesSmoke: " + label;
  }

  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-6 * Math.max(1, Math.abs(b)),
    '$label: $a vs $b');

  /** A 100 x 60 x 2 plate (material z -2..0) with a 10 mm flange up along y = 0 (its wall at y -4..-2, z 2..12). */
  static function plate(b:DocumentBuilder):SheetFeature {
    final base = b.sheetBase(b.polygonSketch([
      Vector(0, 0),
      Vector(100, 0),
      Vector(100, 60),
      Vector(0, 60)
    ]),
      SheetDemoParts.materialA(), b.length("thickness", 2));
    return b.sheetFlange(base, [SheetSelectedEdge(wall: 1, identity: "sketch:e0")], 10, Math.PI / 2, 2);
  }

  static function holes():Array<HoleSpec> {
    // Down through the plate from its top face, and into the flange from its outer face (+Y into the material).
    final top = F.fromRotationMatrix(0, 0, 0, [1.0, 0, 0, 0, -1, 0, 0, 0, -1]);
    final outer = F.fromRotationMatrix(0, -4, 0, [1.0, 0, 0, 0, 0, 1, 0, -1, 0]);
    return [
      {frame: top, x: 30, y: -30, diameter: 6, depth: 2, through: true, kind: Clearance({}), name: "plate.h1"},
      {frame: outer, x: 50, y: -7, diameter: 4, depth: 3, kind: Clearance({}), name: "flange.h1"}
    ];
  }

  static function area(d:Float):Float return Math.PI * d * d / 4;

  public static function run():Int {
    checks = 0;
    final b = DocumentBuilder();
    final sheet = plate(b);
    final drilled = b.sheetHoles(sheet, holes());
    b.output(drilled);
    final document = b.finish();
    final folded = SheetMetalSmoke.shapeOf(sheet).volume();
    final flat = FlatPattern.of(sheet.sheet()).area();
    near(SheetMetalSmoke.shapeOf(drilled).volume(), folded - 2 * (area(6) + area(4)),
      "both holes cut through their walls");
    near(FlatPattern.of(drilled.sheet()).area(), flat - area(6) - area(4), "the flat pattern carries the holes");

    final text = DocumentCodec.encode(document);
    check(text.contains('"type":"sheet-holes"') && text.contains("flange.h1"), "holes saved with their names");
    final restored = DocumentCodec.decode(text);
    check(DocumentCodec.encode(restored) == text, "save after restore is identical");
    restored.parameter("thickness").set(3);
    restored.recompute();
    final out = restored.outputFeature();
    if (out == null) throw "missing output feature";
    check(SheetMetalSmoke.shapeOf(out).volume() > 0, "holes follow a thickness edit");
    restored.close();
    document.close();

    var failures = 0;
    final blind:HoleSpec = {
      frame: F.fromRotationMatrix(0, 0, 0, [1.0, 0, 0, 0, -1, 0, 0, 0, -1]),
      x: 30,
      y: -30,
      diameter: 6,
      depth: 1
    };
    final misses:HoleSpec = {frame: F.identity(), x: 500, y: 500, diameter: 6, depth: 2, through: true};
    for (hole in [blind, misses]) {
      final bad = DocumentBuilder();
      bad.output(bad.sheetHoles(plate(bad), [hole]));
      try bad.finish().close() catch (_:Exception) failures++;
    }
    check(failures == 2, "a blind hole and a hole off the sheet are errors");
    println('SheetHolesSmoke: $checks checks');
    return checks;
  }

  public static function main():Void run();
}
