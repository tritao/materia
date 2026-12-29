import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.OutlineBoolean;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetCutGeometry;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Exact flat blank union, independent tray contour, interrupted fold lines and authored grain frames. */
class SheetFlatPatternSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String):Void {
    check(Math.abs(actual - expected) < 1e-8, label + ": expected " + expected + ", got " + actual);
  }
  static function rectangle(width:Float, height:Float):ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final points = [[0.0, 0.0], [width, 0.0], [width, height], [0.0, height]];
    for (i in 0...4) {
      sketch.addPoint(SketchPoint("p" + i, points[i][0], points[i][1]));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      sketch.addEntity(SketchEntity.line("edge" + i, "p" + i, "p" + ((i + 1) % 4)));
    }
    return sketch;
  }
  public static function run():Int {
    checks = 0;
    for (part in [
      SheetDemoParts.p1(),
      SheetDemoParts.p2(),
      SheetDemoParts.p3(),
      SheetDemoParts.p4(),
      SheetDemoParts.p5()
    ]) {
      final pattern = FlatPattern.of(part);
      near(pattern.regions().length, 1, "developed material has one connected blank");
      var area = 0.0;
      for (wall in part.walls()) area += wall.outline.area();
      for (bend in part.bends()) area += part.bendAllowance(bend) * bend.edgeA.span.length();
      near(pattern.area(), area, "blank exact area equals its material domains");
      var last = 0;
      for (bend in pattern.bends()) {
        check(bend.id > last, "bend table follows permanent id order");
        last = bend.id;
        near(bend.length(), part.bend(bend.id).edgeA.span.length(), "uncut material fold length");
      }
    }
    final tray = FlatPattern.of(SheetDemoParts.p5());
    final allowance = Math.PI / 2 * (1 + 0.38 * 1.5);
    final depth = 22.5 + allowance;
    near(tray.area(), 145 * 95 - 16 + 464 * depth, "hand-computed P5 blank area");
    final bounds = tray.bounds();
    near(bounds.minX, -depth, "P5 left flange extent");
    near(bounds.maxX, 145 + depth, "P5 right flange extent");
    near(bounds.minY, -depth, "P5 lower flange extent");
    near(bounds.maxY, 95 + depth, "P5 upper flange extent");
    final expectedTray = WallOutline.polygon([
      Vec2(2, -depth),
      Vec2(143, -depth),
      Vec2(143, 2),
      Vec2(145 + depth, 2),
      Vec2(145 + depth, 93),
      Vec2(143, 93),
      Vec2(143, 95 + depth),
      Vec2(2, 95 + depth),
      Vec2(2, 93),
      Vec2(-depth, 93),
      Vec2(-depth, 2),
      Vec2(2, 2)
    ]);
    near(OutlineBoolean.regions(tray.regions()[0], expectedTray, "expected-tray").length,
      0,
      "P5 has no material outside the hand-computed outline");
    near(OutlineBoolean.regions(expectedTray, tray.regions()[0], "actual-tray").length,
      0,
      "P5 fills the hand-computed outline");
    final source = SheetDemoParts.p1();
    final bend = source.bends()[0];
    final ba = source.bendAllowance(bend);
    final circle = WallOutline([Segment.arc(Vec2(57.5 + ba / 2, 50), 2, 0, 2 * Math.PI)], [], [["circle"]]);
    final cut = SheetCutGeometry.apply(source, 1, circle, "flat-hole");
    final pattern = FlatPattern.of(cut);
    near(pattern.area(),
      FlatPattern.of(source).area() - 4 * Math.PI,
      "one exact circle crosses three developed domains");
    near(pattern.regions()[0].loops().length, 2, "cross-bend cut becomes one exact blank hole");
    near(pattern.bends()[0].lines().length, 2, "fold marking avoids the cut hole");
    near(pattern.bends()[0].length(), 96, "effective material bend length");
    final ring = WallOutline([Segment.arc(Vec2(0, 0), 5, 0, 2 * Math.PI)],
      [[Segment.arc(Vec2(0, 0), 4, 0, -2 * Math.PI)]]);
    final innerRing = WallOutline([Segment.arc(Vec2(0, 0), 2, 0, 2 * Math.PI)],
      [[Segment.arc(Vec2(0, 0), 1, 0, -2 * Math.PI)]]);
    near(OutlineBoolean.union(ring, innerRing).length, 2, "nested disconnected rings retain the nearest hole owner");
    final stock = SheetDemoParts.materialA();
    final grained = SheetMaterial(stock.id,
      stock.thickness,
      {
        kFactors: stock.kFactors,
        process: stock.process,
        mechanical: stock.mechanical,
        defaultRadiusRatio: stock.defaultRadiusRatio,
        minRadiusRatio: stock.minRadiusRatio,
        grainAngle: Math.PI / 2
      });
    final document = Document();
    final profile = document.add(ConstrainedSketchFeature(rectangle(20, 10)));
    final base = document.add(SheetBaseFeature(profile, grained));
    document.setOutput(base);
    document.recompute();
    final grainPattern = FlatPattern.of(base.sheet());
    final grainBounds = grainPattern.bounds();
    near(grainBounds.maxX - grainBounds.minX, 10, "blank X follows grain");
    near(grainBounds.maxY - grainBounds.minY, 20, "grain frame rotates the stock rectangle exactly");
    final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
    final restored = loaded.featureById(base.id.toInt()) as? SheetBaseFeature;
    if (restored == null) throw "unexpected saved grained base";
    final angle = restored.stock().grainAngle;
    if (angle == null) throw "lost authored grain";
    near(angle, Math.PI / 2, "typed grain snapshot round trip");
    final diagonalStock = SheetMaterial(stock.id,
      stock.thickness,
      {
        kFactors: stock.kFactors,
        process: stock.process,
        mechanical: stock.mechanical,
        defaultRadiusRatio: stock.defaultRadiusRatio,
        minRadiusRatio: stock.minRadiusRatio,
        grainAngle: -Math.PI / 4
      });
    final diagonal = diagonalStock.grainAngle;
    if (diagonal == null) throw "missing diagonal grain";
    near(diagonal, 3 * Math.PI / 4, "undirected grain normalizes modulo pi");
    final diagonalSheetPart = SheetBuilder(diagonalStock);
    final diagonalSheet = diagonalSheetPart.sheet;
    diagonalSheetPart.wall(WallOutline.rectangle(20, 10));
    final diagonalPattern = FlatPattern.of(diagonalSheet);
    final diagonalBounds = diagonalPattern.bounds();
    near(diagonalBounds.maxX - diagonalBounds.minX, 30 / Math.sqrt(2), "arbitrary grain blank width");
    near(diagonalBounds.maxY - diagonalBounds.minY, 30 / Math.sqrt(2), "arbitrary grain blank height");
    near(diagonalPattern.plane.xDirection.x, -1 / Math.sqrt(2), "exported plane follows diagonal rolling axis");
    loaded.close();
    document.close();
    return checks;
  }
  static function main():Void {
    trace("Flat pattern smoke passed (" + run() + " assertions)");
  }
}
