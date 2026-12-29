import materia.framing.FabricationSheets;
import materia.framing.LatticeJoist;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.SteelPreset;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import std.json.Json;
import std.test.Expect;

function latticeSource():String return Embed.text("../../examples/lattice.hxon");

@:test function latticeJoistsMatchFreeCADGeometryCutsAndStock():Void {
  final captures = Json.parse(Embed.text("../fixtures/freecad-joists.json")).unwrap().asList()
    ?? throw Exception("Expected array");
  final system = SteelPreset.DEFAULT;
  for (entry in captures) {
    final capture = entry.asObject() ?? throw Exception("Expected object");
    if (capture.string("assembly") != "LATTICE_JOIST") continue;
    final members = capture.array("members") ?? throw Exception("Missing members");
    final bom = capture.array("bom") ?? throw Exception("Missing bom");
    final schedule = LatticeJoist.resolve(system,
      capture.number("length") ?? throw Exception("Missing length"),
      capture.number("depth") ?? throw Exception("Missing depth"),
      capture.number("spacing") ?? throw Exception("Missing spacing"),
      capture.string("truss") ?? throw Exception("Missing truss"));
    Expect.equal(schedule.length, members.length);
    for (i in 0...schedule.length) {
      final src = members[i].asObject() ?? throw Exception("Expected member object");
      final bomEntry = bom[i].asObject() ?? throw Exception("Expected bom object");
      final m = schedule[i].member;
      final c = m.component;
      final expected = src.array("bounds") ?? throw Exception("Missing bounds");
      final actual = [
        m.centerX() - m.extentX() / 2,
        c.offset - c.depth / 2,
        m.centerZ() - m.extentZ() / 2,
        m.centerX() + m.extentX() / 2,
        c.offset + c.depth / 2,
        m.centerZ() + m.extentZ() / 2
      ];
      for (k in 0...6) {
        Expect.equal(Math.abs(actual[k] - (expected[k].asNumber() ?? throw Exception("Expected number"))) < 0.00001,
          true);
      }
      Expect.equal(m.flipped, src.bool("flipped") ?? throw Exception("Missing flipped"));
      Expect.equal(m.profile, src.string("profile") ?? throw Exception("Missing profile"));
      Expect.equal(Math.abs(m.length - (src.number("length") ?? throw Exception("Missing length"))) < 0.00001,
        true);
      Expect.equal(system.sku(), bomEntry.string("sku") ?? throw Exception("Missing sku"));
      Expect.equal(Math.abs(system.stockKg(m.length) - (bomEntry.number("kg") ?? throw Exception("Missing kg")))
        < 0.000001, true);
      final ops = schedule[i].operations;
      final features = src.object("features") ?? throw Exception("Missing features");
      final role = src.string("role");
      if (role == "DIAGONAL_BRACE") {
        Expect.equal(m.role, "diagonal-brace");
        final origin = src.array("origin") ?? throw Exception("Missing origin");
        final rotation = src.array("rotation") ?? throw Exception("Missing rotation");
        Expect.equal(Math.abs(c.along - (origin[0].asNumber() ?? throw Exception("Expected number"))) < 0.00001,
          true);
        Expect.equal(Math.abs(c.base - (origin[2].asNumber() ?? throw Exception("Expected number"))) < 0.00001,
          true);
        final rx = rotation[0].asNumber() ?? throw Exception("Expected number");
        Expect.equal(Math.abs(m.braceRise / m.length - (1 - 2 * rx * rx)) < 0.00001, true);
        Expect.equal(ops.length, 2);
        final cuts = features.array("CHAMFER") ?? throw Exception("Missing CHAMFER");
        for (j in 0...2) {
          final pair = cuts[j].asList() ?? throw Exception("Expected chamfer pair");
          Expect.equal(ops[j].kind == Chamfer, true);
          Expect.equal(Math.abs(ops[j].station - (pair[0].asNumber() ?? throw Exception("Expected number")))
            < 0.00001, true);
          Expect.equal(ops[j].reversed, pair[1].asBool() ?? throw Exception("Expected bool"));
        }
      } else {
        Expect.equal(ops.length, role == "STUD" ? 4 : 10);
        for (j in 0...ops.length) {
          final kind:String = ops[j].kind;
          final stations = features.array(kind) ?? throw Exception('Missing $kind');
          Expect.equal(ops[j].station, stations[(j / 2).toInt()].asNumber() ?? throw Exception("Expected number"));
        }
      }
    }
  }
}

@:test function latticeFloorRepetitionAndValidation():Void {
  final plan = FramingPipeline.load(latticeSource()).unwrap();
  final result = ResolvedFraming(plan.building);
  final schedule = result.floors[0].schedule;
  Expect.equal(schedule.length, 33);
  for (i in 0...3) Expect.equal(schedule[i * 11].member.component.offset, 45.0 + 600 * i);
  Expect.equal(FabricationSheets.pages(plan.building, result).length, 2);
  Expect.equal(WallSheathing.takeoff(plan.building, result).contains("lsf_profile_c90s41,57.277864699"), true);
  Expect.equal(SteelFraming.machiningSchedule(plan.building, result).contains("brace_rise_mm"), true);
  final resized = plan.setLength("a1", "depth", 1400).unwrap();
  final edited = ResolvedFraming(resized.building).floors[0].schedule;
  Expect.equal(edited[edited.length - 1].member.component.offset, 1355.0);
  Expect.equal(edited[edited.length - 1].member.mark(), schedule[32].member.mark());
  for (source in [
    latticeSource().replace("WARREN", "other"),
    latticeSource().replace("1290mm", "179mm"),
    latticeSource().replace("300mm", "60mm"),
    latticeSource().replace("braceSpacing = 600mm", "braceSpacing = 0mm"),
    latticeSource().replace("joistSpacing = 600mm", "joistSpacing = 80mm")
  ]) {
    Expect.equal(FramingPipeline.load(source).isErr(), true);
  }
}
