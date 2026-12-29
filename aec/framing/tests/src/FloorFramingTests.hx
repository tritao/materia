import materia.framing.FabricationSheets;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import std.json.Json;
import std.test.Expect;

function floorSource():String return Embed.text("../../examples/floor.hxon");

@:test function rectangularFloorsMatchCapturedMembersAndIncludeJoistsInTakeoff():Void {
  final captures = Json.parse(Embed.text("../fixtures/freecad-joists.json")).unwrap().asList()
    ?? throw Exception("Expected array");
  final plan = FramingPipeline.load(floorSource()).unwrap();
  for (i in 0...2) {
    final capture = captures[i].asObject() ?? throw Exception("Expected object");
    final spacing = capture.int("spacing") ?? throw Exception("Missing spacing");
    final building = (spacing == 600 ? plan : plan.setLength("10", "joistSpacing", spacing).unwrap()).building;
    final resolved = ResolvedFraming(building);
    final schedule = resolved.floors[0].schedule;
    final expected = capture.array("members") ?? throw Exception("Missing members");
    Expect.equal(schedule.length, expected.length);
    var total = 0.0;
    for (j in 0...schedule.length) {
      final entry = schedule[j];
      final m = entry.member;
      final c = m.component;
      final source = expected[j].asObject() ?? throw Exception("Expected member object");
      final bounds = source.array("bounds") ?? throw Exception("Missing bounds");
      final box = [c.along, c.base, -c.depth, c.along + c.width, c.base + c.height, 0.0];
      for (k in 0...6) {
        Expect.equal(Math.abs(box[k] - (bounds[k].asNumber() ?? throw Exception("Expected number"))) < 0.00001,
          true);
      }
      Expect.equal(m.flipped, source.bool("flipped") ?? throw Exception("Missing flipped"));
      Expect.equal(m.profile, source.string("profile") ?? throw Exception("Missing profile"));
      Expect.equal(m.length, source.number("length") ?? throw Exception("Missing length"));
      total += m.length;
      final joist = source.string("role") == "JOIST";
      Expect.equal(m.role, joist ? "joist" : "rim-track");
      Expect.equal(entry.operations.length, joist ? 4 : 2 * (schedule.length - 2));
      for (op in entry.operations) Expect.equal(op.station >= 0 && op.station <= m.length, true);
      if (joist) {
        Expect.equal(entry.operations[0].station, 0.0);
        Expect.equal(entry.operations[1].station, 19.0);
        Expect.equal(entry.operations[2].station, m.length - 41 * 1.05);
        Expect.equal(entry.operations[3].station, m.length - 19);
      }
    }
    Expect.equal(total, spacing == 600 ? 13785.0 : 17379.0);
    Expect.equal(WallSheathing.takeoff(building, resolved).contains('Steel,C90S41,${schedule.length},${total / 1000},'),
      true);
    Expect.equal(SteelFraming.cutList(building, resolved), SteelFraming.cutList(building));
    Expect.equal(SteelFraming.machiningSchedule(building, resolved), SteelFraming.machiningSchedule(building));
    Expect.equal(FabricationSheets.pages(building, resolved).length, 1);
  }
}

@:test function floorProfileControlsDepthAndRejectsImpossibleFrames():Void {
  final wide = FramingPipeline.load(floorSource().replace("C90S41", "C150S41")).unwrap();
  final floor = ResolvedFraming(wide.building).floors[0];
  Expect.equal(floor.panel.thickness, 150);
  Expect.equal(floor.schedule[0].member.length, 1800 - 2 * 0.8382);
  for (source in [
    floorSource().replace("C90S41", "invalid"),
    floorSource().replace("600mm", "0mm"),
    floorSource().replace("600mm", "75mm"),
    floorSource().replace("1800mm", "90mm"),
    floorSource().replace("floorProfile", "slab = 100mm floorProfile")
  ]) {
    Expect.equal(FramingPipeline.load(source).isErr(), true);
  }
}

@:test function framingCanBeEnabledEditedAndRemovedOnAnExistingLevel():Void {
  final bare = FramingPipeline.load(floorSource().replace('floorProfile = "C90S41"', "").replace("joistSpacing = 600mm",
    "")).unwrap();
  final framed = materia.arch.Authoring.floorOption(bare, "10", "floorProfile", Text("C90S41")).unwrap();
  Expect.equal(framed.building.storeys[0].slabs[0].joistSpacing, 600);
  final edited = materia.arch.Authoring.floorOption(framed, "10", "joistSpacing", Number(400, "length")).unwrap();
  Expect.equal(ResolvedFraming(edited.building).floors[0].schedule.length, 9);
  final quantities = materia.bim.core.QuantitySchedule(edited.building);
  Expect.equal(quantities.summarize().total.volumeM3,
    materia.bim.core.QuantitySchedule(bare.building).summarize().total.volumeM3);
  final copy = materia.arch.Authoring.storey(edited, "10", true).unwrap();
  Expect.equal(ResolvedFraming(copy.building).floors[1].schedule.length, 9);
  final off = materia.arch.Authoring.floorOption(edited, "10", "floorProfile", Text("")).unwrap();
  Expect.equal(off.building.storeys[0].slabs.length, 0);
}
