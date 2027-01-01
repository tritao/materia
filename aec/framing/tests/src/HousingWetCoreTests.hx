import materia.arch.ServiceLayout;
import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function wetCoreSharesWaterBranchesAndOneWasteOutlet():Void {
  final house = FramingPipeline.load(Embed.text("../../examples/housing-t2-wet-core.hxon"),
    extensions: MepAuthoring.extensions()).unwrap();
  final runs = ServiceLayout.resolve(house).unwrap();
  Expect.equal(runs.length, 136);
  for (system in ["hot", "cold"]) {
    final feed = runs.filter(r -> r.label == "Kitchen " + system);
    Expect.equal(feed[0].a.fixture, "f125");
    Expect.equal(feed[feed.length - 1].b.fixture, "f103");
    Expect.that(runs.exists(r -> r.label == "Bathroom " + system && r.b.id == feed[0].a.id));
  }
  final waste = runs.filter(r -> r.system == "waste");
  final outlets = waste.filter(r -> !waste.exists(next -> next.a.id == r.b.id));
  Expect.equal(outlets.length, 1);
  Expect.equal(outlets[0].b.id, "ad142");
  Expect.that(waste.exists(r -> r.a.fixture == "f103" && r.b.fixture == "f125"));
  final moved = ServiceLayout.resolve(house.setLength("f103", "x", 2640).unwrap()).unwrap();
  Expect.that(moved.exists(r -> r.system == "waste" && r.a.fixture == "f103" && r.a.x == 3040 && r.b.x == 3935));
}

@:test function wetCoreIsolatesSupplyAndWasteCosts():Void {
  final base = HousingTakeoff.read(FramingPipeline.load(Embed.text("../../examples/housing-t2-r1.hxon")
    .replace("cassetteSpacing = 850mm", "cassetteSpacing = 600mm"),
    extensions: MepAuthoring.extensions()).unwrap()).unwrap();
  final wet =
    HousingTakeoff.read(FramingPipeline.load(Embed.text("../../examples/housing-t2-wet-core.hxon"),
    extensions: MepAuthoring.extensions()).unwrap()).unwrap();
  for (key in base.keys) {
    if ((switch key {
      case "hot_m" | "cold_m" | "water_m" | "waste_m" | "worktop_m" | "worktop_m2" | "shared_containment_m"
        | "circuit_routes_m": false;
      default: true;
    })) {
      Expect.that(Math.abs(wet.get(key) - base.get(key)) < 0.000001);
    }
  }
  // Swapping the dishwasher and socket routes changes circuit sharing.
  Expect.that(Math.abs(wet.get("shared_containment_m") - base.get("shared_containment_m") - 0.02) < 1e-6);
  Expect.that(Math.abs(base.get("circuit_routes_m") - wet.get("circuit_routes_m") - 1.34) < 1e-6);
  // PT39 is still a lot allowance, but the relocated counter adds 500 mm.
  Expect.that(Math.abs(wet.get("worktop_m") - base.get("worktop_m") - 0.5) < 1e-6);
  Expect.that(Math.abs(wet.get("worktop_m2") - base.get("worktop_m2") - 0.3) < 1e-6);
  Expect.that(Math.abs(base.get("water_m") - wet.get("water_m") - 15.6) < 0.000001);
  Expect.that(Math.abs(wet.get("waste_m") - base.get("waste_m") - 2.190911) < 0.00001);
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final a = HousingCost(base, prices);
  final b = HousingCost(wet, prices);
  Expect.equal(HousingCost.money(a.get("self_house") - b.get("self_house")), 370.73);
  Expect.equal(HousingCost.money(a.get("self_funding") - b.get("self_funding")), 426.34);
}
