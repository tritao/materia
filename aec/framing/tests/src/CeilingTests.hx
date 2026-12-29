import materia.framing.ConnectionAudit;
import materia.framing.FabricationSheets;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import std.json.Json;
import std.test.Expect;

function studio():String return Embed.text("../../examples/ceiling.hxon");

@:test function ceilingMatchesTranslatedFreeCadJoists():Void {
  final fixtures = Json.parse(Embed.text("../fixtures/freecad-joists.json")).unwrap().asList()
    ?? throw Exception("Expected array");
  for (i in 2...4) {
    final fixture = fixtures[i].asObject() ?? throw Exception("Expected object");
    final spacing = fixture.int("spacing") ?? throw Exception("Missing spacing");
    final plan = FramingPipeline.load(studio().replace("600mm", spacing + "mm")).unwrap();
    final frame = ResolvedFraming(plan.building);
    final run = frame.floors[0];
    final panel = run.panel;
    Expect.equal(run.storey.slabs.length, 0);
    final expected = fixture.array("members") ?? throw Exception("Missing members");
    Expect.equal(run.schedule.length, expected.length);
    for (j in 0...expected.length) {
      final item = expected[j].asObject() ?? throw Exception("Expected member object");
      final m = run.schedule[j].member;
      final c = m.component;
      final x = panel.part.x + c.along;
      final y = panel.part.y + c.base;
      final z = panel.base(run.storey.elevation);
      final box = [x, y, 1.0 * z, x + c.width, y + c.height, z + c.depth];
      final bounds = item.array("bounds") ?? throw Exception("Missing bounds");
      for (k in 0...6) {
        Expect.equal(Math.abs((bounds[k].asNumber() ?? throw Exception("Expected number")) - box[k]) < 0.00001,
          true);
      }
      Expect.equal(m.flipped, item.bool("flipped") ?? throw Exception("Missing flipped"));
      Expect.equal(m.length, item.number("length") ?? throw Exception("Missing length"));
    }
    Expect.equal(run.rivets.length, 2 * (expected.length - 2));
    Expect.equal(ConnectionAudit(frame).errors, 0);
    Expect.equal(FabricationSheets.pages(plan.building)[0].problem(), "");
    Expect.equal(SteelFraming.machiningSchedule(plan.building).contains("FLANGE_DIMPLE"), true);
    final csv = WallSheathing.takeoff(plan.building);
    Expect.equal(csv.contains("Gypsum,12.5 mm,2,0,4.32,0.054"), true);
    Expect.equal(csv.contains("Rock wool,80 mm"), true);
  }
}

@:test function ceilingZonesRespectSupportsOpeningsAndIndependentHeight():Void {
  final source = Embed.text("../../examples/ceiling-zones.hxon");
  final frame = ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  Expect.equal(frame.floors.length, 8);
  var area = 0.0;
  for (run in frame.floors) {
    final p = run.panel;
    final part = p.part;
    if (p.id == "c2") {
      Expect.equal(p.base(0), 2400);
      Expect.equal(p.thickness, 150);
      continue;
    }
    Expect.equal(p.base(0), 2750);
    Expect.equal(part.y >= 2400 || part.north() <= 2400, true);
    Expect.equal(part.x >= 1800 || part.east() <= 1200 || part.y >= 1800 || part.north() <= 1200, true);
    for (finish in run.finishes) {
      if (finish.face == "lining") {
        area += finish.area();
        Expect.equal(finish.material, "MGO");
        Expect.equal(finish.component.height <= 1200, true);
      }
    }
  }
  Expect.equal(area, 3000.0 * 3600 - 600 * 600);
  Expect.equal(ConnectionAudit(frame).errors, 0);
  Expect.equal(FramingPipeline.load(source.replace("slab-a1", "unknown")).isErr(), true);
  Expect.equal(FramingPipeline.load(source.replace("3200mm\n      y", "0mm\n      y")
    .replace("2400mm\n      spacing", "2750mm\n      spacing")).isErr(), true);
}

@:test function ceilingEditsFollowRoomAndRejectImpossibleAssemblies():Void {
  final plan = FramingPipeline.load(studio()).unwrap();
  final resized = plan.setLength("a1", "width", 3600).unwrap();
  Expect.equal(resized.building.storeys[0].ceilings[0].part.width, 3600);
  for (bad in [
    studio().replace("2700mm", "2990mm"),
    studio().replace("80mm", "100mm"),
    studio().replace("C90S41", "U153S41"),
    studio().replace("600mm", "20mm")
  ]) {
    Expect.equal(FramingPipeline.load(bad).isErr(), true);
  }
}
