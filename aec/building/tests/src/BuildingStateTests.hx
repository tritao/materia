import materia.building.BuildingCostState;
import materia.building.BuildingState;
import materia.building.BuildingWarnings;
import materia.building.delivery.AecBuildingDefaults;
import materia.building.delivery.BuildingPackage;
import materia.building.delivery.BuildingPackage.BuildingPackageOptions;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;

function loadT2InMemory():materia.arch.Plan {
  final kitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
  final t2PlanSource = Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon");
  final t2Source = Embed.text("../../../framing/examples/housing-t2.hxon");
  return FramingPipeline.loadWithImports(t2Source, path -> switch path {
    case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
    case "kits/casa-patio-t2-plan.hxon": Ok(t2PlanSource);
    default: Err('Unexpected import $path');
  }, extensions: MepAuthoring.extensions()).unwrap();
}

@:test function headlessAecDeliveryStateRunsOnHostAndWasm():Void {
  final plan = loadT2InMemory();
  final state = BuildingState(AecBuildingDefaults.domains());
  Expect.that(!state.hasBuildingReport && !state.hasSiteReport);
  Expect.equal(state.revision, 0);

  state.refreshPlan(plan);
  Expect.that(state.hasBuildingReport);
  Expect.that(!state.hasSiteReport);
  Expect.equal(state.problemCount, 0);
  Expect.equal(state.clashCount, 0);
  Expect.equal(state.steelErrorCount, 0);
  Expect.equal(state.rulesFailed, 0);
  Expect.that(state.rulesPassed > 0);
  Expect.that(state.buildingBudget != null);
  Expect.that((state.teamHouseCost ?? 0.0) > 0.0);
  Expect.that((state.hiredHouseCost ?? 0.0) >= (state.teamHouseCost ?? 0.0));
  Expect.equal(state.unresolvedCount, 0);
  Expect.that(state.accountedCount > 0);
  Expect.that(state.headline() != "");
  Expect.equal(state.revision, 1);

  final lockText = state.captureKitLockfile(plan).unwrap();
  Expect.that(lockText != "");
  Expect.that(state.kitLockClean);
  final verified = state.verifyKitLockfile(plan, lockText).unwrap();
  Expect.that(verified.clean);

  // Site detection works for both canonical `Site` and lowercase `site` headers.
  Expect.that(BuildingState.isSiteSource(Embed.text("../../examples/plot-two-houses-warehouse.hxon")));
  Expect.that(BuildingState.isSiteSource('site "Mini" #s1 { }\n'));
  Expect.that(!BuildingState.isSiteSource('building "House" #h1 { }\n'));
  Expect.that(BuildingState.siblingLockfilePath("dir/house.hxon").endsWith("materia.lock.hxon"));

  // Multi-building site refresh in memory.
  final kitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
  final t2PlanSource = Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon");
  final t2Source = Embed.text("../../../framing/examples/housing-t2.hxon");
  final siteCheck = state.refreshSiteText(Embed.text("../../examples/plot-two-houses-warehouse.hxon"),
    path -> switch path {
      case "../../framing/examples/housing-t1.hxon" | "housing-t1.hxon":
        Ok(Embed.text("../../../framing/examples/housing-t1.hxon"));
      case "../../framing/examples/housing-t2.hxon" | "housing-t2.hxon": Ok(t2Source);
      case "../../framing/examples/kits/casa-patio-t2-plan.hxon" | "kits/casa-patio-t2-plan.hxon":
        Ok(t2PlanSource);
      case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
      case "warehouse-500.hxon": Ok(Embed.text("../../examples/warehouse-500.hxon"));
      default: Err('Unexpected site import $path');
    }).unwrap();
  Expect.that(state.hasSiteReport);
  Expect.equal(siteCheck.buildingCount, 3);
  Expect.equal(state.problemCount, 0);
  Expect.that(state.siteBudget != null);
  Expect.that(state.headline().contains("3 buildings"));
}

@:test function headlessBuildingWarningsAndHousingCostStateWorkOnHostAndWasm():Void {
  final plan = loadT2InMemory();

  // BuildingWarnings pure helpers.
  Expect.equal(BuildingWarnings.auditCodeWords("LIP_NOTCH"), "Lip notch");
  Expect.equal(BuildingWarnings.drainageSummary("trapped"), "Trapped runoff");
  Expect.equal(BuildingWarnings.drainageSummary("unknown_code"), "Check drainage");
  final warnings = BuildingWarnings.all(plan, AecBuildingDefaults.domains());
  Expect.equal(BuildingWarnings.count(plan, AecBuildingDefaults.domains()), warnings.length);

  // BuildingCostState pure comparison & CSV export.
  final costs = BuildingCostState(AecBuildingDefaults.domains());
  costs.refresh(plan);
  Expect.that(costs.current == null, "Inactive cost state stays idle");

  costs.active = true;
  costs.refresh(plan);
  final current = costs.current;
  final baseline = costs.baseline;
  Expect.that(current != null && baseline != null);
  Expect.that((current?.get("self_house") ?? 0.0) > 0.0);

  costs.pinCurrentAsBaseline();
  Expect.equal(costs.baselineName, "Session baseline");
  Expect.that(costs.message.contains("pinned"));

  // Save template and CSVs in temp directory (works on host and in-memory Wasm FS).
  final dir = TempDir.create("cost-state-").unwrap();
  defer dir.dispose();
  final tsvPath = dir.path.join("rates.tsv").toString();
  Expect.that(BuildingCostState.saveTemplate(tsvPath).isOk());
  Expect.that(BuildingCostState.saveTemplate(dir.path.join("bad.txt").toString()).isErr());
  costs.loadPricesSource(Files.readText(tsvPath).unwrap(), "rates.tsv");
  Expect.equal(costs.priceName, "rates.tsv");
  Expect.that(costs.message.contains("imported prices"));

  if (current != null && baseline != null) {
    final csvPath = dir.path.join("costs.csv").toString();
    Expect.that(BuildingCostState.saveCsv(current, baseline, false, csvPath).isOk());
    Expect.that(Files.readText(csvPath).unwrap().contains("self_house"));
    final panelsPath = dir.path.join("panels.csv").toString();
    Expect.that(BuildingCostState.saveCsv(current, baseline, true, panelsPath).isOk());
    Expect.that(Files.readText(panelsPath).unwrap() != "");
  }

  // BuildingPackage builds DXF, SVG, and pure-data IFC4 model, and writes full PDF/A-2b + IFC4 package on host & Wasm.
  final pkg = BuildingPackage.build(plan, BuildingPackageOptions(revision: "R-HEADLESS")).unwrap();
  final svgFiles = [for (f in pkg.files) if (f.name.endsWith(".svg")) f];
  final sheetDxfFiles = [for (f in pkg.files) if (f.name.startsWith("sheets/") && f.name.endsWith(".dxf")) f];
  final millworkDxfFiles = [for (f in pkg.files) if (f.name.startsWith("millwork/") && f.name.endsWith(".dxf")) f];
  Expect.equal(svgFiles.length, pkg.sheets.length);
  Expect.equal(sheetDxfFiles.length, pkg.sheets.length);
  Expect.equal(millworkDxfFiles.length, pkg.millwork.sheetCount());
  final ifcFile = pkg.file(BuildingPackage.ifcFileName);
  Expect.that(ifcFile != null && ifcFile.text.contains("ISO-10303-21;") && ifcFile.text.contains("IFC4"));
  Expect.that(pkg.budget.grandTotalIncVat > 0.0);

  final pkgDir = dir.path.join("pkg").toString();
  final written = BuildingPackage.savePackage(pkg, pkgDir, true).unwrap();
  Expect.that(written.exists(p -> p.endsWith("drawings.pdf")));
  Expect.equal(written.count(p -> p.endsWith(".pdf")), pkg.sheets.length + 1);
  final pdfBytes = Files.read(dir.path.join("pkg/drawings.pdf")).unwrap();
  Expect.that(pdfBytes.length > 1024 && pdfBytes.getString(0, 8) == "%PDF-1.7");
  Expect.that(written.exists(p -> p.endsWith("model.ifc")));
  Expect.that(written.exists(p -> p.endsWith("assembly-manual.html")));
  Expect.that(written.exists(p -> p.endsWith("rules-pt.csv")));
  Expect.that(written.exists(p -> p.endsWith("budget.md")));
  Expect.that(written.exists(p -> p.endsWith("index.md")));
  Expect.that(written.exists(p -> p.endsWith(".svg")));
  Expect.that(written.exists(p -> p.endsWith(".dxf")));
}
