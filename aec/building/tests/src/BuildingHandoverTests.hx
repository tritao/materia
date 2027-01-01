import materia.building.SiteDocument;
import materia.building.delivery.AecBuildingDefaults;
import materia.building.delivery.BuildingHandover;
import materia.building.delivery.BuildingHandover.HandoverOptions;
import materia.building.delivery.BuildingHandover.SiteHandoverOptions;
import materia.building.delivery.BuildingPackage;
import materia.building.delivery.BuildingPackage.BuildingPackageOptions;
import materia.cabinetry.BuildingMillwork.CncExportOptions;
import materia.cabinetry.BuildingMillwork.CncHoldDownMode;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;

final handoverKitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
final handoverT2PlanSource = Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon");
final handoverT2Source = Embed.text("../../../framing/examples/housing-t2.hxon");
final handoverT1Source = Embed.text("../../../framing/examples/housing-t1.hxon");
final handoverWarehouseSource = Embed.text("../../examples/warehouse-500.hxon");
final handoverEstateSource = Embed.text("../../examples/plot-two-houses-warehouse.hxon");

function loadHandoverT2():materia.arch.Plan {
  return FramingPipeline.loadWithImports(handoverT2Source, path -> switch path {
    case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(handoverKitSource);
    case "kits/casa-patio-t2-plan.hxon": Ok(handoverT2PlanSource);
    default: Err('Unexpected import $path');
  }, extensions: MepAuthoring.extensions()).unwrap();
}

function handoverEstateLoader(path:String):Result<String, String> return switch path {
  case "../../framing/examples/housing-t1.hxon" | "housing-t1.hxon": Ok(handoverT1Source);
  case "../../framing/examples/housing-t2.hxon" | "housing-t2.hxon": Ok(handoverT2Source);
  case "../../framing/examples/kits/casa-patio-t2-plan.hxon" | "kits/casa-patio-t2-plan.hxon":
    Ok(handoverT2PlanSource);
  case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(handoverKitSource);
  case "warehouse-500.hxon": Ok(handoverWarehouseSource);
  default: Err('Unexpected site source $path');
};

@:test function buildingHandoverAssemblesCoreArtifactsAndOptionalCncPrograms():Void {
  final plan = loadHandoverT2();

  // 1. Default assembly (no CNC dialect): drawings.pdf, sheets/*.dxf, model.ifc, budget.csv, millwork CSVs & DXFs.
  final base = BuildingHandover.assemble(plan).unwrap();
  Expect.that(base.revision.startsWith("R-"));
  Expect.that(base.sheetCount() >= 7);
  Expect.equal(base.cncDialect, "");
  Expect.that(base.verify != null && (base.verify?.passed ?? false));
  Expect.that(base.budget.grandTotalIncVat > 10000.0);
  Expect.that(base.millwork.hasMillwork());
  Expect.that((base.ifcText ?? "").contains("ISO-10303-21;") && (base.ifcText ?? "").contains("IFC4"));

  final pdfFile = base.file("drawings.pdf") ?? throw Exception("Missing drawings.pdf");
  Expect.that(pdfFile.isBinary());
  final pdfBytes = pdfFile.toBytes();
  Expect.that(pdfBytes.length > 1024 && pdfBytes.getString(0, 8) == "%PDF-1.7");
  Expect.that(base.file("model.ifc") != null);
  Expect.that(base.file("budget.csv") != null);
  Expect.that(base.file("millwork/cut-list.csv") != null);
  Expect.that(base.file("millwork/hardware-bom.csv") != null);
  Expect.that(base.file("millwork/mep-audit.csv") != null);
  final labelsFile = base.file("millwork/part-labels.csv") ?? throw Exception("Missing millwork/part-labels.csv");
  final labelsText = labelsFile.text ?? "";
  Expect.that(labelsText.startsWith("sheet_index,panel_id,unit_id,label,material,thickness_mm,width_mm,height_mm,"
    + "rotated,edge_banding,tape_mm,drill_count,dado_count\n"));
  final placedPanels = (base.millwork.nesting ?? throw Exception("Missing millwork nesting")).panelCount;
  Expect.equal(labelsText.trim().split("\n").length, 1 + placedPanels);
  Expect.equal(base.files.count(f -> f.path.startsWith("sheets/") && f.path.endsWith(".dxf")), base.sheetCount());
  Expect.equal(base.files.count(f -> f.path.startsWith("millwork/") && f.path.endsWith(".dxf")),
    base.millwork.sheetCount());
  Expect.that(!base.files.exists(f -> f.path.startsWith("millwork/cnc/")));

  // 2. With CncExportOptions(dialect: "GRBL"): adds millwork/cnc/cnc-summary.csv and per-sheet millwork/cnc/*.nc.
  final grbl = BuildingHandover.assemble(plan, HandoverOptions(cnc: CncExportOptions(dialect: "GRBL"))).unwrap();
  Expect.equal(grbl.cncDialect, "grbl");
  final cncSummary = grbl.file("millwork/cnc/cnc-summary.csv") ?? throw Exception("Missing cnc-summary.csv");
  Expect.that((cncSummary.text ?? "").contains(",grbl,"));
  final ncFiles = [for (f in grbl.files) if (f.path.startsWith("millwork/cnc/") && f.path.endsWith(".nc")) f];
  Expect.equal(ncFiles.length, grbl.millwork.sheetCount());
  Expect.that((ncFiles[0].text ?? "").contains("G21 G90 G17 G61"));
  Expect.equal(grbl.files.length, base.files.length + 1 + grbl.millwork.sheetCount());

  // 2b. Full vacuum-table onion-skin + multi-tool bores through BuildingHandover.
  final vacuum = BuildingHandover.assemble(plan,
    HandoverOptions(cnc: CncExportOptions(dialect: "linuxcnc", bores: true, holdDown: CncHoldDownMode.OnionSkin),
    includePdf: false, includeDxf: false, includeIfc: false, includeVerify: false)).unwrap();
  Expect.equal(vacuum.cncDialect, "linuxcnc");
  final vacNcFiles = [for (f in vacuum.files) if (f.path.startsWith("millwork/cnc/") && f.path.endsWith(".nc")) f];
  Expect.equal(vacNcFiles.length, vacuum.millwork.sheetCount());
  Expect.that(vacNcFiles.exists(f -> (f.text ?? "").contains("T2 M6")), "Expected T2 drill tool change");
  Expect.that(vacNcFiles.exists(f -> (f.text ?? "").contains("T3 M6")), "Expected T3 hinge tool change");
  final vac18 = vacNcFiles.find(f -> f.path.contains("carcass-18mm"))
    ?? throw Exception("Missing 18 mm carcass vacuum .nc");
  Expect.that((vac18.text ?? "").contains("Z-17.7") && (vac18.text ?? "").contains("Z-18.2")
    && !(vac18.text ?? "").contains("Z-15.5"),
    "Expected onion-skin 0.3 mm skin rough/skim depths without tab lifts");

  // 3. Invalid CNC dialect fails cleanly before running the pipeline.
  Expect.that(BuildingHandover.assemble(plan, HandoverOptions(cnc: CncExportOptions(dialect: "bogus"))).isErr());

  // 4. writeFiles persists both binary PDF and nested millwork/cnc/*.nc files atomically.
  WasmTestFs.ensure();
  final dir = TempDir.create("handover-write-").unwrap();
  defer dir.dispose();
  final outDir = dir.path.join("handover").toString();
  final written = BuildingHandover.writeFiles(outDir, grbl.files).unwrap();
  Expect.equal(written.length, grbl.files.length);
  Expect.that(Files.read(dir.path.join("handover/drawings.pdf")).unwrap().getString(0, 8) == "%PDF-1.7");
  Expect.that(Files.readText(dir.path.join("handover/millwork/part-labels.csv")).unwrap()
    .startsWith("sheet_index,panel_id,unit_id,"));
  Expect.that(Files.readText(dir.path.join("handover/millwork/cnc/cnc-summary.csv")).unwrap().contains(",grbl,"));
  Expect.that(Files.readText(dir.path.join('handover/${ncFiles[0].path}')).unwrap().contains("G21"));

  // 5. BuildingPackage.build + savePackage wire optional CncExportOptions cleanly through BuildingHandover.
  final pkg = BuildingPackage.build(plan,
    BuildingPackageOptions(revision: "R-HANDOVER-CNC", includeSvg: false,
    cnc: CncExportOptions(dialect: "linuxcnc"))).unwrap();
  Expect.that(pkg.file("millwork/cnc/cnc-summary.csv") != null);
  Expect.equal(pkg.files.count(f -> f.name.startsWith("millwork/cnc/") && f.name.endsWith(".nc")),
    pkg.millwork.sheetCount());
  final pkgDir = dir.path.join("pkg-cnc").toString();
  final pkgWritten = BuildingPackage.savePackage(pkg, pkgDir, false).unwrap();
  Expect.that(pkgWritten.exists(p -> p.endsWith("millwork/cnc/cnc-summary.csv")));
  Expect.that(Files.readText(dir.path.join("pkg-cnc/millwork/cnc/cnc-summary.csv")).unwrap().contains(",linuxcnc,"));
}

@:test function buildingHandoverAssemblesMultiBuildingSiteCleanly():Void {
  final doc = SiteDocument.loadText(handoverEstateSource, handoverEstateLoader,
    domains: AecBuildingDefaults.domains()).unwrap();
  final siteHandover = BuildingHandover.assembleSite(doc,
    SiteHandoverOptions(includeVerify: true, sourceText: handoverEstateSource)).unwrap();
  Expect.that(siteHandover.revision.startsWith("S-"));
  Expect.equal(siteHandover.siteCheck.problems.length, 0);
  Expect.that(siteHandover.budget.totalSelfEur > 200000.0);
  Expect.that(siteHandover.verify != null && (siteHandover.verify?.passed ?? false));
  Expect.that(siteHandover.file("budget.csv") != null);
  Expect.that(siteHandover.file("site.hxon") != null);
  Expect.equal(siteHandover.toZipEntries().length, 2);
}
