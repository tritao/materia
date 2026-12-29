import std.schema.Schema;
import std.test.Expect;
import std.time.DateTime;
import materia.supply.ShipmentPlan;
import materia.supply.SupplyAccounting.AccountedItem;
import materia.supply.SupplyAccounting.MeasuredQuantity;
import materia.supply.SupplyAccounting.QuantityAccount;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyAccounting.SupplyStatus;
import materia.supply.SupplyBudget;
import materia.supply.SupplyBudget.AllowanceTarget;
import materia.supply.SupplyBudget.SheetOrderSpec;
import materia.supply.SupplyBudget.SupplyBudgetBuilder;
import materia.supply.SupplyCatalog;
import materia.supply.SupplyPlan;
import materia.supply.SupplyPlan.DeliveredOffer;
import materia.supply.SupplyPlan.ProductSupply;
import materia.supply.SupplyPlan.SupplyMeasures;

/** A design with fixed measures. Its windows are things to buy. */
class ExampleDesign implements SupplyMeasures {
  final values = [
    "lining_m2" => 200.0,
    "wall_height_mm" => 2700.0,
    "internal_doors" => 4.0,
    "window_tilt_and_turn_1200x1200" => 4.0,
    "window_fixed_600x600" => 1.0,
    "door_single_900x2100" => 0.0
  ];

  public function new() {}
  public function find(key:String):Null<Float> return values.get(key);
  public function counted():Array<String>
    return ["window_tilt_and_turn_1200x1200", "window_fixed_600x600", "door_single_900x2100"];
}

/** Loads the example, with `from` replaced in whichever of its files has it. */
function example(from:String = "", to:String = ""):Result<SupplyCatalog, String> {
  function change(text:String):String return from == "" ? text : text.replace(from, to);
  final files = [
    "suppliers.hxon" => Embed.text("../../examples/suppliers.hxon"),
    "materials.hxon" => Embed.text("../../examples/materials.hxon")
  ];
  final main = Embed.text("../../examples/supplies.hxon");
  if (from != "") {
    Expect.that(main.contains(from) || [for (text in files) text].exists(text -> text.contains(from)),
      from);
  }
  return SupplyCatalog.load(change(main), path -> {
    final text = files.get(path);
    return text == null ? Err('No file $path') : Ok(change(text));
  });
}

/** The chosen offer, or an empty name. */
function chosen(supply:ProductSupply, local:Bool):String {
  final best = supply.best(local);
  return best?.offer?.name() ?? "";
}

function near(actual:Float, expected:Float):Void Expect.that((actual - expected).abs() < 0.0001,
  '$actual, not $expected');

@:test function deliveredCostChargesEveryStep():Void {
  final catalog = example().unwrap();
  function price(product:String, index:Int, need:Float, perEuro:Float):DeliveredOffer {
    final entry = catalog.product(product);
    if (entry == null) throw Exception('No product $product');
    final offer = entry.offer[index];
    final quote = offer.price;
    final supplier = catalog.supplier(offer.supplier);
    if (quote == null || supplier == null) throw Exception('No price $index for $product');
    return DeliveredOffer.price(offer, supplier, quote, need, {perEuro: perEuro, vat: 23, old: false});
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
  rejects("length = 2500mm", "");
  rejects("length = 2500mm", "length = -2500mm");
  rejects("length = 1500mm", "length = 1600mm");
  rejects("pack = 15", "width = 100mm\nlength = 100mm");
  rejects("volume = 0.04", "");
  rejects("volume = 0.04", "volume = 0.04\nfreight = 100");
  rejects("shipment = #container", "shipment = #lorry");
  rejects("charges = 500", "charges = -500");
  rejects('country = "ES"', 'country = "Spain"');
  rejects("2026-12-12", "12/12/2026");
  rejects("supplier = #paints", "supplier = #painter");
  rejects("product = #paint", "product = #varnish");
  rejects("alternatives = [#fibre-board]", "alternatives = [#paint]");
  rejects("alternatives = [#fibre-board]", "alternatives = [#board]");
  rejects('cost = "PT22"', 'cost = "PT32"');
  rejects('cost = "PT22"', "");
  rejects("amount = 1.1", "amount = 0");
  rejects('labour = 24\n    basis = "Invented split"', "labour = 24");
  rejects('import "suppliers.hxon"', 'import "shops.hxon"');
}

@:test function supplyPlanChoosesOffersForTheDesign():Void {
  final today = DateTime.parseIso("2026-12-24").unwrap();
  function read(from:String, to:String):Result<SupplyPlan, String>
    return SupplyPlan.read(example(from, to).unwrap(), ExampleDesign(), today);
  final plan = read("", "").unwrap();

  // The cheaper 2021 price loses to a current one but is used when nothing else is left.
  final boards = plan.parts[0].items[0];
  near(boards.need, 220);
  Expect.equal(chosen(boards.supply, true), "Standard board");
  final stale = read('date = "2026-12-10"', 'date = "2020-12-10"').unwrap();
  Expect.equal(chosen(stale.parts[0].items[0].supply, true), "Standard board, old list");

  // An import without freight and duty is never compared as a delivered price.
  Expect.equal(chosen(boards.supply, false), "");

  // Goods from inside the EU pay freight but no duty.
  final german = read('country = "CN"', 'country = "DE"').unwrap();
  Expect.equal(german.parts[0].items[0].supply.offers[2].flags().join(", "), "delivery missing");
  Expect.equal(boards.supply.offers[2].flags().join(", "), "delivery missing, duty missing");
  final duty = read("duty = 10", "").unwrap();
  Expect.equal(chosen(duty.parts[1].items[0].supply, false), "");

  // The cheapest window does not fit, so it never wins.
  final windows = plan.parts[1].items[0].supply;
  Expect.equal(chosen(windows, true), "PVC window");
  Expect.equal(chosen(windows, false), "Aluminium window");

  // Paint for two parts is bought together. A product without a price is listed, not left out.
  near(plan.parts[2].items[0].need, 2);
  near(plan.parts[2].items[0].supply.need, 62);
  Expect.that(plan.parts[2].items[1].supply.chosen() == null);
  final list = plan.shoppingList();
  Expect.that(list.contains("| Door handles | 4.00 pair | Door handle | – | – | – | no price |"), list);
  Expect.that(list.contains("Fibre gypsum board 12.5 mm (€"), list);
  Expect.that(list.contains("for the 4 of 5 items with a price"), list);

  Expect.that(read("2026-12-12", "2027-12-12").isErr());
  Expect.that(read('per = "lining_m2"', 'per = "lining"').isErr());
}

@:test function sheetsAreCountedWithTheirSize():Void {
  final today = DateTime.parseIso("2026-12-24").unwrap();
  function list(from:String, to:String):String
    return SupplyPlan.read(example(from, to).unwrap(), ExampleDesign(), today).unwrap().shoppingList();

  // 220 m² takes 74 boards of 3 m². They are shorter than the wall.
  final short = list("", "");
  Expect.that(short.contains("| Plasterboard 12.5 mm | 1200 × 2500 mm | 74 | Boards: needs a joint to cover 2700 mm |"),
    short);
  final tall = list("length = 2500mm", "length = 3000mm");
  Expect.that(tall.contains("| Plasterboard 12.5 mm | 1200 × 3000 mm | 62 |  |"), tall);

  // A pack of two sheets is ordered whole.
  final packs = list("product = #board\n      alternatives = [#fibre-board]", "product = #fibre-board");
  Expect.that(packs.contains("| Fibre gypsum board 12.5 mm | 1000 × 1500 mm | 148 |"), packs);
  Expect.that(!list("width = 1200mm\n      length = 2500mm", "pack = 3").contains("## Sheets to order"));

  Expect.that(SupplyPlan.read(example('cover = "wall_height_mm"', 'cover = "wall_height"').unwrap(),
    ExampleDesign(), today).isErr());
}

@:test function supplyPlanReportsWhatItDoesNotBuy():Void {
  final today = DateTime.parseIso("2026-12-24").unwrap();
  final plan = SupplyPlan.read(example('per = "window_tilt_and_turn_1200x1200"',
    'per = "door_single_900x2100"').unwrap(), ExampleDesign(), today).unwrap();
  // Nothing buys either window, and the design has no such door.
  Expect.equal(plan.uncovered.join(", "), "4 × window_tilt_and_turn_1200x1200, 1 × window_fixed_600x600");
  Expect.equal(plan.unused.join(", "), "Room windows");
  final list = plan.shoppingList();
  Expect.that(list.contains("- 1 × window_fixed_600x600"), list);
  Expect.that(list.contains("Not needed for this design: Room windows."), list);
}

@:test function shipmentsPayForWholeLoads():Void {
  final today = DateTime.parseIso("2026-12-24").unwrap();
  function read(from:String, to:String):ShipmentPlan
    return ShipmentPlan.read(SupplyPlan.read(example(from, to).unwrap(), ExampleDesign(),
      today).unwrap()).unwrap()[0];
  final orders = read("", "").orders;

  // 74 packs weigh 1,924 of 20,000 kg, but pay for the whole container. The charges pay no duty.
  final one = orders[0];
  Expect.equal(one.loads, 1);
  near(one.fill, 0.0962);
  near(one.lines[0].offer.duty, (148 + 2000) * 0.05);
  near(one.imported(), ((148 + 2000) * 1.05 + 500) * 1.23);
  near(one.local(), (444 + 60) * 1.23);

  // Ten designs nearly fill it, and then it saves money.
  final ten = orders[3];
  Expect.equal(ten.designs, 10);
  near(ten.fill, 0.9542);
  near(ten.imported(), ((1468 + 2000) * 1.05 + 500) * 1.23);
  Expect.that(ten.imported() < ten.local());

  // Goods that cost more before freight, or lack a duty, cannot help to pay for it.
  final dear = read("price = 2.5\n      currency = \"USD\"\n      vat = 0\n      date = \"2026-12-05\"\n      duty = 5",
    "price = 25\nduty = 5");
  Expect.that(dear.orders[3].lines.length == 0 && dear.orders[3].loads == 0);
  Expect.that(dear.skipped[0].contains("before freight"), dear.skipped[0]);
  Expect.equal(read("duty = 5", "").skipped.join(""), "**Plasterboard 12.5 mm.** Its duty is not known");
}

@:test function equipmentNeedsNoDesign():Void {
  final today = DateTime.parseIso("2026-12-24").unwrap();
  Expect.that(SupplyPlan.read(example().unwrap(), null, today).isErr());
  final main =
    'import "materials.hxon" import "suppliers.hxon" SupplyCatalog "Tools" {
    currency "USD" { perEuro = 1.25 date = "2026-12-01" source = "Invented rate" }
    shipment "Example container" #container { freight = 1 volume = 1 mass = 1 date = "2026-12-01" basis = "Invented" }
    part "Tools" { item "Window" { product = #window amount = 2 } }
  }';
  final catalog = SupplyCatalog.load(main, path -> Ok(path == "materials.hxon"
    ? Embed.text("../../examples/materials.hxon") : Embed.text("../../examples/suppliers.hxon"))).unwrap();
  near(SupplyPlan.read(catalog, null, today).unwrap().parts[0].items[0].need, 2);
}

@:test function quantityAccountingEnforcesSingleStatusAndBasis():Void {
  final account = QuantityAccount("R-test", "net-steel");
  account.add(AccountedItem("steel/wall", "Wall steel", MeasuredQuantity(1500, "kg", QuantityBasis.Net),
    SupplyStatus.Supplied("PT02"))).unwrap();
  account.add(AccountedItem("steel/loss", "Stock loss", MeasuredQuantity(75, "kg", QuantityBasis.Net),
    SupplyStatus.Supplied("PT04"), true, "steel/wall")).unwrap();
  account.add(AccountedItem("fixings/rivets", "Rivets", MeasuredQuantity(1000, "units", QuantityBasis.Net),
    SupplyStatus.Included("PT05"))).unwrap();
  account.add(AccountedItem("cost/PT05", "Fixings lot", MeasuredQuantity(1, "lot", QuantityBasis.Lot),
    SupplyStatus.Supplied("PT05"))).unwrap();
  account.add(AccountedItem("cost/hired", "Hired crew", MeasuredQuantity(1, "lot", QuantityBasis.Lot),
    SupplyStatus.NotSupplied)).unwrap();
  Expect.that(account.verifyComplete().isOk());
  near(account.total("kg", QuantityBasis.Net), 1575);
  near(account.total("lot", QuantityBasis.Lot), 1);

  // Duplicate physical items are rejected.
  Expect.that(account.add(AccountedItem("steel/wall", "Wall steel again",
    MeasuredQuantity(10, "kg", QuantityBasis.Net), SupplyStatus.Supplied("PT02"))).isErr());
  // Missing units, negative quantities and blank targets are rejected.
  Expect.that(account.add(AccountedItem("bad/unit", "No unit", MeasuredQuantity(1, "", QuantityBasis.Net),
    SupplyStatus.Supplied("PT02"))).isErr());
  Expect.that(account.add(AccountedItem("bad/neg", "Negative", MeasuredQuantity(-1, "kg", QuantityBasis.Net),
    SupplyStatus.Supplied("PT02"))).isErr());
  Expect.that(account.add(AccountedItem("bad/line", "No line", MeasuredQuantity(1, "kg", QuantityBasis.Net),
    SupplyStatus.Supplied(""))).isErr());
}

@:test function quantityAccountingRejectsLossAllowanceOnOrderedBasis():Void {
  final doubled = QuantityAccount("R-test", "bars");
  doubled.add(AccountedItem("steel/bars", "Ordered bars", MeasuredQuantity(2800, "kg", QuantityBasis.Ordered),
    SupplyStatus.Supplied("shop-bars"))).unwrap();
  doubled.add(AccountedItem("steel/loss", "PT04 allowance", MeasuredQuantity(130, "kg", QuantityBasis.Net),
    SupplyStatus.Supplied("PT04"), true, "steel/bars")).unwrap();
  Expect.that(doubled.verify().isErr());

  // Zeroing the loss allowance removes the conflict.
  final clean = QuantityAccount("R-test", "bars");
  clean.add(AccountedItem("steel/bars", "Ordered bars", MeasuredQuantity(2800, "kg", QuantityBasis.Ordered),
    SupplyStatus.Supplied("shop-bars"))).unwrap();
  clean.add(AccountedItem("steel/member/1", "Stud 1", MeasuredQuantity(9.4, "kg", QuantityBasis.Net),
    SupplyStatus.Included("shop-bars"))).unwrap();
  clean.add(AccountedItem("steel/loss", "PT04 allowance", MeasuredQuantity(0, "kg", QuantityBasis.Net),
    SupplyStatus.NotSupplied, true, "steel/bars")).unwrap();
  Expect.that(clean.verifyComplete().isOk());
  near(clean.total("kg", QuantityBasis.Ordered), 2800);
  near(clean.total("kg", QuantityBasis.Net), 0);

  // An Included item whose owner does not exist is rejected.
  final orphan = QuantityAccount("R-test", "orphan");
  orphan.add(AccountedItem("cabinet/1", "Base cabinet", MeasuredQuantity(1, "unit", QuantityBasis.Net),
    SupplyStatus.Included("PT99"))).unwrap();
  Expect.that(orphan.verify().isErr());
}

@:test function supplyPlanAccountingSurfacesUnresolvedItems():Void {
  final today = DateTime.parseIso("2026-12-24").unwrap();
  final plan = SupplyPlan.read(example().unwrap(), ExampleDesign(), today).unwrap();
  final account = plan.accounting("R-ex", "default").unwrap();
  Expect.equal(account.unresolved().length, 1);
  Expect.equal(account.unresolved()[0].path, "uncovered/window_fixed_600x600");
  Expect.that(account.verifyComplete().isErr());
  Expect.that(account.csv().contains("uncovered/window_fixed_600x600"));
}

@:test function quantityAccountingMergePreservesOwnersAndRejectsDuplicates():Void {
  final a = QuantityAccount("R-merge", "opt");
  a.add(AccountedItem("boards", "Boards", MeasuredQuantity(30, "m²", QuantityBasis.Ordered),
    SupplyStatus.Supplied("LINE-B"))).unwrap();
  a.add(AccountedItem("room/r1", "Room 1", MeasuredQuantity(26, "m²", QuantityBasis.Net),
    SupplyStatus.Included("boards"))).unwrap();

  final b = QuantityAccount("R-merge", "opt");
  b.add(AccountedItem("win/1", "Window 1", MeasuredQuantity(1, "unit", QuantityBasis.Net),
    SupplyStatus.Supplied("LINE-W"))).unwrap();

  final combined = QuantityAccount("R-merge", "opt");
  combined.merge(a, "linings").unwrap();
  combined.merge(b, "openings").unwrap();
  Expect.that(combined.verifyComplete().isOk());
  final roomEntry = combined.byPath("linings/room/r1") ?? throw Exception("Missing linings/room/r1");
  Expect.equal(roomEntry.status, SupplyStatus.Included("linings/boards"));
  Expect.that(combined.merge(b, "openings").isErr());
}

@:test function quantityAccountingMergeScopesLinePrefixesAndTargets():Void {
  final sub = QuantityAccount("R-sub", "opt");
  sub.add(AccountedItem("frame/steel", "Frame steel", MeasuredQuantity(120, "kg", QuantityBasis.Net),
    SupplyStatus.Supplied("STEEL"))).unwrap();
  sub.add(AccountedItem("frame/bolts", "Bolts", MeasuredQuantity(40, "unit", QuantityBasis.Net),
    SupplyStatus.Included("STEEL"))).unwrap();
  sub.add(AccountedItem("frame/loss", "Steel waste", MeasuredQuantity(6, "kg", QuantityBasis.Net),
    SupplyStatus.Supplied("LOSS"), true, "frame")).unwrap();

  final root = QuantityAccount("R-root", "opt");
  root.merge(sub, "unit/a", "a:").unwrap();
  root.merge(sub, "unit/b", "b:").unwrap();
  Expect.that(root.verifyComplete().isOk());
  Expect.equal((root.byPath("unit/a/frame/steel") ?? throw Exception("Missing a")).status,
    SupplyStatus.Supplied("a:STEEL"));
  Expect.equal((root.byPath("unit/b/frame/bolts") ?? throw Exception("Missing b")).status,
    SupplyStatus.Included("b:STEEL"));
  near(root.total("kg", QuantityBasis.Net), 252.0);
}

@:test function supplyBudgetEngineHandlesNonAecWorkshopMaterialsWasteLabourAndSundries():Void {
  final builder = SupplyBudgetBuilder("R-bench-1", "workshop");
  builder.addOrderedLine({
    category: "frame",
    id: "alu-extrusion",
    label: "4040 aluminium extrusion",
    unit: "m",
    netQuantity: 12.0,
    orderedQuantity: 13.2,
    materialRateExVat: 18.5,
    labourRateExVat: 12.0,
    vatPercent: 23.0,
    supplyLine: "ALU-4040",
    orderedPath: "frame/ordered/alu",
    netPath: "frame/net/alu",
    labourPath: "frame/labour/alu",
    sundriesRateExVat: 1.5,
    sundriesPath: "frame/sundries/alu"
  }).unwrap();
  builder.addDirectLine({
    category: "electronics",
    id: "stepper-kit",
    label: "NEMA23 stepper + driver",
    unit: "unit",
    quantity: 4.0,
    basis: QuantityBasis.Net,
    materialRateExVat: 65.0,
    materialsExVat: 260.0,
    materialsVat: 59.8,
    materialsIncVat: 319.8,
    labourRateExVat: 25.0,
    vatPercent: 23.0,
    supplyLine: "ELEC-NEMA23",
    itemPath: "electronics/steppers",
    labourPath: "electronics/labour/steppers",
    labourLabel: "Stepper wiring labour"
  }).unwrap();

  final budget = builder.build(["frame", "electronics"], [
    "frame" => "Structural frame",
    "electronics" => "Motion & electronics"
  ]).unwrap();
  Expect.equal(budget.lines.length, 2);
  Expect.equal(budget.byCategory.length, 2);
  Expect.that(budget.account.verifyComplete().isOk());
  near(budget.lines[0].wastePercent, 10.0);
  near(budget.lines[0].materialsExVat, 244.2);
  near(budget.lines[0].labourExVat, 144.0);
  near(budget.lines[0].sundriesExVat, 18.0);
  near(budget.totalMaterialsExVat, 504.2);
  near(budget.totalLabourExVat, 244.0);
  near(budget.totalSundriesExVat, 18.0);
  near(budget.grandTotalExVat, 766.2);
  Expect.that(budget.csv("CNC Router").contains("grand_total,,,CNC Router"));
  Expect.that(budget.summary("Workshop CNC Router").contains("Structural frame"));

  // Stacking an extra percentage loss allowance on top of an Ordered line fails build verification.
  final bad = SupplyBudgetBuilder("R-bench-bad", "workshop");
  bad.addOrderedLine({
    category: "frame",
    id: "alu",
    label: "Extrusion",
    unit: "m",
    netQuantity: 10.0,
    orderedQuantity: 11.0,
    materialRateExVat: 10.0,
    labourRateExVat: 5.0,
    vatPercent: 23.0,
    supplyLine: "ALU",
    orderedPath: "frame/ordered",
    netPath: "frame/net",
    labourPath: "frame/labour"
  }).unwrap();
  bad.addLossAllowance("frame/extra-loss", "Extra waste", 0.5, "m", "LOSS", "frame/ordered").unwrap();
  Expect.that(bad.build(["frame"], ["frame" => "Frame"]).isErr());
}

@:test function supplyBudgetOrdersSheetsAndComparesAllowances():Void {
  final today = DateTime.parseIso("2026-12-24").unwrap();
  final catalog = example().unwrap();
  final boardProd = catalog.product("board") ?? throw Exception("Missing board product");
  final match = SupplyBudget.bestCatalogOffer(catalog, boardProd, 0, today, true).unwrap()
    ?? throw Exception("Expected catalog sheet offer");
  final quote = SupplyBudget.orderCatalogSheets(match, 20.0, 10.0);
  Expect.that(quote.orderedSheets > 0);
  Expect.that(quote.orderedAreaM2 >= 22.0);
  Expect.that(quote.materialsIncVat > quote.materialsExVat);

  final spec = SheetOrderSpec("ply-18", "Birch plywood 18 mm", "1220x2440 sheet", "Local mill", 1220, 2440, 1,
    42.0, 23.0, 15.0, 1);
  Expect.that(spec.valid());
  final explicit = SupplyBudget.orderSheets(spec, 8.0, 10.0);
  Expect.equal(explicit.orderedSheets, 3);
  near(explicit.materialsExVat, 141.0);

  final plan = SupplyPlan.read(catalog, ExampleDesign(), today).unwrap();
  final targets:Map<String, AllowanceTarget> = [
    "PT32" => AllowanceTarget(200.0, "m²", 40.0, 8000.0),
    "PT22" => AllowanceTarget(5.0, "unit", 350.0, 1750.0)
  ];
  final compared = SupplyBudget.compareAllowances(plan, id -> targets.get(id)).unwrap();
  Expect.equal(compared.length, 2);
  final md = SupplyBudget.renderAllowances(plan, compared);
  Expect.that(md.contains("PT32") && md.contains("Best PT/ES"));
}

@:test function supplyCatalogSchemaHasZeroDriftFromStructs():Void {
  final derived = SupplyCatalog.schema().unwrap();
  final exported = Schema.exportHxon(derived);
  final checkedIn = Embed.text("../../schemas/supply-catalog.schema.hxon");
  Expect.equal(exported, checkedIn);
  final reparsed = Schema.parse(checkedIn).unwrap();
  Expect.equal(reparsed.root, "SupplyCatalog");
  Expect.equal(derived.kinds().join(","), reparsed.kinds().join(","));
  for (kind in derived.kinds()) {
    final a = derived.rule(kind);
    final b = reparsed.rule(kind);
    Expect.that(a != null && b != null, kind);
    if (a == null || b == null) continue;
    Expect.equal(a.labels, b.labels);
    Expect.equal(a.children.join(","), b.children.join(","));
    for (name => field in a.fields) {
      final other = b.fields.get(name);
      Expect.that(other != null, '$kind.$name');
      if (other == null) continue;
      Expect.equal(field.type, other.type);
      Expect.equal(field.required, other.required);
      Expect.equal(field.values?.join(",") ?? "", other.values?.join(",") ?? "");
      Expect.equal(field.description ?? "", other.description ?? "");
    }
  }
}
