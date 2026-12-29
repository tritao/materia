import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.LinearPatternFeature;

class HoleSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function near(value:Float, expected:Float):Void {
    check(Math.abs(value - expected) < 1e-3, 'expected $expected, got $value');
  }

  static function shapeOf(feature:Feature):Shape {
    final shape = feature.currentShape();
    if (shape == null) throw "expected feature shape";
    return shape;
  }

  public static function run():Void {
    final top = SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1);

    final blindDocument = Document();
    final blindTarget = blindDocument.add(BlockFeature.corner(20, 20, 10));
    final blindTool = blindDocument.add(HoleFeature.plain(blindTarget,
      {selection: top, xDirection: Vector.X(), x: 0, y: 0}, "blind", 4, 3));
    final diameter = blindDocument.defineParameter("hole.diameter", 4);
    final depth = blindDocument.defineParameter("hole.depth", 3);
    diameter.bind(blindTool.diameter);
    depth.bind(blindTool.depth);
    final blindCut = blindDocument.add(BooleanFeature(blindTarget, blindTool, BooleanOperation.Cut));
    blindDocument.setOutput(blindCut);
    blindDocument.recompute();
    near(blindDocument.result().volume(), 20 * 20 * 10 - Math.PI * 2 * 2 * 3);
    depth.set(5);
    blindDocument.recompute();
    near(blindDocument.result().volume(), 20 * 20 * 10 - Math.PI * 2 * 2 * 5);
    check(blindDocument.undo(), "blind hole depth undo");
    blindDocument.recompute();
    near(blindDocument.result().volume(), 20 * 20 * 10 - Math.PI * 2 * 2 * 3);
    final restoredBlind = DocumentCodec.decode(DocumentCodec.encode(blindDocument));
    near(restoredBlind.result().volume(), blindDocument.result().volume());
    restoredBlind.close();
    blindDocument.close();

    final throughDocument = Document();
    final throughTarget = throughDocument.add(BlockFeature.corner(20, 20, 10));
    final throughTool = throughDocument.add(HoleFeature.plain(throughTarget,
      {selection: top, xDirection: Vector.X(), x: 5, y: 0}, "through-all", 4));
    final throughCut = throughDocument.add(BooleanFeature(throughTarget, throughTool, BooleanOperation.Cut));
    throughDocument.setOutput(throughCut);
    throughDocument.recompute();
    near(throughDocument.result().volume(), 20 * 20 * 10 - Math.PI * 2 * 2 * 10);
    near(shapeOf(throughTool).bounds().get_min().get_x(), 15 - 2);
    throughTarget.z.set(15);
    throughDocument.recompute();
    near(throughDocument.result().volume(), 20 * 20 * 15 - Math.PI * 2 * 2 * 15);
    throughDocument.close();

    final counterboreDocument = Document();
    final counterboreTarget = counterboreDocument.add(BlockFeature.corner(30, 30, 10));
    final counterboreTool = counterboreDocument.add(HoleFeature.counterbore(counterboreTarget,
      {selection: top, xDirection: Vector.X(), x: 0, y: 0},
      "through-all",
      4,
      1,
      8,
      2));
    final counterbores = counterboreDocument.add(LinearPatternFeature(counterboreTool,
      2,
      16,
      Vector.X(),
      2,
      16,
      Vector.Y()));
    final counterboreCut = counterboreDocument.add(BooleanFeature(counterboreTarget,
      counterbores,
      BooleanOperation.Cut));
    counterboreDocument.setOutput(counterboreCut);
    counterboreDocument.recompute();
    final oneCounterbore = Math.PI * 2 * 2 * 10 + Math.PI * (4 * 4 - 2 * 2) * 2;
    near(counterboreDocument.result().volume(), 30 * 30 * 10 - 4 * oneCounterbore);
    final committedCounterbores = counterboreDocument.result();
    counterboreTool.recessDiameter.set(3);
    var failed = false;
    try counterboreDocument.recompute() catch (_:Exception) failed = true;
    check(failed && counterboreDocument.result() == committedCounterbores,
      "invalid counterbore recompute preserves committed geometry");
    counterboreDocument.close();

    final lid = CounterboredEnclosureLid();
    final initialCounterbore = Math.PI * 2 * 2 * 6 + Math.PI * (4 * 4 - 2 * 2) * 2;
    near(shapeOf(lid.finish).volume(), 60 * 40 * 6 - 4 * initialCounterbore);
    lid.resize(80, 50, 8);
    final resizedCounterbore = Math.PI * 2 * 2 * 8 + Math.PI * (4 * 4 - 2 * 2) * 2;
    near(shapeOf(lid.finish).volume(), 80 * 50 * 8 - 4 * resizedCounterbore);
    final restoredLid = DocumentCodec.decode(DocumentCodec.encode(lid.document));
    near(restoredLid.result().volume(), shapeOf(lid.finish).volume());
    restoredLid.close();
    lid.close();

    final countersinkDocument = Document();
    final countersinkTarget = countersinkDocument.add(BlockFeature.corner(30, 30, 10));
    final countersinkTool = countersinkDocument.add(HoleFeature.countersink(countersinkTarget,
      {selection: top, xDirection: Vector.X(), x: 0, y: 0},
      "through-all",
      4,
      1,
      10,
      Math.PI / 2));
    final countersinkAngle = countersinkDocument.defineParameter("countersink.angle", Math.PI / 2);
    countersinkAngle.bind(countersinkTool.includedAngle);
    final countersinkCut = countersinkDocument.add(BooleanFeature(countersinkTarget,
      countersinkTool,
      BooleanOperation.Cut));
    countersinkDocument.setOutput(countersinkCut);
    countersinkDocument.recompute();
    near(countersinkDocument.result().volume(), 30 * 30 * 10 - 67 * Math.PI);
    final restoredCountersink = DocumentCodec.decode(DocumentCodec.encode(countersinkDocument));
    near(restoredCountersink.result().volume(), countersinkDocument.result().volume());
    restoredCountersink.close();
    final committedCountersink = countersinkDocument.result();
    countersinkAngle.set(Math.PI);
    failed = false;
    try countersinkDocument.recompute() catch (_:Exception) failed = true;
    check(failed && countersinkDocument.result() == committedCountersink,
      "invalid countersink angle preserves committed geometry");
    countersinkDocument.close();

    final countersunkFlange = CountersunkFlange();
    near(shapeOf(countersunkFlange.finish).volume(), Math.PI * 30 * 30 * 8 - 6 * (4 * 8 + 27) * Math.PI);
    countersunkFlange.resize(36, 10, 8, 25);
    near(shapeOf(countersunkFlange.finish).volume(), Math.PI * 36 * 36 * 10 - 8 * (4 * 10 + 27) * Math.PI);
    final restoredCountersunkFlange = DocumentCodec.decode(DocumentCodec.encode(countersunkFlange.document));
    near(restoredCountersunkFlange.result().volume(), shapeOf(countersunkFlange.finish).volume());
    restoredCountersunkFlange.close();
    countersunkFlange.close();
  }
}
