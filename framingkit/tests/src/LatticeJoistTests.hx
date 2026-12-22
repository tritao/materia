import archkit.Plan;
import framingkit.FabricationSheets;
import framingkit.LatticeJoist;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming;
import framingkit.SteelPreset;
import framingkit.WallSheathing;
import std.test.Expect;

function latticeSource():String return Embed.text("../../examples/lattice.hxd");

@:test function latticeJoistsMatchFreeCADGeometryCutsAndStock():Void {
  final captures:Array<Dynamic> = cast haxe.Json.parse(Embed.text("../fixtures/freecad-joists.json"));
  final system = SteelPreset.DEFAULT;
  for (capture in captures) {
    if (capture.assembly != "LATTICE_JOIST") continue;
    final members:Array<Dynamic> = cast capture.members;
    final bom:Array<Dynamic> = cast capture.bom;
    final schedule = LatticeJoist.resolve(system, capture.length, capture.depth, capture.spacing, cast capture.truss);
    Expect.equal(schedule.length, members.length);
    for (i in 0...schedule.length) {
      final src = members[i];
      final m = schedule[i].member;
      final c = m.component;
      final expected:Array<Float> = cast src.bounds;
      final actual = [m.centerX() - m.extentX() / 2, c.offset - c.depth / 2, m.centerZ() - m.extentZ() / 2,
        m.centerX() + m.extentX() / 2, c.offset + c.depth / 2, m.centerZ() + m.extentZ() / 2];
      for (k in 0...6) Expect.equal(Math.abs(actual[k] - expected[k]) < 0.00001, true);
      Expect.equal(m.flipped, src.flipped);
      Expect.equal(m.profile, cast src.profile);
      Expect.equal(Math.abs(m.length - src.length) < 0.00001, true);
      Expect.equal(system.sku(), cast bom[i].sku);
      Expect.equal(Math.abs(system.stockKg(m.length) - bom[i].kg) < 0.000001, true);
      final ops = schedule[i].operations;
      if (src.role == "DIAGONAL_BRACE") {
        Expect.equal(m.role, "diagonal-brace");
        final origin:Array<Float> = cast src.origin;
        final rotation:Array<Float> = cast src.rotation;
        Expect.equal(Math.abs(c.along - origin[0]) < 0.00001, true);
        Expect.equal(Math.abs(c.base - origin[2]) < 0.00001, true);
        Expect.equal(Math.abs(m.braceRise / m.length - (1 - 2 * rotation[0] * rotation[0])) < 0.00001, true);
        Expect.equal(ops.length, 2);
        final cuts:Array<Array<Dynamic>> = cast Reflect.field(src.features, "CHAMFER");
        for (j in 0...2) {
          Expect.equal(ops[j].kind == Chamfer, true);
          Expect.equal(Math.abs(ops[j].station - cuts[j][0]) < 0.00001, true);
          Expect.equal(ops[j].reversed, cuts[j][1]);
        }
      } else {
        Expect.equal(ops.length, src.role == "STUD" ? 4 : 10);
        for (j in 0...ops.length) {
          final kind:String = ops[j].kind;
          final stations:Array<Float> = cast Reflect.field(src.features, kind);
          Expect.equal(ops[j].station, stations[(j / 2).toInt()]);
        }
      }
    }
  }
}

@:test function latticeFloorRepetitionAndValidation():Void {
  final plan = Plan.load(latticeSource()).unwrap();
  final result = new ResolvedFraming(plan.building);
  final schedule = result.floors[0].schedule;
  Expect.equal(schedule.length, 33);
  for (i in 0...3) Expect.equal(schedule[i * 11].member.component.offset, 45.0 + 600 * i);
  Expect.equal(FabricationSheets.pages(plan.building, result).length, 2);
  Expect.equal(WallSheathing.takeoff(plan.building, result).contains("lsf_profile_c90s41,57.277864699"), true);
  Expect.equal(SteelFraming.machiningSchedule(plan.building, result).contains("brace_rise_mm"), true);
  final resized = plan.setLength("a1", "depth", 1400).unwrap();
  final edited = new ResolvedFraming(resized.building).floors[0].schedule;
  Expect.equal(edited[edited.length - 1].member.component.offset, 1355.0);
  Expect.equal(edited[edited.length - 1].member.mark(), schedule[32].member.mark());
  for (source in [latticeSource().replace("WARREN", "other"), latticeSource().replace("1290mm", "179mm"),
      latticeSource().replace("300mm", "60mm"), latticeSource().replace("braceSpacing = 600mm", "braceSpacing = 0mm"),
      latticeSource().replace("joistSpacing = 600mm", "joistSpacing = 80mm")])
    Expect.equal(Plan.load(source).isErr(), true);
}
