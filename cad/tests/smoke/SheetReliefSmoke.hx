import CadKit;
import materia.cad.Shape;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.RecomputeError;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.recording.DocumentBuilder;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import materia.cad.sheetmetal.FlangePosition;
import materia.cad.sheetmetal.LengthSpec;
import materia.cad.sheetmetal.ReliefGeometry;
import materia.cad.sheetmetal.ReliefSizing;
import materia.cad.sheetmetal.ReliefType;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeFlangeFeature;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.material.sheetmetal.SheetDiagnosis;

/** Exact bend-end slots preserve straight attachments and explicit cap radii. */
class SheetReliefSmoke {
  static var assertions:Int = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void {
    check(Math.abs(actual - expected) < 1e-7, message);
  }
  static function sketch():ConstrainedSketch {
    final result = ConstrainedSketch();
    final points = [[0.0, 0.0], [20.0, 0.0], [20.0, 10.0], [0.0, 10.0]];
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
        if (edge.identity == "sketch:edge0") return face;
      } catch (error:Exception) {
        if (!(error is SheetDiagnosis)) {
          face.close();
          throw error;
        }
      }
      face.close();
    }
    throw "missing relief test attachment";
  }
  static function documentCases():Void {
    for (type in [ReliefType.Rectangular, ReliefType.Obround]) {
      for (sizing in [
        ReliefSizing.Absolute,
        ReliefSizing.ThicknessRatio
      ]) {
        final document = Document();
        final source = document.add(ConstrainedSketchFeature(sketch()));
        final base = document.add(SheetBaseFeature(source, SheetDemoParts.materialA()));
        document.recompute();
        final flange = document.add(SheetEdgeFlangeFeature(base,
          [pick(base)],
          10,
          Math.PI / 2,
          null,
          {
            lengthSpec: Leg,
            position: BendOutside,
            offset: 0,
            gap1: 3,
            gap2: 4,
            extend1: 0,
            extend2: 0,
            reliefType: type,
            reliefSizing: sizing,
            reliefWidth: sizing == Absolute ? 2 : 1,
            reliefDepth: sizing == Absolute ? 3 : 2
          }));
        document.setOutput(flange);
        document.recompute();
        final graph = flange.sheet();
        final width = sizing == Absolute ? 2.0 : 1.5;
        final removed = type == Rectangular ? 2 * width * 3 : 2 * width * (3 - width / 2) + Math.PI * width * width / 4;
        near(graph.wall(1).outline.area(), 200 - removed, "document derives exact parent relief area");
        near(graph.wall(flange.wallIds()[0]).outline.area(),
          130,
          "reliefs preserve requested flange width through extensions");
        near(graph.evaluate(graph.folded()).bend(graph.bends()[0].id).width,
          13 - 2 * width,
          "reliefs trim bend ends explicitly");
        check(CadKit.shapeValidChecked(SheetMetalSmoke.shapeOf(flange).borrowHandle()) != 0,
          "relieved folded solid is valid");
        final flat = SheetSolid.build(graph, graph.flat());
        check(CadKit.shapeValidChecked(flat.borrowHandle()) != 0, "relieved flat solid is valid");
        flat.close();
        final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
        final restored =
          loaded.featureById(flange.id.toInt()) as? SheetEdgeFlangeFeature;
        if (restored == null) throw "unexpected restored relief feature";
        check(restored.reliefType == type && restored.reliefSizing == sizing, "typed relief enums round trip");
        near(restored.reliefWidth.value, flange.reliefWidth.value, "authored relief dimension round trips");
        check(SheetMetalSmoke.shapeOf(restored).elementNames(CadKit.ShapeKind.Face).join("|")
          == SheetMetalSmoke.shapeOf(flange).elementNames(CadKit.ShapeKind.Face).join("|"),
          "relief native names round trip");
        final originalNames = SheetMetalSmoke.shapeOf(flange).elementNames(CadKit.ShapeKind.Face).join("|");
        if (sizing == ThicknessRatio) {
          base.thickness.set(3);
          document.recompute();
          final changed = flange.sheet();
          near(changed.evaluate(changed.folded()).bend(changed.bends()[0].id).width,
            7,
            "ratio relief width follows thickness");
          check(CadKit.shapeValidChecked(SheetMetalSmoke.shapeOf(flange).borrowHandle()) != 0,
            "thickness-derived relief rebuild remains valid");
          check(SheetMetalSmoke.shapeOf(flange).elementNames(CadKit.ShapeKind.Face).join("|") == originalNames,
            "relief names survive thickness-derived geometry edits");
        }
        final volume = SheetMetalSmoke.shapeOf(flange).volume();
        final parentArea = flange.sheet().wall(1).outline.area();
        flange.reliefWidth.set(100);
        var refused = false;
        try {
          document.recompute();
        } catch (error:Exception) {
          final failure = error as? RecomputeError;
          if (failure != null) {
            final diagnosis = failure.cause as? SheetDiagnosis;
            if (diagnosis != null) refused = diagnosis.code == "sheet.invalid-relief";
          }
        }
        check(refused, "oversized relief has a specific diagnosis");
        near(SheetMetalSmoke.shapeOf(flange).volume(), volume, "failed relief edit retains the committed solid");
        near(flange.sheet().wall(1).outline.area(), parentArea, "failed relief edit retains the committed graph");
        check(document.undo(), "invalid relief edit can be undone");
        document.recompute();
        loaded.close();
        document.close();
      }
    }
  }
  public static function run():Int {
    assertions = 0;
    final source = WallOutline.rectangle(20, 10);
    final boundary = source.segment(0, 0);
    final rectangle = ReliefGeometry.cut(source, boundary, {type: Rectangular, width: 2, depth: 3}, "test");
    near(rectangle.area(), 188, "two rectangular reliefs remove width times depth");
    final rounded = ReliefGeometry.cut(source, boundary, {type: Obround, width: 2, depth: 3}, "test");
    near(rounded.area(), 192 - Math.PI, "obround relief area retains exact semicircular caps");
    var arcs = 0;
    for (segment in rounded.loops()[0]) {
      if (!segment.isLine()) {
        arcs++;
        near(segment.radius, 1, "relief cap radius is half the width");
      }
    }
    check(arcs == 2, "both round relief caps survive as arcs");
    final internal = ReliefGeometry.cut(source, boundary, {type: Rectangular, width: 2, depth: 3, gap1: 3, gap2: 4},
      "internal");
    near(internal.area(), 188, "internal relief slots retain material beyond the gaps");
    var invalid = false;
    try {
      ReliefGeometry.cut(source, boundary, {type: Obround, width: 4, depth: 1}, "invalid");
    } catch (error:Exception) {
      final diagnosis = error as? SheetDiagnosis;
      if (diagnosis != null) invalid = diagnosis.code == "sheet.invalid-relief";
    }
    check(invalid, "round cap must fit the explicit depth");
    final builder = DocumentBuilder();
    final length = builder.length("relief.leg", 10);
    final angle = builder.angle("relief.angle", Math.PI / 2);
    final sourceFeature = builder.constrainedSketch(sketch(), Map());
    final base = builder.sheetBase(sourceFeature, SheetDemoParts.materialA());
    SheetMetalSmoke.docOf(base).recompute();
    final output = builder.sheetEdgeFlange(base,
      [pick(base)],
      length,
      angle,
      null,
      {
        lengthSpec: Leg,
        position: BendOutside,
        offset: 0,
        gap1: 3,
        gap2: 4,
        extend1: 0,
        extend2: 0,
        reliefType: Obround,
        reliefSizing: ThicknessRatio,
        reliefWidth: 1,
        reliefDepth: 2
      });
    builder.output(output);
    final built = builder.finish();
    check(output.reliefType == Obround && output.reliefSizing == ThicknessRatio, "builder keeps typed relief choices");
    near(output.sheet().evaluate(output.sheet().folded()).bend(output.bendIds()[0]).width,
      10,
      "builder derives attachment from ratio dimensions");
    built.close();
    documentCases();
    return assertions;
  }
  static function main():Void {
    trace("Sheet relief smoke passed (" + run() + " assertions)");
  }
}
