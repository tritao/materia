import archkit.OpeningSchedule;
import bimkit.core.Orthographic;
import framingkit.ResolvedFraming;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

@:test function housingJoineryFollowsTypesAndOverrides():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2.hxon")).unwrap();
  final level = plan.levels[0];
  final openings = [for (w in level.walls) for (o in w.openings) o];
  Expect.equal(openings.length, 11);
  Expect.equal(openings.filter(o -> o.shadeProjection == 600).length, 3);
  Expect.equal(openings.filter(o -> o.panelThickness == 24).length, 6);
  Expect.equal(openings.filter(o -> o.sillProjection == 40).length, 5);
  for (o in openings) Expect.equal(o.sill + o.height, 2250);
  final csv = OpeningSchedule.supplierCsv(plan);
  Expect.equal(csv.trim().split("\n").length, 12);
  Expect.that(csv.contains('"W04","e7","fe2"'));
  Expect.that(csv.contains('"Privacy double glazing",24'));
  final revised = archkit.OpeningTypes.setProperty(plan, "fe1", "shadeProjection", Number(300, "length")).unwrap();
  final windows = [for (w in revised.levels[0].walls) for (o in w.openings) if (o.kind == "window") o];
  Expect.equal(windows.filter(o -> o.shadeProjection == 300).length, 3);
  Expect.equal(windows.filter(o -> o.shadeProjection == 600).length, 1);
  Expect.that(plan.setLength("fe1", "panelThickness", 50).isErr());
  Expect.that(archkit.OpeningTypes.setProperty(plan, "de3", "shadeProjection", Number(500, "length")).isErr());
  final section = new Orthographic(plan.building, Cut(false, 4800));
  Expect.that(section.faces.exists(f -> f.id == "d3" && f.bottom == 2250 && f.top == 2290 && f.right - f.left == 600));
}

@:test function housingOpeningSeatsFollowCutBase():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2.hxon")).unwrap();
  final frame = new ResolvedFraming(plan.building);
  final run = frame.walls.find(r -> r.wall.id == "b1") ?? throw new Exception("Missing front wall");
  for (o in run.wall.openings) {
    final base = o.kind == "door" ? 134.0 : 1030.0;
    Expect.equal(o.cutBase(), base);
    final sill = run.schedule.find(e -> e.member.component.id == o.id + "/sill") ?? throw new Exception("Missing sill");
    final lining = run.sheathing.find(p -> p.component.id == "sheathing/" + o.id + "/sill")
      ?? throw new Exception("Missing return");
    Expect.equal(lining.component.base + lining.component.height, base);
    Expect.equal(sill.member.component.base + sill.member.component.height, lining.component.base);
  }
}
