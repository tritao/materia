import archkit.ElectricalLayout;
import deliverykit.HousingCost;
import deliverykit.HousingCost.HousingPrices;
import deliverykit.HousingMeasures;
import archkit.Plan;
import archkit.ServiceLayout;
import archkit.ServiceReview;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

@:test function m3KeepsM2DevicesAndDrainageWithRevisedSteelCuts():Void {
  final before = FramingPipeline.load(Embed.text("../../examples/housing-t2-m2.hxon")).unwrap();
  final after = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap();
  // The points moved into the walls, but each keeps its circuit and name.
  function names(p:Plan):Array<String>
    return [for (row in ElectricalLayout.csv(p).trim().split("\r\n")) row.split(",").slice(0, 5).join(",")];
  final devices = names(after);
  for (row in names(before)) Expect.that(devices.contains(row));
  function waste(p:Plan):String return ServiceLayout.csv(p).split("\n").filter(l -> l.contains('"waste"')).join("\n");
  Expect.that(waste(before).length > 0);
  Expect.equal(waste(after), waste(before));
  final routes = ServiceLayout.resolve(after).unwrap();
  Expect.equal(new ServiceReview(routes).peak, 3);
  Expect.that(!routes.exists(s -> s.system == "electrical" && s.length() < 40));
  final m = HousingMeasures.read(after).unwrap();
  final cost = new HousingCost(m, HousingPrices.parse(HousingPrices.defaults()).unwrap());
  Expect.equal(cost.get("services_package"), 24200.09);
  Expect.equal(cost.get("self_house"), 133012.16);
  final delta = m.get("steel_kg") - HousingMeasures.read(before).unwrap().get("steel_kg");
  Expect.that(Math.abs(delta + 0.530434) < 0.00001);
}

@:test function m3PowersEveryRoomAndFan():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxon");
  final plan = FramingPipeline.load(source).unwrap();
  final m = HousingMeasures.read(plan).unwrap();
  Expect.equal(m.get("electrical_terminals"), 45.0);
  Expect.equal(m.get("telecom_outlets"), 7.0);
  Expect.equal(m.get("telecom_cabinets"), 1.0);
  Expect.that(Math.abs(m.get("telecom_m") - 91.803689) < 1e-6);
  final ends = ServiceLayout.resolve(plan).unwrap().map(s -> s.b);
  function circuit(name:String):String return ends.filter(p -> p.label == name).map(p -> p.circuit).join(" ");
  // Fans stay on when a tenant switches off heating, lights or sockets.
  for (fan in ["Bathroom fan", "Laundry fan"]) Expect.equal(circuit(fan), "12");
  Expect.equal(ends.filter(p -> p.circuit == "12").length, 2);
  Expect.equal(ends.filter(p -> p.circuit == "11").length, 1);
  // Bathroom outlets keep the 600 mm splash distance from the shower tray.
  final tray = plan.building.storeys[0].spaces.flatMap(s -> s.furniture).find(f -> f.bounds.id == "f123")
    ?? throw new Exception("Missing shower");
  final wet = ends.filter(p -> p.circuit == "15");
  Expect.equal(wet.length, 2);
  for (p in wet) Expect.that(tray.bounds.y - p.y >= 600);
}

@:test function telecomIsItsOwnTree():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxon");
  // Each change breaks one rule: no cabinet, a circuit on an outlet, a power device, and a shared point.
  Expect.that(FramingPipeline.load(source.replace('device = "cabinet"', "")).isErr());
  Expect.that(FramingPipeline.load(source.replace('device = "outlet"', 'device = "outlet" circuit = "03"')).isErr());
  Expect.that(FramingPipeline.load(source.replace('device = "outlet"', 'device = "socket" circuit = "03"')).isErr());
  Expect.that(source.contains('path = ["ec252",'));
  Expect.that(FramingPipeline.load(source.replace('path = ["ec252",', 'path = ["ec100",')).isErr());
}

@:test function m3MixerTerminatesAtRearOfTray():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap();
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
  final level = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap().building.storeys[0];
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
  final source = Embed.text("../../examples/housing-t2-m3.hxon");
  final level = FramingPipeline.load(source).unwrap().building.storeys[0];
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
  Expect.equal(count, 8);
  for (value in ["-1mm", "140mm"])
    Expect.that(FramingPipeline.load(source.replace("installationGap = 10mm", "installationGap = " + value)).isErr());
}
