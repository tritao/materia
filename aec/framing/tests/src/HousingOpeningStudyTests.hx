import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.HousingOpenings;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function openingStudyRetainsWallCutsAndSeparatesHardware():Void {
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final models = [
    Embed.text("../../examples/housing-t2-w1.hxon"),
    Embed.text("../../examples/housing-t2-o1.hxon"),
    Embed.text("../../examples/housing-t2-o2.hxon"),
    Embed.text("../../examples/housing-t2-o3.hxon")
  ];
  for (i in 0...models.length) {
    final plan = FramingPipeline.load(models[i], extensions: MepAuthoring.extensions()).unwrap();
    final m = HousingTakeoff.read(plan).unwrap();
    final cost = HousingCost(m, prices);
    Expect.equal(cost.get("opening_package"), 9333.0);
    Expect.equal(cost.get("self_house"), 125544.59);
    Expect.equal(m.get("wall_members"), 213.0);
    Expect.equal(m.get("shades"), 3.0);
    Expect.that(Math.abs(m.get("shade_m2") - 2.34) < 1e-6);
    Expect.that(Math.abs(m.get("window_m2") - 6.12) < 1e-6);
    Expect.that(Math.abs(m.get("window_glass_m2") - (i == 3 ? 4.388944 : 4.437605)) < 1e-6);
    Expect.equal(m.get("window_panes"), i == 3 ? 6.0 : 5.0);
    Expect.equal(m.get("windows_casement"), i == 2 ? 5.0 : 0.0);
    final lots = HousingOpenings.csv(plan);
    Expect.that(lots.contains(i == 0 ? "Graphite frames" : "White frames"));
    Expect.that(lots.contains(i == 3 ? '"W01 W03 W05"' : '"W01 W02 W03 W05"'));
    Expect.that(lots.contains('"D04 D05 D06"'));
    Expect.that(!lots.contains('"none",16,'));
    Expect.equal(lots.trim().split("\n").length, i == 3 ? 11 : 10);
  }
}
