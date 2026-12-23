import archkit.ElectricalLayout;
import archkit.HousingCost;
import archkit.HousingCost.HousingPrices;
import archkit.HousingMeasures;
import archkit.Plan;
import archkit.ServiceLayout;
import archkit.ServiceReview;
import std.test.Expect;

@:test function m3PreservesDevicesAndDrainageWithRevisedSteelCuts():Void {
  final before = Plan.load(Embed.text("../../examples/housing-t2-m2.hxd")).unwrap();
  final after = Plan.load(Embed.text("../../examples/housing-t2-m3.hxd")).unwrap();
  Expect.equal(ElectricalLayout.csv(after), ElectricalLayout.csv(before));
  function waste(p:Plan):String return ServiceLayout.csv(p).split("\n").filter(l -> l.contains('"waste"')).join("\n");
  Expect.that(waste(before).length > 0);
  Expect.equal(waste(after), waste(before));
  final routes = ServiceLayout.resolve(after).unwrap();
  Expect.equal(new ServiceReview(routes).peak, 10);
  Expect.that(!routes.exists(s -> s.system == "electrical" && s.length() < 100));
  final m = HousingMeasures.read(after).unwrap();
  final cost = new HousingCost(m, HousingPrices.parse(HousingPrices.defaults()).unwrap());
  Expect.equal(cost.get("services_package"), 18061.05);
  Expect.equal(cost.get("self_house"), 124860.41);
  final delta = m.get("steel_kg") - HousingMeasures.read(before).unwrap().get("steel_kg");
  Expect.that(Math.abs(delta - 0.134304) < 0.00001);
}

@:test function m3MixerTerminatesAtRearOfTray():Void {
  final plan = Plan.load(Embed.text("../../examples/housing-t2-m3.hxd")).unwrap();
  final tray = plan.building.storeys[0].spaces.flatMap(s -> s.furniture).find(f -> f.bounds.id == "f123")
    ?? throw new Exception("Missing shower");
  final runs = ServiceLayout.resolve(plan).unwrap();
  final ends = runs.filter(s -> s.b.fixture == "f123" && (s.id == "ae05" || s.id == "ae11") && s.index == 2);
  Expect.equal(ends.length, 2);
  for (s in ends) {
    Expect.that(s.b.y == tray.bounds.y + tray.bounds.depth);
    Expect.that(s.a.y > s.b.y);
    Expect.equal(s.b.z, 1250.0);
    Expect.equal(s.b.x, tray.bounds.x + tray.bounds.width / 2 + (s.system == "cold" ? 75 : -75));
  }
  final ducts = runs.filter(s -> s.system == "extract" && s.a.z == s.b.z);
  Expect.equal(ducts.length, 3);
  for (s in ducts) Expect.equal(s.a.z, 2680.0);
}

@:test function m3TurnsEachLayerAtAllFourCorners():Void {
  final level = Plan.load(Embed.text("../../examples/housing-t2-m3.hxd")).unwrap().building.storeys[0];
  var turns = 0;
  for (wall in level.walls) {
    final parts = framingkit.WallSheathing.faces(wall, level);
    for (p in parts) if (p.face == "wrap-return") {
      final c = p.component;
      final start = c.id.contains("/start/");
      final face = parts.find(f -> f.component.id == c.id.replace("wrap-return", "wrap-face"))
        ?? throw new Exception("Missing corner face");
      final a = face.component;
      final sign = wall.exteriorPositive ? 1 : -1;
      Expect.equal(start ? c.along : c.along + c.width, start ? a.along : a.along + a.width);
      Expect.equal(sign * c.offset + c.depth / 2, sign * a.offset - a.depth / 2);
      Expect.equal(c.depth / 2 - sign * c.offset, 89.0);
      Expect.equal(start ? a.along + a.width : wall.span() - a.along, 98.0);
      Expect.that(c.along >= 0 && c.along + c.width <= wall.span());
      turns++;
    }
  }
  Expect.equal(turns, 12);
}

@:test function m3FitsNominalProductsInsideLargerLinedCuts():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxd");
  final level = Plan.load(source).unwrap().building.storeys[0];
  var count = 0;
  for (wall in level.walls) for (o in wall.openings) {
    final cut = o.framingCut();
    final gap = wall.assembly.id == "c2" ? 10 : 0;
    Expect.equal(cut.along, o.along - gap);
    Expect.equal(cut.width, o.width + 2 * gap);
    Expect.equal(cut.cutBase(), o.cutBase() - gap);
    Expect.equal(cut.sill + cut.height, o.sill + o.height + gap);
    if (gap > 0) count++;
  }
  Expect.equal(count, 7);
  for (value in ["-1mm", "140mm"])
    Expect.that(Plan.load(source.replace("installationGap = 10mm", "installationGap = " + value)).isErr());
}
