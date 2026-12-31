import materia.arch.Plan;
import materia.building.delivery.AecBuildingDefaults;
import materia.building.BuildingBudget;
import materia.building.BuildingBudget.BudgetCategory;
import materia.building.BuildingBudget.BuildingBudgetConfig;
import materia.building.SiteBudget;
import materia.building.SiteBudget.BuildingBudgetKind;
import materia.building.SiteCheck;
import materia.building.SiteDocument;
import materia.building.delivery.SitePackage;
import materia.framing.ConnectionAudit;
import materia.framing.ManufacturingAudit;
import materia.framing.ResolvedFraming;
import std.document.DocumentVariant;
import std.test.Expect;
import std.time.DateTime;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyCatalog;

final warehouseSource = Embed.text("../../examples/warehouse-500.hxon");
final plotSource = Embed.text("../../examples/plot-two-houses-warehouse.hxon");
final kitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
final t2PlanSource = Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon");
final t1Source = Embed.text("../../../framing/examples/housing-t1.hxon");
final houseSource = Embed.text("../../../framing/examples/housing-t2.hxon");
final zRoofShared = Embed.text("../../../framing/examples/housing-z-roof.hxon");
final zRoofSource = Embed.text("../../../framing/examples/housing-t2-z-roof.hxon");

function plotLoader(path:String):Result<String, String> return switch path {
  case "../../framing/examples/housing-t1.hxon" | "housing-t1.hxon": Ok(t1Source);
  case "../../framing/examples/housing-t2.hxon" | "housing-t2.hxon": Ok(houseSource);
  case "../../framing/examples/kits/casa-patio-t2-plan.hxon" | "kits/casa-patio-t2-plan.hxon": Ok(t2PlanSource);
  case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
  case "housing-z-roof.hxon": Ok(zRoofShared);
  case "housing-t2-z-roof.hxon": Ok(zRoofSource);
  case "warehouse-500.hxon": Ok(warehouseSource);
  default: Err('Unexpected building source $path');
};

function loadGenericCatalog():SupplyCatalog {
  final main = Embed.text("../../../../core/supply/examples/supplies.hxon");
  return SupplyCatalog.load(main, path -> switch path {
    case "suppliers.hxon": Ok(Embed.text("../../../../core/supply/examples/suppliers.hxon"));
    case "materials.hxon": Ok(Embed.text("../../../../core/supply/examples/materials.hxon"));
    default: Err('Missing $path');
  }).unwrap();
}

function near(actual:Float, expected:Float, tol:Float = 1e-2):Void
  Expect.that((actual - expected).abs() <= tol, '$actual, expected $expected');

@:test function warehouse500LoadsFramesAuditsAndBudgetsCleanly():Void {
  final plan = Plan.load(warehouseSource).unwrap();
  final b = plan.building;

  // 500 m² single-storey footprint: 460 m² open hall + 40 m² office/WC utility core.
  Expect.equal(b.storeys.length, 1);
  near(b.areaM2(), 500.0, 0.1);
  Expect.that(b.raft != null);
  Expect.equal(b.roofs.length, 1);
  Expect.that(b.wallFinishes.exists("ws2"));
  Expect.that(b.wallFinishes.exists("ws3"));

  // Check openings: 2 large 4000x4200 industrial doors + personnel door + interior doors + windows.
  var industrialDoors = 0;
  var personnelDoors = 0;
  var windows = 0;
  for (wall in b.storeys[0].walls) {
    for (o in wall.openings) {
      if (o.kind == "door") {
        if (o.width == 4000 && o.height == 4200) industrialDoors++;
        else if (wall.neighbor == "" && o.width == 1000 && o.height == 2100) personnelDoors++;
      } else if (o.kind == "window") {
        windows++;
      }
    }
  }
  Expect.equal(industrialDoors, 2);
  Expect.equal(personnelDoors, 1);
  Expect.that(windows >= 8);

  // Check electrical & WC services.
  Expect.that(plan.binding.value.circuit.length >= 5);
  Expect.that(plan.binding.value.servicePoint.exists(p -> p.device == "board"));
  Expect.that(plan.binding.value.serviceRun.exists(r -> r.system == "electrical"));
  Expect.that(plan.binding.value.serviceRun.exists(r -> r.system == "cold"));
  Expect.that(plan.binding.value.serviceRun.exists(r -> r.system == "waste"));

  // Structural framing & ConnectionAudit must resolve with zero errors and real steel tonnage.
  final frame = ResolvedFraming(b);
  final connAudit = ConnectionAudit(frame);
  Expect.equal(connAudit.errors, 0);
  final mfg = ManufacturingAudit.resolve(frame);
  Expect.that(mfg.members > 500);
  Expect.that(mfg.totalKg() > 5000.0);

  // Generalized BuildingBudget covers all 6 categories with zero Unresolved items.
  final budget = BuildingBudget.compute(plan, revision: "W500-R1", domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(budget.account.verifyComplete().isOk());
  Expect.equal(budget.account.unresolved().length, 0);

  near(budget.totalSteelKg, mfg.totalKg(), 0.05);
  Expect.that(budget.totalConcreteM3 > 140.0);
  Expect.that(budget.totalFloorFinishM2 > 450.0);
  Expect.that(budget.totalRoofAreaM2 > 500.0);
  Expect.that(budget.totalWallCladdingM2 > 400.0);
  Expect.that(budget.totalWallLiningM2 > 75.0);
  Expect.that(budget.totalOpenings >= 13);

  for (cat in [
    BudgetCategory.StructuralSteel,
    BudgetCategory.FoundationsAndSlabs,
    BudgetCategory.FloorFinishes,
    BudgetCategory.RoofAndCladding,
    BudgetCategory.WallLinings,
    BudgetCategory.Openings
  ]) {
    final row = budget.category(cat) ?? throw Exception('Missing budget category ${cat.rawValue}');
    Expect.that(row.materialsIncVat > 0.0, 'Expected materials > 0 for ${cat.rawValue}');
    Expect.that(row.labourIncVat > 0.0, 'Expected labour > 0 for ${cat.rawValue}');
    Expect.that(row.totalIncVat > 0.0, 'Expected total > 0 for ${cat.rawValue}');
  }

  Expect.that(budget.totalMaterialsIncVat > 0.0);
  Expect.that(budget.totalLabourIncVat > 0.0);
  near(budget.grandTotalIncVat, budget.totalMaterialsIncVat + budget.totalLabourIncVat, 0.05);
  Expect.that(budget.grandTotalIncVat > 100000.0);

  // CSV and Markdown summaries include every category and grand total.
  final csv = budget.csv();
  Expect.that(csv.contains("row_type,category,id,label,unit"));
  Expect.that(csv.contains("structural_steel"));
  Expect.that(csv.contains("foundations_slabs"));
  Expect.that(csv.contains("wall_linings"));
  Expect.that(csv.contains("grand_total,"));
  final md = budget.summary();
  Expect.that(md.contains("Building budget · Warehouse 500"));
  Expect.that(md.contains("Structural steel framing"));
  Expect.that(md.contains("0 unresolved"));
}

@:test function buildingBudgetHandlesHousesZPurlinsCatalogAndRejectsDoubleWaste():Void {
  final housePlan = Plan.loadWithImports(houseSource, plotLoader).unwrap();
  final catalog = loadGenericCatalog();
  final date = DateTime.parseIso("2026-12-20").unwrap();

  // Works on standard Pataias house with generic catalog offers.
  final houseBudget = BuildingBudget.compute(housePlan, null, catalog, date, "H-R1",
    AecBuildingDefaults.domains()).unwrap();
  Expect.that(houseBudget.account.verifyComplete().isOk());
  Expect.that(houseBudget.shopSteelKg > 2000.0);
  Expect.that(houseBudget.totalConcreteM3 > 15.0);
  Expect.that(houseBudget.totalRoofAreaM2 > 90.0);
  Expect.that(houseBudget.totalOpenings > 10);
  Expect.that(houseBudget.grandTotalIncVat > 40000.0);

  // Works on Z-purlin roof variant and captures bought-in roof steel kg alongside shop steel.
  final zVariant = DocumentVariant.load("housing-t2-z-roof.hxon", plotLoader).unwrap();
  final zPlan = Plan.load(zVariant?.source ?? zRoofSource).unwrap();
  final zBudget = BuildingBudget.compute(zPlan, revision: "HZ-R1", domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(zBudget.account.verifyComplete().isOk());
  Expect.that(zBudget.shopSteelKg > 1500.0);
  Expect.that(zBudget.roofSteelKg > 200.0);
  near(zBudget.totalSteelKg, zBudget.shopSteelKg + zBudget.roofSteelKg, 0.05);

  // Double-counting waste on top of Ordered steel quantities is rejected by QuantityAccount.verify().
  final badCfg = BuildingBudgetConfig(null, null, 5.0, "BAD");
  final doubleWaste = BuildingBudget.compute(housePlan, badCfg, domains: AecBuildingDefaults.domains());
  Expect.that(doubleWaste.isErr());
}

@:test function plotTwoHousesWarehousePassesTruckAccessAndRollsUpAllBuildings():Void {
  final doc = SiteDocument.loadText(plotSource, plotLoader, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(doc.accessRoutes.length, 1);
  near(doc.accessRoutes[0].widthMm, 4000.0);
  near(doc.accessRoutes[0].turningRadiusMm, 9000.0);

  final check = SiteCheck.forDocument(doc);
  Expect.equal(check.problems.length, 0);
  Expect.equal(check.accessChecks.length, 1);
  final acc = check.accessChecks[0];
  Expect.that(acc.compliant(), acc.issues.join("; "));
  Expect.that(acc.insideParcel);
  Expect.that(acc.apronInsideParcel);
  Expect.that(acc.apronClear);
  Expect.equal(acc.servedDoorCount, 2);
  Expect.that(acc.minBuildingClearanceMm >= 2000.0);
  Expect.that(check.report().contains("Access: 1 of 1 truck corridors clear"));
  Expect.that(check.report().contains("No problems found."));

  // SiteBudget rolls up all 3 buildings with real warehouse steel, concrete, and EUR totals.
  final siteBudget = SiteBudget.compute(doc, {option: "self", revision: "S-w5"}).unwrap();
  Expect.that(siteBudget.account.verifyComplete().isOk());
  final wh = siteBudget.buildings.find(b -> b.id == "warehouse-1") ?? throw Exception("Missing warehouse-1");
  Expect.equal(wh.kind, BuildingBudgetKind.General);
  Expect.that(wh.buildingBudget != null);
  Expect.that(wh.selfHouseEur > 100000.0);
  Expect.that(wh.steelKg > 5000.0);
  Expect.that(wh.concreteM3 > 140.0);
  Expect.that(wh.wallLiningIncVatEur > 2000.0);
  Expect.that(siteBudget.account.total("kg", QuantityBasis.Ordered) > 5000.0);

  // SitePackage stays completely clean (0 problems across site + houses + truck access).
  final pack = SitePackage.build(doc, "self", "S-w5").unwrap();
  Expect.equal(pack.totalProblems(), 0);
  final checkFile = pack.file("site-check.txt")?.text ?? "";
  Expect.that(checkFile.contains("Access: 1 of 1 truck corridors clear"));
}

@:test function siteCheckRejectsBlockedNarrowedAndOutsideTruckAccessAndSupportsInlinePath():Void {
  // 1. Shift truck drive west so it collides with house-1 footprint.
  final blocked = plotSource.replace("x = 19400mm y = 49500mm", "x = 14000mm y = 49500mm")
    .replace("x = 19400mm y = 32000mm", "x = 14000mm y = 32000mm");
  Expect.that(blocked != plotSource);
  final blockedDoc = SiteDocument.loadText(blocked, plotLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final blockedCheck = SiteCheck.forDocument(blockedDoc);
  Expect.that(!blockedCheck.accessChecks[0].compliant());
  Expect.that(blockedCheck.problems.exists(p -> p.contains("blocked by") && p.contains("house-1")));

  // 2. Narrow truck corridor below statutory 3.5 m minimum.
  final narrow = plotSource.replace("width = 4000mm", "width = 2800mm");
  final narrowDoc = SiteDocument.loadText(narrow, plotLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final narrowCheck = SiteCheck.forDocument(narrowDoc);
  Expect.that(!narrowCheck.accessChecks[0].compliant());
  Expect.that(narrowCheck.problems.exists(p -> p.contains("below minimum clear width")));

  // 3. Route extending outside the parcel boundary.
  final outside = plotSource.replace("x = 19400mm y = 49500mm", "x = 19400mm y = 52000mm");
  final outsideDoc = SiteDocument.loadText(outside, plotLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final outsideCheck = SiteCheck.forDocument(outsideDoc);
  Expect.that(!outsideCheck.accessChecks[0].compliant());
  Expect.that(outsideCheck.problems.exists(p -> p.contains("outside property parcel boundary")));

  // 4. Turning apron pushed into warehouse west facade.
  final badApron = plotSource.replace("x = 26000mm y = 18000mm", "x = 34000mm y = 18000mm");
  final badApronDoc = SiteDocument.loadText(badApron, plotLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final badApronCheck = SiteCheck.forDocument(badApronDoc);
  Expect.that(!badApronCheck.accessChecks[0].compliant());
  Expect.that(badApronCheck.problems.exists(p -> p.contains("turning apron") && p.contains("warehouse-1")));

  // 5. Inline `path` attribute syntax works equivalently to child `point` blocks.
  final inlinePath = plotSource.replace('    point "North Street Gate" #ap0 { x = 19400mm y = 49500mm }\n'
    + '    point "Between Front Houses" #ap1 { x = 19400mm y = 32000mm }\n'
    + '    point "South Yard Bend" #ap2 { x = 19400mm y = 18000mm }\n'
    + '    point "Warehouse Loading Apron" #ap3 { x = 26000mm y = 18000mm }',
    '    path = "19.4,49.5; 19.4,32; 19.4,18; 26,18"');
  Expect.that(inlinePath != plotSource);
  final inlineDoc = SiteDocument.loadText(inlinePath, plotLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final inlineCheck = SiteCheck.forDocument(inlineDoc);
  Expect.equal(inlineCheck.problems.length, 0);
  Expect.that(inlineCheck.accessChecks[0].compliant());
}
