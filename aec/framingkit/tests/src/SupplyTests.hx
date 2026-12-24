import archkit.HousingCost;
import archkit.HousingCost.HousingPrices;
import archkit.HousingMeasures;
import archkit.Plan;
import archkit.SupplyCatalog;
import archkit.SupplyPlan;
import archkit.SupplyPlan.DeliveredOffer;
import archkit.SupplyPlan.ProductSupply;
import std.test.Expect;
import std.time.DateTime;

/** Loads the example, with `from` replaced in whichever of its files has it. */
function example(from:String = "", to:String = ""):Result<SupplyCatalog, String> {
  function change(text:String):String return from == "" ? text : text.replace(from, to);
  final files = [
    "suppliers.hxon" => Embed.text("../../examples/supplies/suppliers.hxon"),
    "materials.hxon" => Embed.text("../../examples/supplies/materials.hxon")
  ];
  final main = Embed.text("../../examples/supplies/supplies.hxon");
  if (from != "") Expect.that(main.contains(from) || [for (text in files) text].exists(text -> text.contains(from)),
    from);
  return SupplyCatalog.load(change(main), path -> {
    final text = files.get(path);
    return text == null ? Err('No file $path') : Ok(change(text));
  });
}

/** The chosen offer, or an empty name. */
function chosen(supply:ProductSupply, local:Bool):String {
  final best = supply.best(local);
  return best == null ? "" : best.offer.name();
}

function near(actual:Float, expected:Float):Void Expect.that((actual - expected).abs() < 0.0001,
  '$actual, not $expected');

@:test function deliveredCostChargesEveryStep():Void {
  final catalog = example().unwrap();
  function price(product:String, index:Int, need:Float, perEuro:Float):DeliveredOffer {
    final entry = catalog.product(product);
    if (entry == null) throw new Exception('No product $product');
    final offer = entry.offer[index], quote = offer.price, supplier = catalog.supplier(offer.supplier);
    if (quote == null || supplier == null) throw new Exception('No price $index for $product');
    return DeliveredOffer.price(offer, supplier, quote, need, perEuro, 23, false);
  }

  // Shop price with VAT: 4 × 246 / 1.23 = 800, plus 80 delivery, plus 23%.
  final local = price("window", 0, 4, 1);
  near(local.goods, 800);
  near(local.vat, 202.4);
  near(local.total(), 1082.4);

  // Dollars are divided by the rate. Five is the minimum, although four are needed.
  final imported = price("window", 1, 4, 1.25);
  Expect.equal(imported.packs, 5);
  near(imported.goods, 400);
  near(imported.freight, 400);
  near(imported.duty, 80);
  near(imported.total(), 1082.4);
  near(imported.unit(), 270.6);

  // A part pack is a whole pack, and an exact number of packs stays exact.
  Expect.equal(price("board", 0, 3.1, 1).packs, 2);
  Expect.equal(price("board", 0, 0.3 * 10, 1).packs, 1);
}

@:test function supplyCatalogRejectsUnusableRecords():Void {
  Expect.that(example().isOk());
  function rejects(from:String, to:String):Void Expect.that(example(from, to).isErr(), to);
  rejects("perEuro = 1.25", "perEuro = 0");
  rejects('"USD" {', '"CNY" {');
  rejects("pack = 15", "pack = 0");
  rejects("price = 36.3", "price = -36.3");
  rejects('country = "ES"', 'country = "Spain"');
  rejects("2026-12-12", "12/12/2026");
  rejects("supplier = #paints", "supplier = #painter");
  rejects("product = #paint", "product = #varnish");
  rejects("alternatives = [#fibre-board]", "alternatives = [#paint]");
  rejects("alternatives = [#fibre-board]", "alternatives = [#board]");
  rejects('cost = "PT22"', 'cost = "PT32"');
  rejects('cost = "PT22"', "");
  rejects("amount = 4", "amount = 0");
  rejects('labour = 24\n    basis = "Invented split"', "labour = 24");
  rejects('import "suppliers.hxon"', 'import "shops.hxon"');
}

@:test function supplyPlanUsesHouseMeasures():Void {
  final house = Plan.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap();
  final cost = new HousingCost(HousingMeasures.read(house).unwrap(),
    HousingPrices.parse(HousingPrices.defaults()).unwrap());
  final today = DateTime.parseIso("2026-12-24").unwrap();
  function read(from:String, to:String):Result<SupplyPlan, String>
    return SupplyPlan.read(example(from, to).unwrap(), cost, today);
  final plan = read("", "").unwrap();

  // The allowance still matches the catalogue and splits without a remainder.
  final lining = plan.allowances[0];
  near(lining.allowance, 7514.75);
  near(lining.labour + lining.materials(), lining.allowance);
  near(lining.contracted, lining.materials() * 1.06 / 1.23);

  // The cheaper 2021 price loses to a current one but is used when nothing else is left.
  final boards = plan.parts[0].items[0];
  near(boards.need, cost.measures.get("lining_m2") * 1.1);
  Expect.equal(chosen(boards.supply, true), "Standard board, 3 m²");
  Expect.that(!lining.local.old && lining.local.missing.length == 0);
  final stale = read('date = "2026-12-10"', 'date = "2020-12-10"').unwrap();
  Expect.equal(chosen(stale.parts[0].items[0].supply, true), "Standard board, old list");
  Expect.that(stale.allowances[0].local.old);

  // An import without freight and duty is never compared as a delivered price.
  Expect.equal(chosen(boards.supply, false), "");
  Expect.equal(lining.imported.missing.length, 2);

  // Goods from inside the EU pay freight but no duty.
  final german = read('country = "CN"', 'country = "DE"').unwrap();
  Expect.equal(german.parts[0].items[0].supply.offers[2].flags().join(", "), "delivery missing");
  Expect.equal(boards.supply.offers[2].flags().join(", "), "delivery missing, duty missing");
  final duty = read("duty = 10", "").unwrap();
  Expect.equal(chosen(duty.parts[1].items[0].supply, false), "");

  // The cheapest window does not fit, so the comparison skips it.
  final windows = plan.parts[1].items[0].supply;
  Expect.equal(chosen(windows, true), "PVC window");
  Expect.equal(chosen(windows, false), "Aluminium window");
  final openings = plan.allowances[1];
  near(openings.materials(), 6.12 * 400);
  near(openings.local.total, 1082.4);
  near(openings.imported.total, 1082.4);

  // Paint for two parts is bought together. A product without a price is listed, not left out.
  final doors = cost.measures.get("internal_doors");
  near(plan.parts[2].items[0].need, doors * 0.5);
  near(plan.parts[2].items[0].supply.need, cost.measures.get("lining_m2") * 0.3 + doors * 0.5);
  Expect.that(plan.parts[2].items[1].supply.chosen() == null);
  final list = plan.shoppingList();
  Expect.that(list.contains("| Door handles | 4.00 pair | Door handle | – | – | – | no price |"), list);
  Expect.that(list.contains("Fibre gypsum board 12.5 mm (€"), list);
  Expect.that(list.contains("for the 4 of 5 items with a price"), list);

  Expect.that(read('cost = "PT22"', 'cost = "PT99"').isErr());
  Expect.that(read("labour = 100", "labour = 501").isErr());
  Expect.that(read("2026-12-12", "2027-12-12").isErr());
  Expect.that(read('per = "lining_m2"', 'per = "lining"').isErr());
}
