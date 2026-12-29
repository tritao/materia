import CadKit;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.CornerJoin;
import materia.cad.sheetmetal.CornerRelief;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetContourEdit;
import materia.cad.sheetmetal.SheetCorner;
import materia.cad.sheetmetal.SheetCutGeometry;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetFlange;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.material.sheetmetal.SheetDiagnosis;

/** Corner closure checks real slab positions, one blank, stable datums and atomic failures. */
class SheetCornerSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) < 1e-8, label + ": " + actual + " != " + expected);
  }
  static function diagnosis(code:String, action:() -> Void):Void {
    checks++;
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      if (failure.code == code) return;
      throw failure;
    }
    throw "Expected " + code;
  }
  static function source():Sheet {
    final basePart = SheetBuilder(SheetDemoParts.materialA());
    final base = basePart.sheet;
    final wall = basePart.wall(WallOutline.rectangle(80, 100));
    final first = SheetFlange.add(base,
      {wall: wall.id, edge: WallEdge(1), wallId: basePart.nextWall(), bendId: basePart.nextBend()}, 25,
      Math.PI / 2, 1);
    return SheetFlange.add(first,
      {wall: wall.id, edge: WallEdge(2), wallId: basePart.nextWall(), bendId: basePart.nextBend()}, 25,
      Math.PI / 2, 1);
  }
  public static function run():Int {
    checks = 0;
    final graph = source();
    final first = SheetEdgeReference(2, "flange:end");
    final second = SheetEdgeReference(3, "flange:start");
    for (join in [CornerJoin.Gap, CornerJoin.OverlapFirst, CornerJoin.OverlapSecond]) {
      for (relief in [CornerRelief.Round, CornerRelief.Square]) {
        final closed = SheetCorner.apply(graph,
          first, second, {
            join: join,
            gap: 0.5,
            overlap: join == Gap ? 0 : 2,
            relief: relief,
            reliefSize: 8
          }, "closed-corner");
        final folded = closed.evaluate(closed.folded());
        final a = first.resolve(closed);
        final b = second.resolve(closed);
        final firstPoint = closed.wall(2).outline.segment(a.loop, a.segment).point(0.5);
        final secondPoint = closed.wall(3).outline.segment(b.loop, b.segment).point(0.5);
        // R=1, T=1.5: mate near face is base edge +1; far face is base edge +2.5.
        near(folded.wall(2).plane.toWorld(Vector(firstPoint.x, firstPoint.y)).y,
          join == OverlapFirst ? 104.5 : 100.5,
          "first end clears or overlaps the real mate slab");
        near(folded.wall(3).plane.toWorld(Vector(secondPoint.x, secondPoint.y)).x,
          join == OverlapSecond ? 84.5 : 80.5,
          "second end clears or overlaps the real mate slab");
        for (bend in closed.bends()) {
          near(bend.edgeA.span.length(),
            graph.bend(bend.id).edgeA.span.length(),
            "closure preserves nominal parent seam");
          near(bend.edgeB.span.length(),
            graph.bend(bend.id).edgeB.span.length(),
            "closure preserves nominal child seam");
        }
        final flat = FlatPattern.of(closed);
        var area = 0.0;
        for (domain in flat.domains()) area += domain.outline.area();
        near(flat.area(), area, "closed corner develops without overlapping material");
        check(flat.regions().length == 1, "closed corner remains one blank");
        final partial = closed.folded();
        partial.set(1, Math.PI / 4);
        for (state in [closed.folded(), closed.flat(), partial]) {
          final solid = SheetSolid.build(closed, state);
          defer solid.close();
          check(CadKit.shapeValidChecked(solid.borrowHandle()) != 0, "closed corner has valid native geometry");
        }
      }
    }
    // A larger stand-off trims both ends; the matching larger relief repairs their seams atomically.
    final trimmed = SheetCorner.apply(graph, first, second,
      {join: Gap, gap: 4, overlap: 0, relief: Round, reliefSize: 20}, "trimmed-corner");
    check(trimmed.wall(2).outline.area() < graph.wall(2).outline.area(), "large gap trims the first flange");
    check(trimmed.wall(3).outline.area() < graph.wall(3).outline.area(), "large gap trims the second flange");
    trimmed.evaluate(trimmed.folded());
    diagnosis("sheet.edge-selection", () -> {
      SheetCorner.apply(graph,
        SheetEdgeReference(2, "removed"),
        second,
        {join: Gap, gap: 0.5, overlap: 0, relief: Round, reliefSize: 8},
        "invalid");
    });
    diagnosis("sheet.corner-adjacency", () -> {
      SheetCorner.apply(graph, first, first, {join: Gap, gap: 0.5, overlap: 0, relief: Round, reliefSize: 8},
        "invalid");
    });
    diagnosis("sheet.cut-seam-mismatch", () -> {
      SheetCorner.apply(graph, first, second, {join: Gap, gap: 5, overlap: 0, relief: Round, reliefSize: 8},
        "insufficient-relief");
    });
    diagnosis("sheet.duplicate-contour-edit", () -> {
      SheetCutGeometry.applyEdits(graph,
        [SheetContourEdit(2, graph.wall(2).outline), SheetContourEdit(2, graph.wall(2).outline)],
        []);
    });
    near(graph.wall(1).outline.area(), 8000, "closure and rejected edits leave source root unchanged");
    near(graph.wall(2).outline.area(), 2500, "closure and rejected edits leave source first flange unchanged");
    near(graph.wall(3).outline.area(), 2000, "closure and rejected edits leave source second flange unchanged");
    return checks;
  }
  static function main():Void {
    trace("Sheet corner smoke passed (" + run() + " assertions)");
  }
}
