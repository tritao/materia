import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.HousingCost.PriceLine;
import materia.building.delivery.HousingTakeoff;
import materia.framing.ManufacturingAudit;
import materia.framing.ProductionPlan;
import materia.framing.ProductionPlan.ProductionLimits;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function lattice():String return HouseFiles.source("housing-t2.hxon");

function rates():HousingPrices return HousingPrices.parse(HousingPrices.defaults()).unwrap();

function line(prices:HousingPrices, id:String):PriceLine
  return prices.rows.find(row -> row.id == id) ?? throw Exception("Missing price " + id);

function near(a:Float, b:Float):Bool return Math.abs(a - b) < 1e-6;

/** PT04 is the only loss allowance, so every steel mass it covers must be net. docs/costs-and-procurement-pt.md has the rule. */
@:test function onlyNetSteelIsPricedByMass():Void {
  final prices = rates();
  final byMass = [for (row in prices.rows) if (row.unit == "kg") '${row.id} ${row.measure}'];
  Expect.equal(byMass.join(", "),
    "PT02 wall_kg, PT03 roof_kg, PT75 purlin_kg, PT76 roof_beam_kg, PT04 steel_kg");
  Expect.equal(line(prices, "PT04").factor, 0.05);
  // An offer changes rates and factors. It cannot point a line at another measure, such as ordered mass.
  for (measure in ["wall_kg", "roof_kg", "steel_kg"]) {
    final offer = HousingPrices.defaults().replace('\tkg\t$measure\t', "\tkg\tordered_kg\t");
    Expect.that(offer != HousingPrices.defaults());
    Expect.that(HousingPrices.parse(offer).isErr());
  }
}

@:test function barPlanStaysOutOfThePricedSteel():Void {
  final plan = FramingPipeline.load(lattice(), extensions: MepAuthoring.extensions()).unwrap();
  final prices = rates();
  final m = HousingTakeoff.read(plan).unwrap();
  final bars = ProductionPlan(ManufacturingAudit.resolve(ResolvedFraming(plan.building)),
    ProductionLimits());
  final priced = line(prices, "PT02").quantity(m) + line(prices, "PT03").quantity(m);
  final loss = line(prices, "PT04").quantity(m);
  Expect.that(near(priced, bars.audit.kg));
  Expect.that(near(loss, 0.05 * bars.audit.kg));
  // The bars already hold their own loss, which is more than PT04 allows. Adding PT04 to them would repeat it.
  Expect.equal(bars.stockHolds, 0);
  Expect.that(bars.orderedKg - bars.channelKg > loss);
}

@:test function fittedPurlinsCarryNoStockLoss():Void {
  final prices = rates();
  final m =
    HousingTakeoff.read(FramingPipeline.load(HouseFiles.source("housing-t2-z-roof.hxon"),
    extensions: MepAuthoring.extensions()).unwrap()).unwrap();
  Expect.that(m.get("purlin_kg") > 0 && m.get("roof_beam_kg") > 0);
  Expect.that(near(m.get("steel_kg"), m.get("wall_kg")));
  Expect.that(near(line(prices, "PT04").quantity(m), 0.05 * m.get("wall_kg")));
}

/** A quote that includes stock loss sets PT04 to zero. No other line may move. */
@:test function lossInclusiveQuoteDropsOnlyPT04():Void {
  final m = HousingTakeoff.read(FramingPipeline.load(lattice(),
    extensions: MepAuthoring.extensions()).unwrap()).unwrap();
  final prices = rates();
  final offer = HousingPrices.parse(HousingPrices.defaults().replace("steel_kg\t0.05", "steel_kg\t0")).unwrap();
  final net = HousingCost(m, prices);
  final inclusive = HousingCost(m, offer);
  final allowance = line(prices, "PT04").amount(m);
  Expect.that(allowance > 0);
  for (row in offer.rows)
    Expect.equal(row.amount(m), row.id == "PT04" ? 0.0 : line(prices, row.id).amount(m));
  for (key in ["kit", "self_frame", "hired_frame", "self_house", "hired_house"])
    Expect.equal(inclusive.get(key), HousingCost.money(net.get(key) - allowance));
}
