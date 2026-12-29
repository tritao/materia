import CadKit;
import materia.cad.Shape;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sheetmetal.BendDimensions;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetChecks;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeFlangeFeature;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.process.CalibrationEntry;
import materia.cad.sheetmetal.process.CalibrationTable;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.material.sheetmetal.SheetDiagnosis;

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
    final sketch = ConstrainedSketch();
    final points = [[0.0, 0.0], [60.0, 0.0], [60.0, 100.0], [0.0, 100.0]];
    for (i in 0...4) {
      sketch.addPoint(SketchPoint("p" + i, points[i][0], points[i][1]));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      sketch.addEntity(SketchEntity.line("e" + i, "p" + i, "p" + ((i + 1) % 4)));
    }
    return sketch;
  }
  static function pick(base:SheetBaseFeature):SheetEdgeReference {
    final face = sideFace(base);
    final edge = SheetEdgeReference.fromFace(base.sheet(), face);
    face.close();
    return edge;
  }
  static function sideFace(base:SheetBaseFeature):Shape {
    final graph = base.sheet();
    final shape = SheetMetalSmoke.shapeOf(base);
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      try {
        final selected = SheetEdgeReference.fromFace(graph, face);
        if (selected.wall == 1 && selected.identity == "sketch:e1") return face;
      } catch (_:SheetDiagnosis) {
        // Skip faces that do not correspond to a sheet edge reference.
      }
      face.close();
    }
    throw "Missing process-rule test edge";
  }
  public static function run():Int {
    final tools = ProcessTooling("acute", "v12", 0.6, Math.PI / 6, 12, Math.PI / 6, 0.5);
    final table = CalibrationTable([CalibrationEntry({
      lot: "lot-a",
      thickness: 1.5,
      punchId: "acute",
      dieId: "v12",
      firstAngle: 1,
      lastAngle: 2,
      depthOffset: 0.125,
      innerRadius: 2
    })]);
    final setup = ProcessBendRule(tools, table, "lot-a");
    final stock = SheetMaterial("process-steel", 1.5, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: setup,
      mechanical: {uts: 400, yield: 250, youngs: 205000}
    });
    near(stock.defaultRadius(Math.PI / 2), 2, "calibrated tooling determines default radius");
    // Development uses the stock's K table (0.38) at the process radius: 2 + 0.38 * 1.5 = 2.57.
    near(BendDimensions.allowance(stock, 2, Math.PI / 2), Math.PI / 2 * 2.57,
      "process radius on the K-table neutral axis");
    near(BendDimensions.allowance(stock, 2, -Math.PI / 2), Math.PI / 2 * 2.57, "down process neutral length");
    // An authored radius the tooling cannot produce still develops; the checks report it.
    final part = SheetBuilder(stock);
    final authored = part.sheet;
    final root = part.wall(WallOutline.rectangle(60, 100));
    part.flange(root, 1, 40, Math.PI / 2, 1);
    near(FlatPattern.of(authored).bends()[0].allowance, Math.PI / 2 * (1 + 0.38 * 1.5), "authored radius develops");
    final radiusFindings =
      [for (finding in SheetChecks.of(authored).findings()) if (finding.kind == ProcessRadius) finding];
    check(radiusFindings.length == 1 && switch radiusFindings[0].measure {
      case ExpectedMm(actual, expected): actual == 1 && Math.abs(expected - 2) < 1e-12;
      case _: false;
    }, "explicit incompatible radius is reported with the tooling's radius");
    final document = Document();
    {
      defer document.close();
      final source = document.add(ConstrainedSketchFeature(rectangle()));
      final base = document.add(SheetBaseFeature(source, stock));
      document.recompute();
      final flange = document.add(SheetEdgeFlangeFeature(base, [pick(base)], 30, Math.PI / 2));
      document.setOutput(flange);
      document.recompute();
      final graph = flange.sheet();
      final bend = graph.bends()[0];
      near(bend.radius, 2, "feature radius derives from process on rebuild");
      near(FlatPattern.of(graph).bends()[0].allowance, Math.PI / 2 * 2.57,
        "flat pattern uses process radius and K table");
      final encoded = DocumentCodec.encode(document);
      final loaded = DocumentCodec.decode(encoded);
      {
        defer loaded.close();
        final restored =
          loaded.featureById(flange.id.toInt()) as? SheetEdgeFlangeFeature;
        if (restored == null) throw "Wrong restored process feature type";
        check(restored.useMaterialRadius, "saved radius remains derived");
        near(restored.sheet().bends()[0].radius, 2, "process calibration survives document round trip");
        near(FlatPattern.of(restored.sheet()).bends()[0].allowance,
          Math.PI / 2 * 2.57,
          "saved process develops the same blank");
      }
      base.thickness.set(2);
      document.recompute();
      near(flange.sheet().bends()[0].radius,
        0.16 * 12 * 400 / 410,
        "changed stock no longer matches the measured thickness");
      // Past the tools' included angle the part still develops; the machine limit is a finding.
      flange.angle.set(2.8);
      document.recompute();
      final limits =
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
    }
    return checks;
  }
  static function main():Void {
    trace("Sheet process rule smoke passed (" + run() + " assertions)");
  }
}
