import materia.building.HousingCost;
import materia.building.delivery.AecBuildingDefaults;
import materia.building.delivery.HousingTakeoff;
import materia.building.HousingCost.HousingPrices;
import materia.building.SiteBudget;
import materia.building.SiteBudget.BuildingBudgetKind;
import materia.building.SiteDocument;
import materia.building.delivery.SitePackage;
import std.fs.Files;
import std.fs.Path;
import std.test.Expect;
import materia.supply.SupplyAccounting.QuantityBasis;

final estateSource = Embed.text("../../examples/plot-two-houses-warehouse.hxon");
final kitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
final t2PlanSource = Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon");
final t1Source = Embed.text("../../../framing/examples/housing-t1.hxon");
final t2Source = Embed.text("../../../framing/examples/housing-t2.hxon");
final warehouseSource = Embed.text("../../examples/warehouse-500.hxon");

function estateLoader(path:String):Result<String, String> return switch path {
  case "../../framing/examples/housing-t1.hxon" | "housing-t1.hxon": Ok(t1Source);
  case "../../framing/examples/housing-t2.hxon" | "housing-t2.hxon": Ok(t2Source);
  case "../../framing/examples/kits/casa-patio-t2-plan.hxon" | "kits/casa-patio-t2-plan.hxon": Ok(t2PlanSource);
  case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
  case "warehouse-500.hxon": Ok(warehouseSource);
  default: Err('Unexpected building source $path');
};

function near(actual:Float, expected:Float, tol:Float = 1e-2):Void
  Expect.that((actual - expected).abs() < tol, '$actual, not $expected');

@:test function siteBudgetRollsUpTwoHousesWarehouseAndEarthworksWithoutDoubleCounting():Void {
  final doc = SiteDocument.loadText(estateSource, estateLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final budget = SiteBudget.compute(doc, {option: "self", revision: "S-test"}).unwrap();

  Expect.equal(budget.buildings.length, 3);
  Expect.equal(budget.housingCount, 2);
  Expect.equal(budget.generalCount, 1);

  final house1 = budget.buildings.find(b -> b.id == "house-1") ?? throw Exception("Missing house-1");
  final house2 = budget.buildings.find(b -> b.id == "house-2") ?? throw Exception("Missing house-2");
  final warehouse = budget.buildings.find(b -> b.id == "warehouse-1") ?? throw Exception("Missing warehouse-1");

  Expect.equal(house1.kind, BuildingBudgetKind.Housing);
  Expect.equal(house2.kind, BuildingBudgetKind.Housing);
  Expect.equal(warehouse.kind, BuildingBudgetKind.General);
  Expect.that(house1.selfHouseEur > 100000.0);
  Expect.that(house2.selfHouseEur > house1.selfHouseEur);
  Expect.that(warehouse.concreteM3 > 140.0);
  Expect.that(warehouse.steelKg > 5000.0);
  Expect.that(warehouse.selfHouseEur > 100000.0);
  near(warehouse.footprintM2, 500.0, 1.0);

  // Combined totals equal exact sum of the three buildings without duplicating housing cost lines.
  final h1Plan = doc.plans.get("house-1") ?? throw Exception("Missing house-1 plan");
  final h2Plan = doc.plans.get("house-2") ?? throw Exception("Missing house-2 plan");
  final h1Measures = HousingTakeoff.read(h1Plan).unwrap();
  final h2Measures = HousingTakeoff.read(h2Plan).unwrap();
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final h1Cost = HousingCost(h1Measures, prices);
  final h2Cost = HousingCost(h2Measures, prices);
  near(budget.totalSelfEur, h1Cost.get("self_house") + h2Cost.get("self_house") + warehouse.selfHouseEur);
  near(budget.totalHiredEur, h1Cost.get("hired_house") + h2Cost.get("hired_house") + warehouse.hiredHouseEur);
  near(budget.totalSteelKg, h1Measures.get("steel_kg") + h2Measures.get("steel_kg") + warehouse.steelKg, 0.1);

  // Unified QuantityAccount verifies cleanly with per-building prefixes and zero duplicate paths.
  Expect.that(budget.account.verifyComplete().isOk());
  Expect.that(budget.account.byPath("building/house-1/cost/PT04") != null);
  Expect.that(budget.account.byPath("building/house-2/cost/PT04") != null);
  Expect.that(budget.account.byPath("site/earthworks/excavation") != null);
  Expect.that(budget.account.items.exists(i -> i.path.startsWith("building/warehouse-1/steel/")));
  Expect.that(budget.account.items.exists(i -> i.path.startsWith("building/warehouse-1/foundations/")));
  Expect.that(budget.account.items.exists(i -> i.path.startsWith("building/warehouse-1/roof/")));
  Expect.that(budget.account.items.exists(i -> i.path.startsWith("building/warehouse-1/lining/")));
  Expect.that(budget.account.items.exists(i -> i.path.startsWith("building/warehouse-1/openings/")));
  // Net steel kg in the unified account equals both houses * (net steel + 5% PT04 loss allowance),
  // while warehouse steel is reconciled cleanly on Ordered basis without double-counting.
  near(budget.account.total("kg", QuantityBasis.Net),
    (h1Measures.get("steel_kg") + h2Measures.get("steel_kg")) * 1.05, 0.05);
  Expect.that(budget.account.total("kg", QuantityBasis.Ordered) > warehouse.steelKg);

  // Hired option switches both houses cleanly without mixing self and hired lines.
  final hired = SiteBudget.compute(doc, {option: "hired", revision: "S-test"}).unwrap();
  Expect.that(hired.account.verifyComplete().isOk());
  Expect.that(SiteBudget.compute(doc, {option: "both"}).isErr());

  // Summary and CSV outputs contain all buildings, earthworks, and totals.
  final summary = budget.summary();
  Expect.that(summary.contains("Mixed Residential & Warehouse Plot"));
  Expect.that(summary.contains("house-1") && summary.contains("house-2") && summary.contains("warehouse-1"));
  Expect.that(summary.contains("Site earthworks"));

  final csv = budget.csv();
  Expect.that(csv.contains("type,id,label,kind,footprint_m2"));
  Expect.that(csv.contains('building,"house-1",'));
  Expect.that(csv.contains('building,"warehouse-1",'));
  Expect.that(csv.contains('earthworks,"estate-1",'));
  Expect.that(csv.contains('total,"estate-1",'));
}

@:test function sitePackageBuildsAndWritesAllRequiredFiles():Void {
  final doc = SiteDocument.loadText(estateSource, estateLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final pack = SitePackage.build(doc, "self", "S-unit").unwrap();

  Expect.equal(pack.revision, "S-unit");
  Expect.equal(pack.totalProblems(), 0);
  Expect.equal(pack.buildingChecks.length, 3);
  Expect.equal(pack.buildingChecks.count(b -> b.applicable), 2);
  Expect.equal(pack.buildingChecks.count(b -> !b.applicable), 1);

  for (name in ["index.md", "site-check.txt", "site-budget.csv", "site-accounting.csv", "earthworks.csv"]) {
    final file = pack.file(name) ?? throw Exception('Missing package file $name');
    Expect.that(file.text.trim() != "", name);
  }
  final checkText = pack.file("site-check.txt")?.text ?? "";
  Expect.that(checkText.contains("No problems found."));
  Expect.that(checkText.contains("house-1") && checkText.contains("warehouse-1"));
  final ewCsv = pack.file("earthworks.csv")?.text ?? "";
  Expect.that(ewCsv.contains("total_excavation,") && ewCsv.contains("net_balance,"));
  Expect.that(ewCsv.contains("platform_pad-h1,") && ewCsv.contains("platform_pad-wh,"));

  // End-to-end disk write via SitePackage.write on the example file.
  WasmTestFs.ensure();
  final outDir = Path.of("build/site-package-test");
  final message = SitePackage.write("../examples/plot-two-houses-warehouse.hxon", outDir.toString()).unwrap();
  Expect.that(message.contains("3 buildings, 5 files"));
  Expect.that(message.contains("0 problems"));
  for (name in ["index.md", "site-check.txt", "site-budget.csv", "site-accounting.csv", "earthworks.csv"]) {
    final content = Files.readText(outDir.join(name)).unwrap();
    Expect.that(content.trim() != "", name);
  }
}

@:test function siteBudgetRollsUpGeneralBuildingWallLiningsWithoutDoubleCounting():Void {
  final linedOffice =
    '
Building "Site Office" #off-1 {
  exterior = "wa1"
  material "Insulated wall" #m1 { color = "#D8D6CF" density = 650 }
  material "Gypsum board" #m2 { color = "#F4F4F0" density = 800 }
  assembly "Outer wall" #wa1 {
    layer "Panel" #l1 { thickness = 180mm material = "m1" }
  }
  assembly "Plasterboard lining" #wf1 {
    layer "Gypsum board" #wl1 { thickness = 13mm material = "m2" }
  }
  level "Ground" #lv1 {
    elevation = 0mm
    height = 2800mm
    slab = 150mm
    space "Office" #sp1 {
      use = "office"
      width = 6000mm
      depth = 4000mm
      wallFinish = "wf1"
    }
  }
  wall "South" #w1 { owner = "sp1" face = "south" assembly = "wa1" }
  wall "North" #w2 { owner = "sp1" face = "north" assembly = "wa1" }
  wall "West" #w3 { owner = "sp1" face = "west" assembly = "wa1" }
  wall "East" #w4 { owner = "sp1" face = "east" assembly = "wa1" }
}
';
  final siteText =
    '
Site "Office Plot" #office-plot {
  terrain #t1 {
    surveyPoint #p0 { easting = 0m northing = 0m elevation = 0mm }
    surveyPoint #p1 { easting = 30m northing = 0m elevation = 0mm }
    surveyPoint #p2 { easting = 30m northing = 20m elevation = 0mm }
    surveyPoint #p3 { easting = 0m northing = 20m elevation = 0mm }
  }
  building "Site Office" #office-1 {
    source = "office.hxon"
    x = 5m
    y = 5m
  }
}
';
  final doc = SiteDocument.loadText(siteText, path -> path == "office.hxon" ? Ok(linedOffice) : Err(path),
    domains: AecBuildingDefaults.domains()).unwrap();
  final budget = SiteBudget.compute(doc, {option: "self", revision: "S-off"}).unwrap();
  Expect.equal(budget.generalCount, 1);
  Expect.equal(budget.housingCount, 0);
  final entry = budget.buildings[0];
  Expect.that(entry.wallLining != null);
  Expect.that(entry.buildingBudget != null);
  Expect.that(entry.wallLiningIncVatEur > 0.0);
  Expect.that(entry.selfHouseEur > entry.wallLiningIncVatEur);
  near(budget.totalSelfEur, entry.selfHouseEur);
  Expect.that(budget.account.verifyComplete().isOk());
  Expect.that(budget.account.items.exists(i -> i.path.startsWith("building/office-1/lining/")));
}
