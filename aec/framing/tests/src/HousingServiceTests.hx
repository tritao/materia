import materia.arch.ServiceLayout;
import materia.framing.authoring.FramingPipeline;
import std.test.Expect;

@:test function housingServiceRoutesFollowFixtures():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-r1.hxon")).unwrap();
  final routes = ServiceLayout.resolve(plan).unwrap();
  Expect.equal(routes.count(r -> r.system != "electrical"), 49);
  Expect.equal(routes.count(r -> r.visible("waste-extract")), 15);
  final moved = plan.setLength("f103", "x", 240).unwrap();
  final revised = ServiceLayout.resolve(moved).unwrap();
  for (i in 0...routes.length) {
    final a = routes[i].a;
    final b = routes[i].b;
    Expect.equal(revised[i].a.x, a.x + (a.fixture == "f103" ? 20 : 0));
    Expect.equal(revised[i].b.x, b.x + (b.fixture == "f103" ? 20 : 0));
  }
  Expect.that(plan.setLength("ad138", "z", -570).isErr());
  Expect.that(plan.setLength("ae13", "diameter", 0).isErr());
}

@:test function housingServiceValidation():Void {
  final source = Embed.text("../../examples/housing-t2-r1.hxon");
  for (key in ["ad100", "ad103", "unknown"])
    Expect.that(FramingPipeline.load(source.replace('["ad100", "ad101"]', '["ad100", "' + key + '"]')).isErr());
  Expect.that(FramingPipeline.load(source.replace('fixture = "f103"', 'fixture = "gone"')).isErr());
  Expect.that(FramingPipeline.load(source.replace('services = "water"', 'services = "gas"')).isErr());
}

@:test function housingElectricalTreeAndFixtureChanges():Void {
  final source = Embed.text("../../examples/housing-t2-r1.hxon");
  final plan = FramingPipeline.load(source).unwrap();
  final routes = ServiceLayout.resolve(plan).unwrap().filter(r -> r.visible("electrical"));
  Expect.equal(routes.length, 92);
  Expect.equal(materia.arch.ElectricalLayout.csv(plan).trim().split("\n").length, 35);
  final moved = plan.setLength("f101", "x", 240).unwrap();
  final revised = ServiceLayout.resolve(moved).unwrap().filter(r -> r.b.fixture == "f101");
  Expect.equal(revised.length, 1);
  Expect.equal(revised[0].b.x, 290.0);
  Expect.that(FramingPipeline.load(source.replace('device = "board"', '')).isErr());
  Expect.that(FramingPipeline.load(source.replace('circuit = "07"', '')).isErr());
  Expect.that(FramingPipeline.load(source.replace('device = "socket"', 'device = "unknown"')).isErr());
  Expect.that(FramingPipeline.load(source.replace('["ec100", "ec152", "ec134"]',
    '["ec149", "ec152", "ec134"]')).isErr());
  Expect.that(FramingPipeline.load(source.replace('["ec136", "ec128"]', '["ec136", "ec129"]')).isErr());
}
