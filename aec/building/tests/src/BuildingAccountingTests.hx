import materia.arch.Plan;
import materia.building.BuildingCheck;
import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.HousingSupplies;
import materia.building.delivery.AecBuildingDefaults;
import materia.building.delivery.BuildingCli;
import materia.building.delivery.HousingAccounting;
import materia.building.delivery.HousingTakeoff;
import materia.framing.ManufacturingAudit;
import materia.framing.ProductionPlan;
import materia.framing.ProductionPlan.ProductionLimits;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import materia.supply.SupplyAccounting.AccountedItem;
import materia.supply.SupplyAccounting.QuantityAccount;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyAccounting.SupplyStatus;
import materia.supply.SupplyCatalog;
import materia.supply.SupplyPlan;
import std.test.Expect;
import std.time.DateTime;

function loadT2():Plan {
  WasmTestFs.ensure();
  return FramingPipeline.loadFile("../../framing/examples/housing-t2.hxon",
    extensions: MepAuthoring.extensions()).unwrap();
}

function loadT2ZRoof():Plan {
  WasmTestFs.ensure();
  return BuildingCli.loadHouse("../../framing/examples/housing-t2-z-roof.hxon").unwrap();
}

function near(actual:Float, expected:Float):Void
  Expect.that((actual - expected).abs() < 1e-4, '$actual, not $expected');

function defaultPrices():HousingPrices return HousingPrices.parse(HousingPrices.defaults()).unwrap();

function item(account:QuantityAccount, path:String):AccountedItem
  return account.byPath(path) ?? throw Exception("Missing accounted item " + path);

function exampleSupplies():SupplyCatalog {
  final main = Embed.text("../../../../core/supply/examples/supplies.hxon");
  return SupplyCatalog.load(main, path -> switch path {
    case "suppliers.hxon": Ok(Embed.text("../../../../core/supply/examples/suppliers.hxon"));
    case "materials.hxon": Ok(Embed.text("../../../../core/supply/examples/materials.hxon"));
    default: Err('No file $path');
  }).unwrap();
}

@:test function housingAccountingReconcilesNetSteelAndLots():Void {
  final plan = loadT2();
  final measures = HousingTakeoff.read(plan).unwrap();
  final cost = HousingCost(measures, defaultPrices());
  final account = HousingAccounting.read(plan, cost, option: "self", revision: "R-t2").unwrap();

  Expect.that(account.verifyComplete().isOk());
  // Net steel mass equals shop members plus the 5% PT04 loss allowance, with zero double-counting.
  near(account.total("kg", QuantityBasis.Net), measures.get("steel_kg") * 1.05);
  near(account.total("kg", QuantityBasis.Ordered), 0);
  // Roof sandwich panels carry an explicit Ordered basis.
  Expect.equal(item(account, "cost/PT56").quantity.basis, QuantityBasis.Ordered);
  // Fixings and standard base cabinets are accounted under their lots rather than silently omitted or doubled.
  Expect.equal(item(account, "fixings/rivets").status, SupplyStatus.Included("PT05"));
  Expect.equal(item(account, "fixings/anchors").status, SupplyStatus.Included("PT05"));
  Expect.that(account.items.exists(e -> e.path.startsWith("fitout/cabinet/")
    && e.status == SupplyStatus.Included("PT39")));
  // Self assembly supplies group 02 and leaves group 03 NotSupplied.
  Expect.equal(item(account, "cost/PT07").status, SupplyStatus.Supplied("PT07"));
  Expect.equal(item(account, "cost/PT11").status, SupplyStatus.NotSupplied);

  // Hired assembly flips groups 02 and 03 so alternatives are never summed together.
  final hired = HousingAccounting.read(plan, cost, option: "hired", revision: "R-t2").unwrap();
  Expect.that(hired.verifyComplete().isOk());
  Expect.equal(item(hired, "cost/PT07").status, SupplyStatus.NotSupplied);
  Expect.equal(item(hired, "cost/PT11").status, SupplyStatus.Supplied("PT11"));
  Expect.that(HousingAccounting.read(plan, cost, option: "both").isErr());
}

@:test function barPlanRejectsDoubleCountedLossAllowance():Void {
  final plan = loadT2();
  final measures = HousingTakeoff.read(plan).unwrap();
  final bars = ProductionPlan(ManufacturingAudit.resolve(ResolvedFraming(plan.building)),
    ProductionLimits());

  // Default prices include a 5% PT04 stock-loss allowance, which conflicts with ordered bars.
  final withLoss = HousingCost(measures, defaultPrices());
  Expect.that(HousingAccounting.read(plan, withLoss, bars, option: "self").isErr());

  // Dropping PT04 to zero reconciles cleanly: bars are Ordered + Supplied, channel members are Included("shop-bars").
  final lossFree = HousingPrices.parse(HousingPrices.defaults().replace("steel_kg\t0.05", "steel_kg\t0")).unwrap();
  final account = HousingAccounting.read(plan, HousingCost(measures, lossFree), bars, option: "self").unwrap();
  Expect.that(account.verifyComplete().isOk());
  near(account.total("kg", QuantityBasis.Ordered), bars.orderedKg);
  Expect.equal(item(account, "cost/PT04").status, SupplyStatus.NotSupplied);
  Expect.that(account.items.exists(e -> e.path.startsWith("steel/shop/")
    && e.status == SupplyStatus.Included("shop-bars")));
}

@:test function purlinRoofMembersReconcileOnceWithoutLoss():Void {
  final plan = loadT2ZRoof();
  final measures = HousingTakeoff.read(plan).unwrap();
  final cost = HousingCost(measures, defaultPrices());
  final account = HousingAccounting.read(plan, cost, option: "self").unwrap();

  Expect.that(account.verifyComplete().isOk());
  // Net steel kg equals wall steel * 1.05 + purlin steel + roof beams.
  final expectedKg = measures.get("wall_kg") * 1.05 + measures.get("purlin_kg") + measures.get("roof_beam_kg");
  near(account.total("kg", QuantityBasis.Net), expectedKg);
  Expect.that(account.items.exists(e -> e.path.startsWith("steel/roof/") && e.status == SupplyStatus.Supplied("PT75")));
  Expect.that(account.items.exists(e -> e.path.startsWith("steel/roof/") && e.status == SupplyStatus.Supplied("PT76")));
}

@:test function supplyPlanUncoveredItemsAreFlaggedUnresolved():Void {
  final plan = loadT2();
  final cost = HousingCost(HousingTakeoff.read(plan).unwrap(), defaultPrices());
  final supplies = HousingSupplies.read(plan, cost).unwrap();
  final today = DateTime.parseIso("2026-12-24").unwrap();
  final supplyPlan = SupplyPlan.read(exampleSupplies(), supplies, today).unwrap();
  final account = HousingAccounting.read(plan, cost, null, supplyPlan, "self", "R-t2").unwrap();

  Expect.that(account.unresolved().length > 0);
  Expect.that(account.unresolved().exists(e -> e.path == "supply/uncovered/window_tilt_and_turn_600x600"));
  Expect.that(account.verifyComplete().isErr());
}

@:test function houseCheckPassesOnCanonicalT2():Void {
  final plan = loadT2();
  final check = BuildingCheck.read(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(check.problems.length, 0);
  Expect.that(check.report().contains("No problems found."));
}

@:test function twoStoreyHipReconcilesCompleteHousingAccounting():Void {
  WasmTestFs.ensure();
  final plan = FramingPipeline.loadFile("../../framing/examples/housing-two-storey-hip.hxon",
    extensions: MepAuthoring.extensions()).unwrap();
  final measures = HousingTakeoff.read(plan).unwrap();
  final cost = HousingCost(measures, defaultPrices());
  final account = HousingAccounting.read(plan, cost, option: "self", revision: "R-serra").unwrap();
  Expect.that(account.verifyComplete().isOk());
  Expect.equal(account.unresolved().length, 0);
  near(account.total("kg", QuantityBasis.Net), measures.get("steel_kg") * 1.05);
  Expect.that(account.items.exists(e -> e.path.startsWith("steel/shop/10/")));
  Expect.that(account.items.exists(e -> e.path.startsWith("steel/shop/20/")));
}
