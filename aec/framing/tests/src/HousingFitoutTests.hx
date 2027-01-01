import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.HousingFitout;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function kitchenStudyMeasuresBothLegsOnce():Void {
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final models = [
    Embed.text("../../examples/housing-t2-w1.hxon"),
    Embed.text("../../examples/housing-t2-k1.hxon"),
    Embed.text("../../examples/housing-t2-k2.hxon")
  ];
  for (i in 0...models.length) {
    final plan = FramingPipeline.load(models[i], extensions: MepAuthoring.extensions()).unwrap();
    final fit = HousingFitout(plan.building);
    final m = HousingTakeoff.read(plan).unwrap();
    final c = HousingCost(m, prices);
    Expect.equal(c.get("kitchen_bath_package"), 13040.0);
    Expect.equal(c.get("self_house"), [125544.59, 125173.86, 125169.11][i]);
    Expect.equal(m.get("members"), 817.0);
    Expect.equal(m.get("storage_bases_600"), i == 2 ? 4.0 : 2.0);
    Expect.equal(m.get("sink_bay_mm"), i == 2 ? 600.0 : 800.0);
    Expect.that(Math.abs(m.get("worktop_m") - [4.75, 5.25, 4.8][i]) < 1e-6);
    Expect.that(Math.abs(m.get("worktop_m2") - 0.6 * m.get("worktop_m")) < 1e-6);
    Expect.equal(fit.tops.length, 2);
    Expect.that(!fit.tops[0].overlaps(fit.tops[1]));
    for (a in fit.fixtures) {
      for (b in fit.fixtures) {
        if (a.bounds.id != b.bounds.id) Expect.that(!a.bounds.overlaps(b.bounds));
      }
    }
    if (i == 2) {
      Expect.equal(fit.tops[0].depth, 2400);
      Expect.equal(fit.tops[1].width, 2400);
      Expect.equal(m.get("shower_footprint_m2"), 0.9);
      Expect.equal(m.get("basin_footprint_m2"), 0.27);
      Expect.that(Math.abs(m.get("water_m") - 30.357231) < 1e-6);
      Expect.that(!fit.fixtures.exists(f -> f.standard() && f.role != "storage"));
    }
  }
}

@:test function brokenKitchenRunDoesNotBridgeGap():Void {
  final source = Embed.text("../../examples/housing-t2-k2.hxon");
  final plan = FramingPipeline.load(source.replace("x = 2489mm\n        y = 3541mm",
    "x = 2529mm\n        y = 3541mm"), extensions: MepAuthoring.extensions()).unwrap();
  Expect.that(HousingFitout(plan.building).csv().isErr());
}
