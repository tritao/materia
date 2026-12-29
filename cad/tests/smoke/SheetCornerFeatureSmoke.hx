import CadKit;
import materia.cad.Shape;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.RecomputeError;
import materia.cad.parametric.recording.Dimension;
import materia.cad.parametric.recording.DocumentBuilder;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import materia.cad.sheetmetal.CornerJoin;
import materia.cad.sheetmetal.CornerRelief;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetCornerFeature;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.material.sheetmetal.SheetDiagnosis;

/** Production corner chains preserve picks, shared dimensions, names and atomic save/edit behavior. */
class SheetCornerFeatureSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) < 1e-8, label + ": " + actual + " != " + expected);
  }
  static function rectangle():ConstrainedSketch {
    final result = ConstrainedSketch();
    final points = [[0.0, 0.0], [80.0, 0.0], [80.0, 100.0], [0.0, 100.0]];
    for (i in 0...4) {
      result.addPoint(SketchPoint("p" + i, points[i][0], points[i][1]));
      result.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      result.addEntity(SketchEntity.line("e" + i, "p" + i, "p" + ((i + 1) % 4)));
    }
    return result;
  }
  static function pick(feature:SheetFeature, wall:Int, identity:String):SheetEdgeReference {
    final face = sideFace(feature, wall, identity);
    final edge = SheetEdgeReference.fromFace(feature.sheet(), face);
    face.close();
    return edge;
  }
  static function sideFace(feature:SheetFeature, wall:Int, identity:String):Shape {
    final graph = feature.sheet();
    final shape = SheetMetalSmoke.shapeOf(feature);
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      try {
        final selected = SheetEdgeReference.fromFace(graph, face);
        if (selected.wall == wall && selected.identity == identity) return face;
      } catch (_:SheetDiagnosis) {
        // Skip faces that do not correspond to a sheet edge reference.
      }
      face.close();
    }
    throw "Missing corner test side " + identity;
  }
  static function names(feature:SheetFeature):String {
    final result = SheetMetalSmoke.shapeOf(feature).elementNames(CadKit.ShapeKind.Face).copy();
    std.Comparison.sort(result);
    return result.join("\n");
  }
  public static function run():Int {
    checks = 0;
    for (join in [CornerJoin.Gap, CornerJoin.OverlapFirst, CornerJoin.OverlapSecond]) {
      for (relief in [
        CornerRelief.Round,
        CornerRelief.Square
      ]) {
        final builder = DocumentBuilder();
        final sketch = builder.constrainedSketch(rectangle(), Map());
        final base = builder.sheetBase(sketch, SheetDemoParts.materialA());
        SheetMetalSmoke.docOf(base).recompute();
        final leg = builder.length("corner.leg", 25);
        final angle = builder.angle("corner.angle", Math.PI / 2);
        final radius = builder.length("corner.radius", 1);
        final first = builder.sheetEdgeFlange(base, [pick(base, 1, "sketch:e1")], leg, angle, radius);
        SheetMetalSmoke.docOf(base).recompute();
        final second = builder.sheetEdgeFlange(first, [pick(first, 1, "sketch:e2")], leg, angle, radius);
        SheetMetalSmoke.docOf(base).recompute();
        final targetA = pick(second, first.wallIds()[0], "flange:end");
        final targetB = pick(second, second.wallIds()[0], "flange:start");
        final gap = builder.length("corner.gap", 0.5);
        final size = builder.length("corner.relief", 8);
        final overlap:Null<Dimension> = join == Gap ? null : builder.length("corner.overlap", 2);
        final corner = builder.sheetCorner(second, targetA, targetB, {
          gap: gap,
          relief: relief,
          reliefSize: size,
          join: join,
          overlap: overlap
        });
        builder.output(corner);
        final document = builder.finish();
        defer document.close();
        check(corner.serializationType() == "sheet-corner", "corner is a production feature");
        final savedNames = names(corner);
        final originalArea = FlatPattern.of(corner.sheet()).area();
        final saved = DocumentCodec.encode(document);
        final loaded = DocumentCodec.decode(saved);
        {
          defer loaded.close();
          final restored =
            loaded.featureById(corner.id.toInt()) as? SheetCornerFeature;
          if (restored == null) throw "Wrong restored corner feature type";
          check(restored.join == join && restored.relief == relief,
            "wire enums retain corner arrangement and relief shape");
          check(restored.first.wall == targetA.wall && restored.first.identity == targetA.identity
            && restored.second.wall == targetB.wall && restored.second.identity == targetB.identity,
            "saved corner picks retain authored identities");
          near(FlatPattern.of(restored.sheet()).area(), originalArea, "saved corner derives the same developed blank");
          check(names(restored) == savedNames, "saved corner derives the same native face names");
          check(DocumentCodec.encode(loaded) == saved, "current corner document round trip is byte identical");
        }
        gap.set(0.75);
        document.recompute();
        near(corner.gap.value, 0.75, "named gap binds to the corner parameter");
        check(names(corner) == savedNames, "gap edit retains native face identities");
        check(document.undo(), "gap edit is undoable");
        document.recompute();
        near(FlatPattern.of(corner.sheet()).area(), originalArea, "undo restores exact corner development");
        check(document.redo(), "gap edit is redoable");
        document.recompute();
        near(corner.gap.value, 0.75, "redo restores corner gap");
        leg.set(26);
        document.recompute();
        check(corner.sheet().walls().length == 3 && corner.sheet().bends().length == 2,
          "upstream flange edit retains corner graph identities");
        check(names(corner) == savedNames, "upstream flange edit retains corner native names");
        final published = corner.currentShape();
        final beforeArea = FlatPattern.of(corner.sheet()).area();
        gap.set(-1);
        var refused = false;
        try {
          document.recompute();
        } catch (failure:RecomputeError) {
          final diagnosis = failure.cause as? SheetDiagnosis;
          refused = diagnosis != null && diagnosis.code == "sheet.invalid-corner-dimension";
        }
        check(refused, "invalid gap names its failed corner dimension");
        check(corner.currentShape() == published, "failed corner edit retains the committed solid");
        near(FlatPattern.of(corner.sheet()).area(), beforeArea, "failed corner edit retains the committed graph");
        check(document.undo(), "failed corner edit remains undoable");
        document.recompute();
      }
    }
    return checks;
  }
  static function main():Void {
    trace("Sheet corner feature smoke passed (" + run() + " assertions)");
  }
}
