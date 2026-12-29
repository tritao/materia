import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.RecomputeError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.recording.DocumentBuilder;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetCutFeature;
import materia.cad.sheetmetal.SheetCutGeometry;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetDiagnosis;
import materia.cad.sheetmetal.SheetSide;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.ir.BoundaryOrigin;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.spatial.Vec2;

/** Through-wall cuts follow staged solved geometry and persistent support faces on either sheet side. */
class SheetCutSmoke {
  static function purpose(origin:BoundaryOrigin):String {
    return switch (origin) {
      case Authored:
        "authored";
      case Cut(owner):
        "cut " + owner;
      case Relief(owner):
        "relief " + owner;
    };
  }
  static var assertions:Int = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void {
    check(Math.abs(actual - expected) < 1e-6, message);
  }
  static function rectangle(plane:Plane):ConstrainedSketch {
    final result = ConstrainedSketch(plane);
    final points = [[0.0, 0.0], [20.0, 0.0], [20.0, 10.0], [0.0, 10.0]];
    for (i in 0...4) {
      result.addPoint(SketchPoint("p" + i, points[i][0], points[i][1]));
      result.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      result.addEntity(SketchEntity.line("edge" + i, "p" + i, "p" + ((i + 1) % 4)));
    }
    return result;
  }
  static function circle():ConstrainedSketch {
    final result = ConstrainedSketch();
    result.addPoint(SketchPoint("center", 0, 0));
    result.addConstraint(SketchConstraint.fixed("fixed-center", "center"));
    result.addEntity(SketchEntity.circle("hole", "center", 1));
    result.addConstraint(SketchConstraint.radius("hole-radius", "hole", 1));
    return result;
  }
  static function pick(base:SheetBaseFeature, side:SheetSide):Shape {
    final normal = base.sheet().evaluate(base.sheet().folded()).wall(1).plane.normal;
    final shape = SheetMetalSmoke.shapeOf(base);
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      if (face.surfaceKind() == CadKit.SurfaceKind.Plane) {
        final sign = Vector.fromNative(face.faceNormal()).dot(normal);
        if ((side == A && sign > 0.999) || (side == B && sign < -0.999)) return face;
      }
      face.close();
    }
    throw "missing test wall surface";
  }
  static function names(cut:SheetCutFeature):String {
    final result = SheetMetalSmoke.shapeOf(cut).elementNames(CadKit.ShapeKind.Face).copy();
    std.Comparison.sort(result);
    return result.join("|");
  }
  public static function run():Int {
    assertions = 0;
    final plane = Plane(Vector(7, 8, 9), Vector.Y(), Vector.X());
    for (side in [SheetSide.A, SheetSide.B]) {
      final document = Document();
      final profile = document.add(ConstrainedSketchFeature(rectangle(plane)));
      final base = document.add(SheetBaseFeature(profile, SheetDemoParts.materialA()));
      document.recompute();
      final face = pick(base, side);
      final hole = document.add(ConstrainedSketchFeature(circle(), {
        support: base,
        xDirection: plane.xDirection,
        offset: 0,
        flipped: false,
        face: face
      }));
      face.close();
      final cut = document.add(SheetCutFeature(base, hole, 1, side));
      document.setOutput(cut);
      document.recompute();
      near(cut.sheet().wall(1).outline.area(), 200 - Math.PI, "exact attached circular cut area");
      near(SheetMetalSmoke.shapeOf(cut).volume(), (200 - Math.PI) * 1.5, "cut maps onto the rotated wall");
      check(CadKit.shapeValidChecked(SheetMetalSmoke.shapeOf(cut).borrowHandle()) != 0, "cut native solid is valid");
      final originalPurpose = cut.sheet().wall(1).outline.origin(1, 0);
      check(switch (originalPurpose) {
        case Cut(_):
          true;
        case _:
          false;
      }, "cut holes carry explicit boundary purpose");
      final originalNames = names(cut);
      final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
      final restored = loaded.featureById(cut.id.toInt()) as? SheetCutFeature;
      if (restored == null) throw "unexpected saved cut type";
      check(purpose(restored.sheet().wall(1).outline.origin(1, 0)) == purpose(originalPurpose),
        "cut purpose derives again after codec rebuild");
      check(restored.side == side && restored.wall == 1, "cut wall and side round trip");
      check(names(restored) == originalNames, "cut face names round trip");
      hole.dimension("hole-radius").set(2);
      document.recompute();
      near(cut.sheet().wall(1).outline.area(), 200 - 4 * Math.PI, "cut sees the staged sketch radius");
      check(names(cut) == originalNames, "cut radius edit retains authored boundary names");
      check(purpose(cut.sheet().wall(1).outline.origin(1, 0)) == purpose(originalPurpose),
        "radius edits derive cut purpose again");
      check(document.undo(), "undo cut sketch edit");
      document.recompute();
      near(cut.sheet().wall(1).outline.area(), 200 - Math.PI, "undo restores exact cut");
      check(document.redo(), "redo cut sketch edit");
      document.recompute();
      base.thickness.set(3);
      document.recompute();
      near(SheetMetalSmoke.shapeOf(cut).volume(), (200 - 4 * Math.PI) * 3,
        "attached side follows staged stock thickness");
      check(names(cut) == originalNames, "cut names survive thickness edits");
      check(purpose(cut.sheet().wall(1).outline.origin(1, 0)) == purpose(originalPurpose),
        "thickness edits retain cut purpose");
      final volume = SheetMetalSmoke.shapeOf(cut).volume();
      hole.dimension("hole-radius").set(100);
      var refused = false;
      try {
        document.recompute();
      } catch (error:Exception) {
        final failure = error as? RecomputeError;
        if (failure != null) {
          final diagnosis = failure.cause as? SheetDiagnosis;
          if (diagnosis != null) refused = diagnosis.code == "sheet.cut-empty";
        }
      }
      check(refused, "cut consuming the wall is diagnosed");
      near(SheetMetalSmoke.shapeOf(cut).volume(), volume, "failed cut retains committed solid");
      near(cut.sheet().wall(1).outline.area(), 200 - 4 * Math.PI, "failed cut retains committed graph");
      loaded.close();
      document.close();
    }
    final builder = DocumentBuilder();
    final profile = builder.constrainedSketch(rectangle(Plane.XY()), Map());
    final base = builder.sheetBase(profile, SheetDemoParts.materialA());
    SheetMetalSmoke.docOf(base).recompute();
    final hole = builder.attachedConstrainedSketch(circle(),
      base,
      SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z()),
      Vector.X(),
      Map());
    final output = builder.sheetCut(base, hole, 1);
    builder.output(output);
    final built = builder.finish();
    near(output.sheet().wall(1).outline.area(), 200 - Math.PI, "builder creates exact attached cut");
    built.close();
    final part = SheetDemoParts.p1();
    final edge = part.wall(1).outline.segment(0, 1);
    final x = edge.start.x;
    final tool = WallOutline.polygon([
      Vec2(x - 1, 40),
      Vec2(x + 1, 40),
      Vec2(x + 1, 42),
      Vec2(x - 1, 42)
    ]);
    final crossed = SheetCutGeometry.apply(part, 1, tool, "bend-cut");
    check(crossed.bends()[0].hasCuts(), "developed profile trims bend material as well as the wall");
    final mismatch = Document();
    final mismatchedBaseProfile = mismatch.add(ConstrainedSketchFeature(rectangle(Plane.XY())));
    final mismatchedBase = mismatch.add(SheetBaseFeature(mismatchedBaseProfile, SheetDemoParts.materialA()));
    mismatch.recompute();
    final shifted = circle();
    final shiftedPlane = ConstrainedSketch(Plane.XY().offset(1));
    for (point in shifted.points()) {
      shiftedPlane.addPoint(point);
    }
    for (entity in shifted.entities()) {
      shiftedPlane.addEntity(entity);
    }
    for (constraint in shifted.constraints()) {
      shiftedPlane.addConstraint(constraint);
    }
    final shiftedProfile = mismatch.add(ConstrainedSketchFeature(shiftedPlane));
    mismatch.add(SheetCutFeature(mismatchedBase, shiftedProfile, 1));
    var planeRefused = false;
    try {
      mismatch.recompute();
    } catch (error:Exception) {
      final failure = error as? RecomputeError;
      if (failure != null) {
        final diagnosis = failure.cause as? SheetDiagnosis;
        if (diagnosis != null) planeRefused = diagnosis.code == "sheet.cut-plane";
      }
    }
    check(planeRefused, "cut sketch off the authored wall side is diagnosed");
    mismatch.close();
    return assertions;
  }
  static function main():Void {
    trace("Sheet cut smoke passed (" + run() + " assertions)");
  }
}
