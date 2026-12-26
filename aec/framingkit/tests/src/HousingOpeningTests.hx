import archkit.OpeningSchedule;
import bimkit.core.Orthographic;
import framingkit.ResolvedFraming;
import std.test.Expect;

@:test function housingJoineryFollowsTypesAndOverrides():Void {
  final plan = HouseFiles.load("housing-t2.hxon");
  final level = plan.levels[0];
  final openings = [for (w in level.walls) for (o in w.openings) o];
  Expect.equal(openings.length, 12);
  Expect.equal(openings.filter(o -> o.shadeProjection == 600).length, 3);
  Expect.equal(openings.filter(o -> o.panelThickness == 24).length, 7);
  Expect.equal(openings.filter(o -> o.sillProjection == 40).length, 6);
  for (o in openings) Expect.equal(o.sill + o.height, 2250);
  final csv = OpeningSchedule.supplierCsv(plan);
  Expect.equal(csv.trim().split("\n").length, 13);
  Expect.that(csv.contains('"w_bath","fe2"'));
  Expect.that(csv.contains('"Privacy double glazing",24'));
  final revised = archkit.OpeningTypes.setProperty(plan, "fe1", "shadeProjection", Number(300, "length")).unwrap();
  final windows = [for (w in revised.levels[0].walls) for (o in w.openings) if (o.kind == "window") o];
  Expect.equal(windows.filter(o -> o.shadeProjection == 300).length, 2);
  Expect.equal(windows.filter(o -> o.shadeProjection == 600).length, 1);
  Expect.that(plan.setLength("fe1", "panelThickness", 50).isErr());
  Expect.that(archkit.OpeningTypes.setProperty(plan, "de3", "shadeProjection", Number(500, "length")).isErr());
  final section = new Orthographic(plan.building, Cut(false, 4800));
  Expect.that(section.faces.exists(f -> f.id == "w_liv_s" && f.bottom == 2250 && f.top == 2290
    && f.right - f.left == 600));
}

@:test function housingOpeningSeatsFollowCutBase():Void {
  final plan = HouseFiles.load("housing-t2.hxon");
  final frame = new ResolvedFraming(plan.building);
  final run = frame.walls.find(r -> r.wall.id == "w_south") ?? throw new Exception("Missing front wall");
  for (o in run.wall.openings) {
    final base = o.kind == "door" ? 134.0 : 1030.0;
    Expect.equal(o.cutBase(), base);
    final sill = run.schedule.find(e -> e.member.component.id == o.id + "/sill") ?? throw new Exception("Missing sill");
    final lining = run.sheathing.find(p -> p.component.id == "sheathing/" + o.id + "/sill")
      ?? throw new Exception("Missing return");
    Expect.equal(lining.component.base + lining.component.height, o.framingCut().cutBase());
    Expect.equal(sill.member.component.base + sill.member.component.height, lining.component.base);
  }
}
