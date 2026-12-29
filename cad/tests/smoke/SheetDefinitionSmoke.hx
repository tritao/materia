import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.ReliefGeometry;
import materia.cad.sheetmetal.ReliefType;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetChecks;
import materia.cad.sheetmetal.SheetCutGeometry;
import materia.cad.sheetmetal.SheetDefinitionCodec;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sheetmetal.SheetState;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.ir.SheetDefinition.SheetDefinitions;
import materia.cad.sheetmetal.process.CalibrationEntry;
import materia.cad.sheetmetal.process.CalibrationTable;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Portable graphs retain developed material, cut seams, stock rules and folded kinematics. */
class SheetDefinitionSmoke {
  static var checks:Int = 0;

  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }

  static function near(a:Float, b:Float, label:String):Void
    check(Math.isFinite(a) && Math.isFinite(b) && Math.abs(a - b) < 1e-5, label + ': $a != $b');

  static function vector(a:Vector, b:Vector, label:String):Void {
    near(a.x, b.x, label + " x");
    near(a.y, b.y, label + " y");
    near(a.z, b.z, label + " z");
  }

  static function restored(source:Sheet):Sheet
    return SheetDefinitionCodec.restore(SheetDefinitions.decode(SheetDefinitions.encode(SheetDefinitionCodec.describe(source))));

  static function compare(source:Sheet):Void {
    final copy = restored(source);
    final beforeFlat = FlatPattern.of(source);
    final afterFlat = FlatPattern.of(copy);
    near(afterFlat.area(), beforeFlat.area(), "Developed material survives the saved graph");
    vector(afterFlat.plane.xDirection, beforeFlat.plane.xDirection, "Authored grain sets the same developed axis");
    final beforeFindings = SheetChecks.of(source).findings();
    final afterFindings = SheetChecks.of(copy).findings();
    check(beforeFindings.length == afterFindings.length,
      "Manufacturability findings survive restored cut/relief purpose");
    for (i in 0...beforeFindings.length) {
      check(beforeFindings[i].code == afterFindings[i].code && beforeFindings[i].assumed == afterFindings[i].assumed,
        "The restored graph retains the same named manufacturing rules");
    }
    check(copy.walls().length == source.walls().length && copy.bends().length == source.bends().length,
      "Graph identity counts survive");
    for (fraction in [0.0, 0.5, 1.0]) {
      final state = SheetState();
      for (bend in source.bends()) {
        state.set(bend.id, bend.angle * fraction);
      }
      final before = source.evaluate(state);
      final after = copy.evaluate(state);
      for (wall in source.walls()) {
        final a = before.wall(wall.id).plane;
        final b = after.wall(wall.id).plane;
        vector(a.origin, b.origin, "Folded wall origin");
        vector(a.xDirection, b.xDirection, "Folded wall axis");
        vector(a.normal, b.normal, "Folded wall normal");
      }
      final a = SheetSolid.build(source, state);
      defer a.close();
      final b = SheetSolid.build(copy, state);
      defer b.close();
      near(a.volume(), b.volume(), "Actual solid material survives graph persistence");
    }
    for (bend in source.bends()) {
      check(copy.isRipped(bend.id) == source.isRipped(bend.id), "Rip connectivity survives");
      near(copy.bendAllowance(copy.bend(bend.id)), source.bendAllowance(bend),
        "Allowance is rebuilt from restored stock");
    }
  }

  public static function run():Int {
    checks = 0;
    for (source in [SheetDemoParts.p1(), SheetDemoParts.p2(), SheetDemoParts.p3(), SheetDemoParts.p4()])
      compare(source);
    final placement = Location(Plane(Vector(25, -70, 11), Vector(0, 1, 0), Vector.Z()));
    final placedPart = SheetBuilder(SheetDemoParts.materialA(), placement);
    final placed = placedPart.sheet;
    final wall = placedPart.wall(WallOutline.rectangle(40, 20));
    final circle = WallOutline([Segment.arc(Vec2(20, 10), 2, 0, 2 * Math.PI)]);
    compare(SheetCutGeometry.apply(placed, wall.id, circle, "round-hole"));
    final source = SheetDemoParts.p1();
    final bend = source.bends()[0];
    final allowance = source.bendAllowance(bend);
    final seamHole = WallOutline([Segment.arc(Vec2(bend.edgeA.span.start.x + allowance / 2, 50), 4, 0,
      2 * Math.PI)]);
    compare(SheetCutGeometry.apply(source, bend.wallA, seamHole, "seam-hole"));
    final rippedPart = SheetBuilder(SheetDemoParts.materialA());
    final ripped = rippedPart.sheet;
    final ring = [for (_ in 0...4) rippedPart.wall(WallOutline.rectangle(10, 3))];
    final seams = [for (i in 0...4) rippedPart.bend(ring[i].id, WallEdge(1), ring[(i + 1) % 4].id,
      WallEdge(3), Math.PI / 2, 1)];
    ripped.rip(seams[3].id);
    compare(ripped);
    final outline = WallOutline.rectangle(40, 20);
    final relief = ReliefGeometry.cut(outline, outline.segment(0, 1),
      {type: Rectangular, width: 1, depth: 2}, "flange");
    final relievedPart = SheetBuilder(SheetDemoParts.materialA());
    final relieved = relievedPart.sheet;
    relievedPart.wall(relief);
    compare(relieved);
    final tooling = ProcessTooling("acute", "v12", 0.6, Math.PI / 6, 12, Math.PI / 6, 0.5);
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
    final stock = SheetMaterial("process-steel", 1.5, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: ProcessBendRule(tooling, table, "lot-a"),
      mechanical: {uts: 400, yield: 250, youngs: 205000},
      grainAngle: 0.7
    });
    final calibrated = SheetDemoParts.p3(stock);
    compare(calibrated);
    near(restored(calibrated).material.defaultRadius(Math.PI / 2), 2,
      "Restored measured radius is used by the process rule");
    return checks;
  }

  static function main():Void trace("Sheet definition smoke passed (" + run() + " assertions)");
}
