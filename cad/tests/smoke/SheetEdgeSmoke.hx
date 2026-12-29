import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.material.sheetmetal.SheetDiagnosis;

/** Wall-side picks keep their authored identity through contour reordering, renames and deletion. */
class SheetEdgeSmoke {
  static var checks:Int = 0;
  static function check(condition:Bool, message:String):Void {
    checks++;
    if (!condition) throw message;
  }
  static function outline(order:Array<Int>, renamed:Bool = false, triangle:Bool = false):ConstrainedSketch {
    final result = ConstrainedSketch();
    final points = [[0.0, 0.0], [10.0, 0.0], [10.0, 6.0], [0.0, 6.0]];
    for (i in 0...4) {
      result.addPoint(SketchPoint("p" + i, points[i][0], points[i][1]));
      result.addConstraint(SketchConstraint.fixed("fix" + i, "p" + i));
    }
    for (i in order) {
      result.addEntity(SketchEntity.line(renamed && i == 1 ? "renamed" : "e" + i,
        "p" + i,
        "p" + ((i + 1) % 4)));
    }
    if (triangle) {
      result.addEntity(SketchEntity.line("diagonal", "p1", "p3"));
    }
    return result;
  }
  static function side(shape:Shape, x:Float, y:Float):Shape {
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      final center = Vector.fromNative(face.center());
      if (Math.abs(center.x - x) < 1e-8
        && Math.abs(center.y - y) < 1e-8 && Math.abs(center.z + 0.75) < 1e-8) {
        return face;
      }
      face.close();
    }
    throw "missing test wall-side face";
  }
  public static function run():Int {
    final document = Document();
    final source = document.add(ConstrainedSketchFeature(outline([0, 1, 2, 3])));
    final base = document.add(SheetBaseFeature(source, SheetDemoParts.materialA()));
    document.recompute();
    final picked = side(SheetMetalSmoke.shapeOf(base), 10, 3);
    final reference = SheetEdgeReference.fromFace(base.sheet(), picked);
    picked.close();
    check(reference.wall == 1 && reference.identity == "sketch:e1", "a picked face maps to its authored graph segment");
    source.replaceSketch(outline([2, 3, 0, 1]));
    document.recompute();
    final reordered = base.sheet().wall(1).outline.segment(reference.resolve(base.sheet()).loop,
      reference.resolve(base.sheet()).segment);
    final middle = reordered.point(0.5);
    check(Math.abs(middle.x - 10) < 1e-8 && Math.abs(middle.y - 3) < 1e-8,
      "contour reordering keeps the reference on its side");
    source.replaceSketch(outline([2, 3, 0, 1], true));
    document.recompute();
    var renamed = false;
    try {
      reference.resolve(base.sheet());
    } catch (failure:SheetDiagnosis) renamed = failure.code == "sheet.edge-selection";
    check(renamed, "a different sketch entity is a different edge, and the reference says so");
    source.replaceSketch(outline([0, 3], false, true));
    document.recompute();
    var removed = false;
    try {
      reference.resolve(base.sheet());
    } catch (failure:SheetDiagnosis) removed = failure.code == "sheet.edge-selection";
    check(removed, "a removed edge never resolves to the segment that replaced its contour index");
    document.close();
    for (sheet in [SheetDemoParts.p1(), SheetDemoParts.p2(), SheetDemoParts.p3()]) {
      final shape = SheetSolid.build(sheet, sheet.folded());
      var sides = 0;
      for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
        final face = shape.subshape(CadKit.ShapeKind.Face, i);
        try {
          final edge = SheetEdgeReference.fromFace(sheet, face);
          final at = edge.resolve(sheet);
          check(sheet.wall(edge.wall).outline.segment(at.loop, at.segment).isLine(),
            "folded side maps to a straight segment");
          sides++;
        } catch (error:Exception) {
          if (!(error is SheetDiagnosis)) {
            face.close();
            shape.close();
            throw error;
          }
        }
        face.close();
      }
      check(sides > 0, "folded sheet exposes selectable straight sides");
      shape.close();
    }
    return checks;
  }
}
