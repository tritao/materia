import deliverykit.HousingCost;
import deliverykit.HousingCost.HousingPrices;
import deliverykit.HousingCost.PriceLine;
import deliverykit.HousingMeasures;
import archkit.Plan;
import framingkit.ManufacturingAudit;
import framingkit.ProductionPlan;
import framingkit.ProductionPlan.ProductionLimits;
import framingkit.ResolvedFraming;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;

final lattice = Embed.text("../../examples/housing-t2-m3.hxon");
final sharedRoof = Embed.text("../../examples/housing-z-roof.hxon");
final purlinRoof = Embed.text("../../examples/housing-t2-m3-z-roof.hxon");

function rates():HousingPrices return HousingPrices.parse(HousingPrices.defaults()).unwrap();

function line(prices:HousingPrices, id:String):PriceLine
  return prices.rows.find(row -> row.id == id) ?? throw new Exception("Missing price " + id);

function near(a:Float, b:Float):Bool return Math.abs(a - b) < 1e-6;

/** PT04 is the only loss allowance, so every steel mass it covers must be net. HOUSING-COSTS.md has the rule. */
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
  final plan = Plan.load(lattice).unwrap(), prices = rates();
  final m = HousingMeasures.read(plan).unwrap();
  final bars = new ProductionPlan(ManufacturingAudit.resolve(new ResolvedFraming(plan.building)),
    new ProductionLimits());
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
  final files = [
    "housing-t2-m3.hxon" => lattice,
    "housing-z-roof.hxon" => sharedRoof,
    "z-roof.hxon" => purlinRoof
  ];
  final variant = DocumentVariant.load("z-roof.hxon", path -> {
    final text = files.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  }).unwrap() ?? throw new Exception("Expected Z roof variant");
  final m = HousingMeasures.read(Plan.load(variant.source).unwrap()).unwrap();
  Expect.that(m.get("purlin_kg") > 0 && m.get("roof_beam_kg") > 0);
  Expect.that(near(m.get("steel_kg"), m.get("wall_kg")));
  Expect.that(near(line(prices, "PT04").quantity(m), 0.05 * m.get("wall_kg")));
}

/** A quote that includes stock loss sets PT04 to zero. No other line may move. */
@:test function lossInclusiveQuoteDropsOnlyPT04():Void {
  final m = HousingMeasures.read(Plan.load(lattice).unwrap()).unwrap(), prices = rates();
  final offer = HousingPrices.parse(HousingPrices.defaults().replace("steel_kg\t0.05", "steel_kg\t0")).unwrap();
  final net = new HousingCost(m, prices), inclusive = new HousingCost(m, offer);
  final allowance = line(prices, "PT04").amount(m);
  Expect.that(allowance > 0);
  for (row in offer.rows)
    Expect.equal(row.amount(m), row.id == "PT04" ? 0.0 : line(prices, row.id).amount(m));
  for (key in ["kit", "self_frame", "hired_frame", "self_house", "hired_house"])
    Expect.equal(inclusive.get(key), HousingCost.money(net.get(key) - allowance));
}
