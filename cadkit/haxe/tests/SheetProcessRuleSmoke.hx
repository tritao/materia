import CadKit;
import cadkit.Shape;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sheetmetal.BendDimensions;
import cadkit.sheetmetal.FlatPattern;
import cadkit.sheetmetal.SheetBaseFeature;
import cadkit.sheetmetal.SheetBuilder;
import cadkit.sheetmetal.SheetChecks;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetDiagnosis;
import cadkit.sheetmetal.SheetEdgeFlangeFeature;
import cadkit.sheetmetal.SheetEdgeReference;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sheetmetal.WallOutline;
import cadkit.sheetmetal.process.CalibrationEntry;
import cadkit.sheetmetal.process.CalibrationTable;
import cadkit.sheetmetal.process.ProcessBendRule;
import cadkit.sheetmetal.process.ProcessTooling;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;

/** Production Process-rule feature rebuilding, calibrated development and current-format persistence. */
class SheetProcessRuleSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) < 1e-8, label + ": " + actual + " != " + expected);
  }
  static function rectangle():ConstrainedSketch {
    var sketch = new ConstrainedSketch();
    var points = [[0.0, 0.0], [60.0, 0.0], [60.0, 100.0], [0.0, 100.0]];
    for (i in 0...4) {
      var point = sketch.addPoint(new SketchPoint("p" + i, points[i][0], points[i][1]));
      var fixed = sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      var edge = sketch.addEntity(SketchEntity.line("e" + i, "p" + i, "p" + ((i + 1) % 4)));
    }
    return sketch;
  }
  static function pick(base:SheetBaseFeature):SheetEdgeReference {
    var face = sideFace(base), edge = SheetEdgeReference.fromFace(base.sheet(), face);
    face.close();
    return edge;
  }
  static function sideFace(base:SheetBaseFeature):Shape {
    var graph = base.sheet();
    var shape = SheetMetalSmoke.shapeOf(base);
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      var face = shape.subshape(CadKit.ShapeKind.Face, i);
      try {
        var selected = SheetEdgeReference.fromFace(graph, face);
        if (selected.wall == 1 && selected.identity == "sketch:e1") return face;
      } catch (_:SheetDiagnosis) {}
      face.close();
    }
    throw "Missing process-rule test edge";
  }
  public static function run():Int {
    var tools = new ProcessTooling("acute", "v12", 0.6, Math.PI / 6, 12, Math.PI / 6, 0.5);
    var table = new CalibrationTable([new CalibrationEntry("lot-a", 1.5, "acute", "v12", 1, 2, 0.125, 2)]);
    var setup = new ProcessBendRule(tools, table, "lot-a");
    var stock = new SheetMaterial("process-steel",
      1.5, SheetDemoParts.kFactorsA(), setup, {uts: 400, yield: 250, youngs: 205000});
    near(stock.defaultRadius(Math.PI / 2), 2, "calibrated tooling determines default radius");
    // Development uses the stock's K table (0.38) at the process radius: 2 + 0.38 * 1.5 = 2.57.
    near(BendDimensions.allowance(stock, 2, Math.PI / 2), Math.PI / 2 * 2.57,
      "process radius on the K-table neutral axis");
    near(BendDimensions.allowance(stock, 2, -Math.PI / 2), Math.PI / 2 * 2.57, "down process neutral length");
    // An authored radius the tooling cannot produce still develops; the checks report it.
    var part = new SheetBuilder(stock), authored = part.sheet;
    var root = part.wall(WallOutline.rectangle(60, 100));
    var child = part.flange(root, 1, 40, Math.PI / 2, 1);
    near(FlatPattern.of(authored).bends()[0].allowance, Math.PI / 2 * (1 + 0.38 * 1.5), "authored radius develops");
    var radiusFindings =
      [for (finding in SheetChecks.of(authored).findings()) if (finding.kind == ProcessRadius) finding];
    check(radiusFindings.length == 1 && switch radiusFindings[0].measure {
      case ExpectedMm(actual, expected): actual == 1 && Math.abs(expected - 2) < 1e-12;
      case _: false;
    }, "explicit incompatible radius is reported with the tooling's radius");
    var document = new Document();
    try {
      var source = document.add(new ConstrainedSketchFeature(rectangle()));
      var base = document.add(new SheetBaseFeature(source, stock));
      document.recompute();
      var flange = document.add(new SheetEdgeFlangeFeature(base, [pick(base)], 30, Math.PI / 2));
      document.setOutput(flange);
      document.recompute();
      var graph = flange.sheet();
      var bend = graph.bends()[0];
      near(bend.radius, 2, "feature radius derives from process on rebuild");
      near(FlatPattern.of(graph).bends()[0].allowance, Math.PI / 2 * 2.57,
        "flat pattern uses process radius and K table");
      var encoded = DocumentCodec.encode(document);
      var loaded = DocumentCodec.decode(encoded);
      try {
        var restored =
          (cast SheetEdgeFlangeFeature:Class<SheetEdgeFlangeFeature>).downcast(loaded.featureById(flange.id.toInt()));
        if (restored == null) throw "Wrong restored process feature type";
        check(restored.useMaterialRadius, "saved radius remains derived");
        near(restored.sheet().bends()[0].radius, 2, "process calibration survives document round trip");
        near(FlatPattern.of(restored.sheet()).bends()[0].allowance,
          Math.PI / 2 * 2.57,
          "saved process develops the same blank");
      } catch (error:Exception) {
        loaded.close();
        throw error;
      }
      loaded.close();
      base.thickness.set(2);
      document.recompute();
      near(flange.sheet().bends()[0].radius,
        0.16 * 12 * 400 / 410,
        "changed stock no longer matches the measured thickness");
      // Past the tools' included angle the part still develops; the machine limit is a finding.
      flange.angle.set(2.8);
      document.recompute();
      var limits =
        [for (finding in SheetChecks.of(flange.sheet()).findings()) if (finding.kind == ProcessLimit) finding];
      check(limits.length == 1 && switch limits[0].measure {
        case Refusal(diagnosis): diagnosis.code == "sheet.tool-angle-limit";
        case _: false;
      }, "tool-angle limit is reported without blocking the flat pattern");
      check(document.undo(), "undo unsupported angle");
      document.recompute();
      check(document.undo(), "undo stock change");
      document.recompute();
      near(flange.sheet().bends()[0].radius, 2, "undo restores calibrated graph");
    } catch (error:Exception) {
      document.close();
      throw error;
    }
    document.close();
    return checks;
  }
  static function main():Void {
    trace("Sheet process rule smoke passed (" + run() + " assertions)");
  }
}
