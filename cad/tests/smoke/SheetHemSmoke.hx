import CadKit;
import materia.cad.Shape;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.recording.DocumentBuilder;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import materia.cad.sheetmetal.HemGeometry;
import materia.cad.sheetmetal.HemSpec;
import materia.cad.sheetmetal.HemType;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetHem;
import materia.cad.sheetmetal.SheetHemFeature;
import materia.cad.sheetmetal.SheetSide;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.material.sheetmetal.SheetDiagnosis;

/** Return flange states use exact zero-contact geometry and a solved circular teardrop bulb. */
class SheetHemSmoke {
  static var assertions:Int = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void {
    check(Math.abs(actual - expected) < 1e-7, message);
  }
  static function diagnosis(code:String, action:() -> Void):Void {
    var refused = false;
    try {
      action();
    } catch (error:Exception) {
      final failure = error as? SheetDiagnosis;
      if (failure != null) refused = failure.code == code;
    }
    check(refused, "hem diagnoses " + code);
  }
  static function sketch():ConstrainedSketch {
    final result = ConstrainedSketch();
    final points = [[0.0, 0.0], [30.0, 0.0], [30.0, 20.0], [0.0, 20.0]];
    for (i in 0...4) {
      result.addPoint(SketchPoint("p" + i, points[i][0], points[i][1]));
      result.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      result.addEntity(SketchEntity.line("edge" + i, "p" + i, "p" + ((i + 1) % 4)));
    }
    return result;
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
        final edge = SheetEdgeReference.fromFace(graph, face);
        if (edge.identity == "sketch:edge1") return face;
      } catch (error:Exception) {
        if (!(error is SheetDiagnosis)) {
          face.close();
          throw error;
        }
      }
      face.close();
    }
    throw "missing hem test side";
  }
  static function names(feature:SheetHemFeature):String {
    final result = SheetMetalSmoke.shapeOf(feature).elementNames(CadKit.ShapeKind.Face).copy();
    std.Comparison.sort(result);
    return result.join("|");
  }
  static function documentCases():Void {
    for (spec in [HemSpec.Closed,
      HemSpec.Open(2), HemSpec.Teardrop(0, null), HemSpec.Teardrop(0.2, 1.2)]) {
      for (side in [
        SheetSide.A,
        SheetSide.B
      ]) {
        final document = Document();
        final source = document.add(ConstrainedSketchFeature(sketch()));
        final base = document.add(SheetBaseFeature(source, SheetDemoParts.materialA()));
        document.recompute();
        final feature = document.add(SheetHemFeature(base, [pick(base)], spec, 10, side));
        document.setOutput(feature);
        document.recompute();
        final originalNames = names(feature);
        check(CadKit.shapeValidChecked(SheetMetalSmoke.shapeOf(feature).borrowHandle()) != 0, "document hem is valid");
        final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
        final restored = loaded.featureById(feature.id.toInt()) as? SheetHemFeature;
        if (restored == null) throw "unexpected saved hem type";
        check(restored.type == feature.type && restored.side == side, "typed hem choice and side round trip");
        near(restored.sheet().bend(restored.bendIds()[0]).radius,
          feature.sheet().bend(feature.bendIds()[0]).radius,
          "derived hem radius round trips");
        check(names(restored) == originalNames, "hem face names round trip");
        check(restored.wallIds()[0] == feature.wallIds()[0] && restored.bendIds()[0] == feature.bendIds()[0],
          "hem authored ids round trip");
        feature.length.set(11);
        document.recompute();
        near(feature.sheet().wall(feature.wallIds()[0]).outline.area(), 220, "hem length parameter edits return area");
        check(names(feature) == originalNames, "hem length edits preserve surviving face names");
        check(document.undo(), "undo hem length edit");
        document.recompute();
        near(feature.length.value, 10, "undo restores hem dimensions");
        check(document.redo(), "redo hem length edit");
        document.recompute();
        if (feature.type == HemType.Teardrop && feature.radius == null) {
          base.thickness.set(3);
          document.recompute();
          near(feature.sheet().bend(feature.bendIds()[0]).radius, 2, "hem default bulb radius derives from thickness");
        }
        loaded.close();
        document.close();
      }
    }
    final builder = DocumentBuilder();
    final length = builder.length("hem.return", 10);
    final source = builder.constrainedSketch(sketch(), Map());
    final base = builder.sheetBase(source, SheetDemoParts.materialA());
    SheetMetalSmoke.docOf(base).recompute();
    final output = builder.sheetHem(base, [pick(base)], HemSpec.Open(2), length);
    builder.output(output);
    final document = builder.finish();
    length.set(12);
    document.recompute();
    near(output.length.value, 12, "hem builder binds the shared return length");
    document.close();
  }
  public static function run():Int {
    assertions = 0;
    for (type in [HemType.Closed, HemType.Open, HemType.Teardrop]) {
      for (side in [SheetSide.A, SheetSide.B]) {
        final graphPart = SheetBuilder(SheetDemoParts.materialA());
        final graph = graphPart.sheet;
        final wall = graphPart.wall(WallOutline.rectangle(30, 20));
        final gap = type == Open ? 2.0 : 0.0;
        final hem = SheetHem.add(graph,
          {wall: wall.id, edge: WallEdge(1), wallId: graphPart.nextWall(), bendId: graphPart.nextBend()}, type, 10,
          gap,
          side);
        final bend = hem.bends()[0];
        near(bend.radius, type == Closed ? 0 : 1, "hem radius follows its type");
        check((side == A && bend.angle > 0) || (side == B && bend.angle < 0), "hem side selects the fold sign");
        if (type == Teardrop) {
          near(bend.radius * (1 - Math.cos(Math.abs(bend.angle))) + 10 * Math.sin(Math.abs(bend.angle)),
            gap,
            "teardrop tip reaches its authored gap");
          check(Math.abs(bend.angle) > Math.PI, "teardrop return passes a half turn");
        }
        for (state in [hem.flat(), hem.flat().set(bend.id, bend.angle / 2), hem.folded()]) {
          final solid = SheetSolid.build(hem, state);
          check(CadKit.shapeValidChecked(solid.borrowHandle()) != 0, "exact hem flat/folded solid is valid");
          check(solid.subshapeCount(CadKit.ShapeKind.Solid) == 1, "hem material remains one solid");
          final currentAngle = Math.abs(state.angle(bend.id));
          near(solid.volume(),
            1200 + 20 * 1.5 * (Math.abs(bend.angle) * (bend.radius + 0.57) + currentAngle * 0.18),
            "hem state volume follows independent neutral-length integral");
          if (currentAngle > 0) {
            near(hem.evaluate(state).bend(bend.id).curvedNeutralRadius() * currentAngle,
              Math.abs(bend.angle) * (bend.radius + 0.57),
              "hem partial state conserves neutral length");
          }
          solid.close();
        }
      }
    }
    final opened = HemGeometry.derive(Teardrop, 10, 0.2, 1.5, 1);
    near(opened.radius * (1 - Math.cos(opened.angle)) + 10 * Math.sin(opened.angle),
      0.2,
      "teardrop supports an explicit tip gap");
    diagnosis("sheet.invalid-hem", () -> {
      HemGeometry.derive(Closed, 10, 1, 1.5, null);
    });
    diagnosis("sheet.invalid-hem", () -> {
      HemGeometry.derive(Open, 10, 0, 1.5, null);
    });
    diagnosis("sheet.invalid-hem", () -> {
      HemGeometry.derive(Teardrop, 10, 2, 1.5, 1);
    });
    diagnosis("sheet.hem-clearance", () -> {
      HemGeometry.derive(Teardrop, 0.1, 0, 1.5, 1);
    });
    diagnosis("sheet.invalid-angle", () -> {
      materia.cad.sheetmetal.BendDimensions.validate(1.5, 1, 2 * Math.PI);
    });
    documentCases();
    return assertions;
  }
  static function main():Void {
    trace("Sheet hem smoke passed (" + run() + " assertions)");
  }
}
