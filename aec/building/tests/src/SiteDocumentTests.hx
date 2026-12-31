import materia.building.SiteCheck;
import materia.building.SiteDocument;
import materia.building.delivery.AecBuildingDefaults;
import std.schema.Schema;
import std.test.Expect;

final estateSource = Embed.text("../../examples/plot-two-houses-warehouse.hxon");
final kitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
final t2PlanSource = Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon");
final t1Source = Embed.text("../../../framing/examples/housing-t1.hxon");
final t2Source = Embed.text("../../../framing/examples/housing-t2.hxon");
final zRoofShared = Embed.text("../../../framing/examples/housing-z-roof.hxon");
final zRoofSource = Embed.text("../../../framing/examples/housing-t2-z-roof.hxon");
final warehouseSource = Embed.text("../../examples/warehouse-500.hxon");

function exampleLoader(path:String):Result<String, String> return switch path {
  case "../../framing/examples/housing-t1.hxon" | "housing-t1.hxon": Ok(t1Source);
  case "../../framing/examples/housing-t2.hxon" | "housing-t2.hxon": Ok(t2Source);
  case "../../framing/examples/kits/casa-patio-t2-plan.hxon" | "kits/casa-patio-t2-plan.hxon": Ok(t2PlanSource);
  case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
  case "housing-z-roof.hxon": Ok(zRoofShared);
  case "housing-t2-z-roof.hxon": Ok(zRoofSource);
  case "warehouse-500.hxon": Ok(warehouseSource);
  default: Err('Unexpected building source $path');
};

function near(actual:Float, expected:Float, tol:Float = 1e-3):Void
  Expect.that((actual - expected).abs() < tol, '$actual, not $expected');

@:test function multiBuildingPlotLoadsAndPassesSiteCheck():Void {
  final doc = SiteDocument.loadText(estateSource, exampleLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final site = doc.site;

  Expect.equal(site.id, "estate-1");
  Expect.equal(site.label, "Mixed Residential & Warehouse Plot");
  Expect.equal(site.buildings.length, 3);
  Expect.equal(site.benchmarks.length, 2);
  Expect.equal(site.platforms.length, 3);
  Expect.that(doc.plans.exists("house-1"));
  Expect.that(doc.plans.exists("house-2"));
  Expect.that(doc.plans.exists("warehouse-1"));

  near(site.plotAreaM2() ?? 0.0, 3500.0);
  near(site.buildableAreaM2() ?? 0.0, 2379.0);
  Expect.that(site.allSetbacksCompliant());
  Expect.that(!site.hasBuildingConflicts());

  final work = site.earthworks ?? throw Exception("Expected unified earthworks");
  final stages = work.stages ?? throw Exception("Expected earthwork stages");
  Expect.that(stages.excavationM3 > 0);
  Expect.that(stages.foundationM3 > 0);
  Expect.that(work.channelM3 > 0);

  final check = SiteCheck.read(site);
  Expect.that(check.problems.length == 0, check.report());
  Expect.equal(check.buildingCount, 3);
  Expect.that(check.totalFootprintM2 > 650.0);
  Expect.that(check.totalFloorAreaM2 > 650.0);
  Expect.that((check.coveragePercent ?? 0.0) > 15.0 && (check.coveragePercent ?? 0.0) < 25.0);
  Expect.that((check.floorAreaRatio ?? 0.0) > 0.15 && (check.floorAreaRatio ?? 0.0) < 0.25);
  near(check.excavationM3, stages.excavationM3);
  near(check.fillM3, stages.placedM3());
  near(check.netBalanceM3, work.balanceM3());

  final report = check.report();
  Expect.that(report.contains("Site: Mixed Residential & Warehouse Plot (#estate-1)"));
  Expect.that(report.contains("Buildings: 3 placed"));
  Expect.that(report.contains("Setbacks: 3 of 3 compliant"));
  Expect.that(report.contains("Conflicts: none"));
  Expect.that(report.contains("Earthworks: excavation"));
  Expect.that(report.contains("No problems found."));
}

@:test function siteCheckDetectsSetbackViolation():Void {
  // Move house-1 west to x = 2m, violating the 4m west setback.
  final violated = estateSource.replace("x = 6m\n    y = 34m", "x = 2m\n    y = 34m");
  Expect.that(violated != estateSource);
  final doc = SiteDocument.loadText(violated, exampleLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final check = SiteCheck.read(doc.site);

  Expect.that(!doc.site.allSetbacksCompliant());
  Expect.that(check.problems.length >= 1);
  Expect.that(check.problems.exists(p -> p.contains("house-1") && p.contains("setback")));
  Expect.that(check.report().contains("PROBLEM:"));
}

@:test function siteCheckDetectsBuildingOverlap():Void {
  // Move house-2 on top of house-1 so both footprints and foundations overlap.
  final overlapped = estateSource.replace("x = 22m\n    y = 34m", "x = 10m\n    y = 34m");
  Expect.that(overlapped != estateSource);
  final doc = SiteDocument.loadText(overlapped, exampleLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final check = SiteCheck.read(doc.site);

  Expect.that(doc.site.hasBuildingConflicts());
  Expect.that(check.problems.exists(p -> p.contains("house-1") && p.contains("house-2") && p.contains("overlap")));
  Expect.that(check.report().contains("PROBLEM:"));
}

@:test function siteDocumentMergesOverlappingExcavationsWithoutDoubleCounting():Void {
  final baseSite =
    '
Site "Excavation Merge" #merge-1 {
  excavationClearance = 1000mm
  terrain "Flat" #flat-t {
    surveyPoint "SW" #p0 { easting = 0m northing = 0m elevation = 1000mm }
    surveyPoint "SE" #p1 { easting = 40m northing = 0m elevation = 1000mm }
    surveyPoint "NE" #p2 { easting = 40m northing = 30m elevation = 1000mm }
    surveyPoint "NW" #p3 { easting = 0m northing = 30m elevation = 1000mm }
  }
  building "House A" #h1 {
    source = "../../framing/examples/housing-t2.hxon"
    x = 5m
    y = 8m
    elevation = 1000mm
  }
';
  final one = SiteDocument.loadText(baseSite + "}\n", exampleLoader, domains: AecBuildingDefaults.domains()).unwrap();
  final two = SiteDocument.loadText(baseSite
    + '
  building "House B" #h2 {
    source = "../../framing/examples/housing-t2.hxon"
    x = 17m
    y = 8m
    elevation = 1000mm
  }
}
',
    exampleLoader, domains: AecBuildingDefaults.domains()).unwrap();

  final c1 = SiteCheck.read(one.site);
  final c2 = SiteCheck.read(two.site);
  // Two identical houses placed 1.2m clear apart with 1.0m excavation clearance overlap their pits,
  // so merged excavation must be strictly less than twice a single house's excavation.
  Expect.that(c1.excavationM3 > 0);
  Expect.that(c2.excavationM3 > c1.excavationM3);
  Expect.that(c2.excavationM3 < 2.0 * c1.excavationM3 - 1.0);
}

@:test function siteDocumentSupportsTitleFieldAndErrorsCleanlyOnMissingBuilding():Void {
  final missing =
    '
Site #missing-1 {
  title = "Missing Source Site"
  terrain #t1 {
    surveyPoint #p0 { easting = 0m northing = 0m elevation = 0mm }
    surveyPoint #p1 { easting = 20m northing = 0m elevation = 0mm }
    surveyPoint #p2 { easting = 20m northing = 20m elevation = 0mm }
    surveyPoint #p3 { easting = 0m northing = 20m elevation = 0mm }
  }
  building #b1 {
    source = "does-not-exist.hxon"
    x = 2m
    y = 2m
  }
}
';
  final result = SiteDocument.loadText(missing, exampleLoader, domains: AecBuildingDefaults.domains());
  Expect.that(result.isErr());
}

@:test function siteDocumentResolvesBuildingVariantsAndDetectsDrainageIssues():Void {
  final variantSite =
    '
Site #variant-drain {
  title = "Variant and Drainage Check"
  excavationClearance = 400mm
  terrain #t1 {
    surveyPoint "SW" #p0 { easting = 0m northing = 0m elevation = 0mm }
    surveyPoint "SE" #p1 { easting = 40m northing = 0m elevation = 2000mm }
    surveyPoint "NE" #p2 { easting = 40m northing = 20m elevation = 2000mm }
    surveyPoint "NW" #p3 { easting = 0m northing = 20m elevation = 0mm }
    surveyPoint "Mid West" #p4 { easting = 0m northing = 10m elevation = 0mm }
    surveyPoint "Mid East" #p5 { easting = 40m northing = 10m elevation = 2000mm }
    outlet "Mid West Outfall" { point = "p4" }
    channel "Cross Swale" #ch1 {
      points = ["p5", "p4"]
      width = 500mm
      depth = 300mm
    }
  }
  building "Z-Roof House" #h-var {
    source = "housing-t2-z-roof.hxon"
    x = 12m
    y = 6m
    elevation = 1000mm
  }
}
';
  final doc = SiteDocument.loadText(variantSite, exampleLoader, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(doc.site.label, "Variant and Drainage Check");
  Expect.equal(doc.site.buildings.length, 1);

  final check = SiteCheck.read(doc.site);
  Expect.that(check.problems.exists(p -> p.contains("Drainage (channelBuilding)")));
  Expect.that(check.problems.exists(p -> p.contains("Drainage (channelFoundation)")));
  Expect.that(check.report().contains("PROBLEM: Drainage"));
}

@:test function siteSchemaHasZeroDriftFromStructs():Void {
  final derived = SiteDocument.schema().unwrap();
  final exported = Schema.exportHxon(derived);
  final checkedIn = Embed.text("../../schemas/site.schema.hxon");
  Expect.equal(exported, checkedIn);
  final reparsed = Schema.parse(checkedIn).unwrap();
  Expect.equal(reparsed.root, "Site");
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
