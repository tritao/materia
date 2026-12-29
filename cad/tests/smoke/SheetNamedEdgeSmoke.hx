import CadKit;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.recording.DocumentBuilder;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeFeature.SheetSelectedEdge;
import materia.cad.sheetmetal.SheetEdgeFlangeFeature;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetFeature;

/** Edge flanges on edges chosen by name (wall and outline identity), as recorded code chooses them: same sheet as a face pick, saved by name. */
class SheetNamedEdgeSmoke {
  static var checks = 0;

  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw "SheetNamedEdgeSmoke: " + label;
  }

  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-6 * Math.max(1, Math.abs(b)),
    '$label: $a vs $b');

  static function outline():Array<Vector> return [
    Vector(0, 0),
    Vector(100, 0),
    Vector(100, 60),
    Vector(0, 60)
  ];

  static function pick(feature:SheetFeature, wall:Int, identity:String):SheetEdgeReference {
    final graph = feature.sheet();
    final shape = SheetMetalSmoke.shapeOf(feature);
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      try {
        final selected = SheetEdgeReference.fromFace(graph, face);
        if (selected.wall == wall && selected.identity == identity) {
          face.close();
          return selected;
        }
      } catch (_:Exception) {
        // Skip faces that do not correspond to a sheet edge reference.
      }
      face.close();
    }
    throw 'no side face $wall:$identity';
  }

  public static function run():Int {
    checks = 0;
    // By name: up along e0, down along e2 with end gaps, then a return flange on the first flange's tip.
    final b = DocumentBuilder();
    final base = b.sheetBase(b.polygonSketch(outline()), SheetDemoParts.materialA(), b.length("thickness", 2));
    final up = b.sheetFlange(base, [SheetSelectedEdge(wall: 1, identity: "sketch:e0")], b.length("up", 10),
      b.angle("upAngle", Math.PI / 2), b.length("r", 2));
    final down = b.sheetFlange(up, [SheetSelectedEdge(wall: 1, identity: "sketch:e2")], 20, -Math.PI / 2, 2,
      {lengthSpec: Leg, position: BendOutside, offset: 0, gap1: 30, gap2: 40});
    final tip = b.sheetFlange(down, [SheetSelectedEdge(wall: up.wallIds()[0], identity: "flange:tip")], 5,
      Math.PI / 2, 2);
    b.output(tip);
    final named = b.finish();
    final shape = SheetMetalSmoke.shapeOf(tip);
    check(CadKit.shapeValidChecked(shape.borrowHandle()) != 0, "named flanges fold to a valid solid");
    final area = FlatPattern.of(tip.sheet()).area();

    // The same sheet with the first flange picked as a face.
    final p = DocumentBuilder();
    final pickedBase = p.sheetBase(p.polygonSketch(outline()), SheetDemoParts.materialA(), p.length("thickness", 2));
    SheetMetalSmoke.docOf(pickedBase).recompute();
    final picked = p.sheetEdgeFlange(pickedBase, [pick(pickedBase, 1, "sketch:e0")], 10, Math.PI / 2, 2);
    final pickedDown = p.sheetFlange(picked, [SheetSelectedEdge(wall: 1, identity: "sketch:e2")], 20, -Math.PI / 2, 2,
      {lengthSpec: Leg, position: BendOutside, offset: 0, gap1: 30, gap2: 40});
    final pickedTip = p.sheetFlange(pickedDown,
      [SheetSelectedEdge(wall: picked.wallIds()[0], identity: "flange:tip")], 5, Math.PI / 2, 2);
    p.output(pickedTip);
    final byFace = p.finish();
    near(SheetMetalSmoke.shapeOf(pickedTip).volume(), shape.volume(), "named and picked edges make the same sheet");
    near(FlatPattern.of(pickedTip.sheet()).area(), area, "same flat pattern");
    byFace.close();

    final text = DocumentCodec.encode(named);
    check(text.contains('sketch:e0') && text.contains('flange:tip'), "edges saved by name");
    final restored = DocumentCodec.decode(text);
    check(DocumentCodec.encode(restored) == text, "save after restore is identical");
    final again =
      restored.featureById(tip.id.toInt()) as? SheetEdgeFlangeFeature;
    if (again == null) throw "missing restored flange";
    check(again.edges()[0].identity == "flange:tip", "restored flange keeps its named edge");
    restored.parameter("up").set(15);
    restored.recompute();
    near(SheetMetalSmoke.shapeOf(again).volume(), shape.volume() + 2 * 100 * 5,
      "editing a named flange's length regrows it");
    restored.close();

    final missing = DocumentBuilder();
    final missingBase = missing.sheetBase(missing.polygonSketch(outline()), SheetDemoParts.materialA());
    missing.output(missing.sheetFlange(missingBase, [SheetSelectedEdge(wall: 1, identity: "sketch:e9")], 10,
      Math.PI / 2, 2));
    var failed = false;
    try missing.finish().close() catch (_:Exception) failed = true;
    check(failed, "a name the wall does not have is an error");
    named.close();
    println('SheetNamedEdgeSmoke: $checks checks');
    return checks;
  }

  public static function main():Void run();
}
