import CadKit;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.RecomputeError;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.recording.DocumentBuilder;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.SheetSide;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.material.sheetmetal.KFactorTable;
import materia.material.sheetmetal.SheetDiagnosis;

/** Production sheet-base creation, stock persistence, source edits and workplane semantics. */
class SheetBaseSmoke {
  static var checks:Int = 0;
  static function check(condition:Bool, message:String):Void {
    checks++;
    if (!condition) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) < 1e-5, message + ": " + actual + " != " + expected);
  }
  static function rectangle(plane:Plane, units:String = "mm", hole:Bool = false):ConstrainedSketch {
    final sketch = ConstrainedSketch(plane, units);
    final points = [[0.0, 0.0], [10.0, 0.0], [10.0, 6.0], [0.0, 6.0]];
    for (i in 0...4) {
      sketch.addPoint(SketchPoint("p" + i, points[i][0], points[i][1]));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      sketch.addEntity(SketchEntity.line("e" + i, "p" + i, "p" + ((i + 1) % 4)));
    }
    if (hole) {
      sketch.addPoint(SketchPoint("center", 3, 3));
      sketch.addConstraint(SketchConstraint.fixed("fixed-center", "center"));
      sketch.addEntity(SketchEntity.circle("hole", "center", 1));
      sketch.addConstraint(SketchConstraint.radius("hole-radius", "hole", 1));
    }
    return sketch;
  }
  public static function run():Int {
    final plane = Plane(Vector(7, 8, 9), Vector.Y(), Vector.X());
    for (side in [SheetSide.A, SheetSide.B]) {
      final document = Document();
      final source = document.add(ConstrainedSketchFeature(rectangle(plane, "cm", true)));
      final base = document.add(SheetBaseFeature(source, SheetDemoParts.materialA(), side));
      document.recompute();
      final graph = base.sheet();
      near(graph.wall(1).outline.area(), 6000 - 100 * Math.PI, "canonical mm region with a hole");
      near(SheetMetalSmoke.shapeOf(base).volume(), (6000 - 100 * Math.PI) * 1.5, "sheet base volume");
      final origin = graph.evaluate(graph.folded()).wall(1).plane.origin;
      near(origin.x, side == SheetSide.A ? 7 : 8.5, "profile surface fixes root placement");
      near(origin.y, 8, "root y");
      near(origin.z, 9, "root z");
      final bounds = SheetMetalSmoke.shapeOf(base).bounds();
      near(bounds.get_min().get_x(), side == SheetSide.A ? 5.5 : 7, "solid begins on the correct side of the profile");
      near(bounds.get_max().get_x(), side == SheetSide.A ? 7 : 8.5, "solid ends on the correct side of the profile");
      final encoded = DocumentCodec.encode(document);
      final loaded = DocumentCodec.decode(encoded);
      final decoded = loaded.featureById(base.id.toInt()) as? SheetBaseFeature;
      if (decoded == null) throw "unexpected loaded feature type";
      check(decoded.side == side && decoded.stock().id == "mild-steel", "base side and material identity round trip");
      check(SheetMetalSmoke.shapeOf(decoded).elementNames(CadKit.ShapeKind.Face).join("\n")
        == SheetMetalSmoke.shapeOf(base).elementNames(CadKit.ShapeKind.Face).join("\n"),
        "base names round trip");
      near(decoded.sheet().wall(1).outline.area(), graph.wall(1).outline.area(), "exact outline round trip");
      final mechanics = decoded.stock().mechanical;
      if (mechanics == null) throw "missing test mechanical data";
      near(mechanics.youngs, 205000, "material MPa round trip");
      base.thickness.set(2);
      document.recompute();
      near(base.sheet().thickness(), 2, "thickness parameter rebuilds stock");
      check(document.undo(), "undo base thickness");
      document.recompute();
      near(base.sheet().thickness(), 1.5, "undo base graph thickness");
      check(document.redo(), "redo base thickness");
      document.recompute();
      near(base.sheet().thickness(), 2, "redo base graph thickness");
      source.dimension("hole-radius").set(12);
      document.recompute();
      near(base.sheet().wall(1).outline.area(), 6000 - 144 * Math.PI, "staged source radius feeds exact sheet region");
      loaded.close();
      document.close();
    }
    final builder = DocumentBuilder();
    final thickness = builder.length("plate.thickness", 2);
    final source = builder.constrainedSketch(rectangle(Plane.XY()), Map());
    final base = builder.sheetBase(source,
      SheetMaterial("unspecified-strength",
      1,
      {
        kFactors: KFactorTable([0], [0.4]),
        grainAngle: Math.PI / 3
      }),
      thickness);
    builder.output(base);
    final document = builder.finish();
    near(base.sheet().thickness(), 2, "builder binds named thickness");
    final grain = base.stock().grainAngle;
    if (grain == null) throw "builder lost grain";
    near(grain, Math.PI / 3, "named thickness preserves authored grain");
    final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
    loaded.parameter("plate.thickness").set(3);
    loaded.recompute();
    final restored = loaded.featureById(base.id.toInt()) as? SheetBaseFeature;
    if (restored == null) throw "unexpected loaded feature type";
    near(restored.sheet().thickness(), 3, "loaded named thickness binding");
    check(restored.stock().mechanical == null, "optional mechanical data stays absent");
    loaded.close();
    document.close();
    final curved = ConstrainedSketch();
    curved.addPoint(SketchPoint("center", 0, 0));
    curved.addPoint(SketchPoint("left", -10, 0));
    curved.addPoint(SketchPoint("right", 10, 0));
    curved.addEntity(SketchEntity.arc("arc", "center", "right", "left"));
    curved.addEntity(SketchEntity.line("diameter", "left", "right"));
    final curvedDocument = Document();
    final curvedSource = curvedDocument.add(ConstrainedSketchFeature(curved));
    final curvedBase = curvedDocument.add(SheetBaseFeature(curvedSource, SheetDemoParts.materialA()));
    curvedDocument.recompute();
    near(curvedBase.sheet().wall(1).outline.area(), 50 * Math.PI, "partial arc base region");
    near(SheetMetalSmoke.shapeOf(curvedBase).volume(), 75 * Math.PI, "partial arc base solid");
    curvedDocument.close();
    final multiple = ConstrainedSketch();
    multiple.addPoint(SketchPoint("c1", 0, 0));
    multiple.addPoint(SketchPoint("c2", 20, 0));
    multiple.addEntity(SketchEntity.circle("circle1", "c1", 2));
    multiple.addEntity(SketchEntity.circle("circle2", "c2", 2));
    final bad = Document();
    final badSource = bad.add(ConstrainedSketchFeature(multiple));
    bad.add(SheetBaseFeature(badSource, SheetDemoParts.materialA()));
    var diagnosed = false;
    try {
      bad.recompute();
    } catch (error:Exception) {
      if ((error is RecomputeError)) {
        final failure = error as? RecomputeError;
        if (failure == null) throw "unexpected error type";
        if ((failure.cause is SheetDiagnosis)) {
          final diagnosis = failure.cause as? SheetDiagnosis;
          if (diagnosis == null) throw "unexpected error type";
          diagnosed = diagnosis.code == "sheet.base-region-count";
        }
      }
    }
    check(diagnosed, "multiple islands are refused with the exact diagnosis");
    bad.close();
    return checks;
  }
}
