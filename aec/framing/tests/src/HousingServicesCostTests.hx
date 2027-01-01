import materia.arch.ElectricalLayout;
import materia.arch.ServiceLayout;
import materia.arch.ServiceReview;
import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function containmentSavingsKeepDevicesAndCircuits():Void {
  final models = [
    Embed.text("../../examples/housing-t2-k2.hxon"),
    Embed.text("../../examples/housing-t2-m1.hxon"),
    Embed.text("../../examples/housing-t2-m2.hxon")
  ];
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final devices = ElectricalLayout.csv(FramingPipeline.load(models[0], extensions: MepAuthoring.extensions()).unwrap());
  for (i in 0...models.length) {
    final plan = FramingPipeline.load(models[i], extensions: MepAuthoring.extensions()).unwrap();
    final m = HousingTakeoff.read(plan).unwrap();
    final review = ServiceReview(ServiceLayout.resolve(plan).unwrap());
    Expect.equal(ElectricalLayout.csv(plan), devices);
    Expect.equal(review.peak, 10);
    Expect.that(Math.abs(review.longest - 18.68) < 1e-6);
    Expect.that(Math.abs(m.get("electrical_m") - (i == 0 ? 137.32 : 114.52)) < 1e-6);
    Expect.that(Math.abs(m.get("circuit_routes_m") - (i == 0 ? 217.58 : 207.62)) < 1e-6);
    Expect.that(Math.abs((review.circuitMetres.get("02") ?? 0) - (i == 0 ? 43.52 : 35.04)) < 1e-6);
    Expect.that(Math.abs(m.get("extract_m") - (i == 2 ? 4.739 : 5.739)) < 1e-6);
    Expect.that(Math.abs(m.get("hot_m") - (i == 2 ? 13.154394 : 13.88)) < 1e-6);
    final cost = HousingCost(m, prices);
    Expect.equal(cost.get("services_package"), cost.get("06"));
    Expect.equal(cost.get("self_house"), [125169.11, 124713.11, 124612.2][i]);
  }
}
