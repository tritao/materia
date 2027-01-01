import materia.arch.Plan;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.building.BuildingBudget;
import materia.building.BuildingCheck;
import materia.building.BuildingWarnings;
import materia.building.BuildingWarnings.WarningTarget;
import materia.building.delivery.AecBuildingDefaults;
import materia.building.delivery.BuildingPackage;
import materia.building.delivery.BuildingPackage.BuildingPackageOptions;
import materia.building.delivery.CabinetryMillwork;
import materia.cabinetry.BuildingMillwork;
import materia.cabinetry.BuildingMillwork.CncExportOptions;
import materia.cabinetry.BuildingMillwork.CncHoldDownMode;
import materia.cabinetry.CabinetMepAudit;
import materia.cabinetry.CabinetMepAudit.MepIssueSeverity;
import materia.cabinetry.CabinetUnits.MillworkKind;
import materia.drawing.dxf.DxfReader;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

final millworkKitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
final millworkT2PlanSource = Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon");
final millworkT1Source = Embed.text("../../../framing/examples/housing-t1.hxon");
final millworkT2Source = Embed.text("../../../framing/examples/housing-t2.hxon");
final millworkT3Source = Embed.text("../../../framing/examples/housing-t3.hxon");
final millworkSerraSource = Embed.text("../../../framing/examples/housing-two-storey-hip.hxon");
final millworkWarehouseSource = Embed.text("../../examples/warehouse-500.hxon");
final straightKitchenSource = Embed.text("../../../cabinetry/examples/kitchen.hxon");
final fullKitchenSource = Embed.text("../../../cabinetry/examples/kitchen-full.hxon");

function loadMillworkCanonical(source:String, sourcePath:String):Plan {
  return FramingPipeline.loadWithImports(source, path -> {
    final normalized = path.replace("\\", "/");
    if (normalized.endsWith("/casa-patio-lgs.hxon") || normalized == "casa-patio-lgs.hxon") {
      return Ok(millworkKitSource);
    }
    if (normalized.endsWith("/casa-patio-t2-plan.hxon") || normalized == "casa-patio-t2-plan.hxon") {
      return Ok(millworkT2PlanSource);
    }
    return Err('Unexpected import $path');
  }, sourcePath, extensions: MepAuthoring.extensions()).unwrap();
}

@:test function wallCabinetRunProducesUnitsHardwareBomNestingAndValidR12Dxfs():Void {
  final plan = Plan.load(straightKitchenSource).unwrap();
  final report = BuildingMillwork.analyze(plan);

  Expect.that(report.hasMillwork());
  // 4 base cabinets + 1 continuous countertop slab.
  Expect.equal(report.units.length, 5);
  Expect.equal(report.placedUnits.length, 5);
  Expect.equal(report.origins.length, 5);
  Expect.equal(report.units.count(u -> u.kind == MillworkKind.Base), 4);
  Expect.equal(report.units.count(u -> u.kind == MillworkKind.Countertop), 1);

  // Hardware BOM: 4 base units x (2 hinges, 1 handle, 4 shelf pins, 4 plinth legs) + 0.4 mm & 2.0 mm edge banding.
  Expect.equal(report.hardware.hingeCount, 8);
  Expect.equal(report.hardware.handleCount, 4);
  Expect.equal(report.hardware.shelfPinCount, 16);
  Expect.equal(report.hardware.plinthLegCount, 16);
  Expect.that(report.hardware.totalEdgeBandingM > 10.0);
  Expect.equal(report.mepIssues.length, 0);

  // 2D CNC panel nesting on standard European 2800x2070 boards.
  final nesting = report.nesting ?? throw Exception("Expected nested sheets");
  Expect.that(nesting.sheetCount >= 3); // carcass, front-slab, back
  Expect.that(nesting.utilization > 0.0 && nesting.utilization <= 1.0);
  Expect.that(report.utilizationPercent() > 0.0);

  // Cut-list CSV & hardware BOM CSV.
  final cutCsv = BuildingMillwork.cutListCsv(report);
  Expect.that(cutCsv.startsWith("panel_id,unit_id,role,material,thickness_mm,length_mm,width_mm,edge_banding,tape_mm,grain\n"));
  Expect.that(cutCsv.contains("c1/cab_1/left,c1/cab_1,base,carcass,18,720,560,front,0.4,along_length"));
  Expect.that(cutCsv.contains("c1/worktop/slab,c1/worktop,countertop,worktop-laminate,38,2400,600,"));

  final bomCsv = BuildingMillwork.hardwareBomCsv(report);
  Expect.that(bomCsv.startsWith("code,description,quantity,unit\n"));
  Expect.that(bomCsv.contains("hinge_soft_close_110,"));
  Expect.that(bomCsv.contains("handle_pull,"));
  Expect.that(bomCsv.contains("shelf_support_pin,"));
  Expect.that(bomCsv.contains("plinth_leg_adj,"));
  Expect.that(bomCsv.contains("edge_banding_0p4mm,"));
  Expect.that(bomCsv.contains("edge_banding_2mm,"));
  Expect.that(bomCsv.contains("sheet_carcass_18mm,"));

  // Every nested sheet emits a round-trip valid AutoCAD R12 DXF via DxfReader.tryRead.
  final dxfs = BuildingMillwork.sheetDxfs(report);
  Expect.equal(dxfs.length, nesting.sheetCount);
  for (entry in dxfs) {
    Expect.that(entry.name.startsWith("millwork/sheet-"));
    Expect.that(entry.name.endsWith("mm.dxf"));
    final parsed = DxfReader.tryRead(entry.dxf).unwrap();
    Expect.equal(parsed.warnings.length, 0);
    Expect.that(parsed.curves.count(c -> c.layer == "OUTLINE") >= 4);
    Expect.equal(parsed.curves.count(c -> c.layer == "REFERENCE"), 4);
    Expect.that(parsed.labels.length >= 2);
  }
}

@:test function casaPatioT2IncludesMillworkArtifactsAndWarehouse500OmitsThem():Void {
  // 1. Casa Pátio T2 has an L-shaped kitchen with cabinets, pantry tower, sink/hob worktop cutouts.
  final t2Plan = loadMillworkCanonical(millworkT2Source, "aec/framing/examples/housing-t2.hxon");
  final report = BuildingMillwork.analyze(t2Plan);
  Expect.that(report.hasMillwork());
  Expect.that(report.units.exists(u -> u.kind == MillworkKind.SinkBase));
  Expect.that(report.units.exists(u -> u.kind == MillworkKind.HobBase));
  Expect.that(report.units.exists(u -> u.kind == MillworkKind.TallPantry));
  final countertops = report.units.filter(u -> u.kind == MillworkKind.Countertop);
  Expect.equal(countertops.length, 2);
  final totalCutouts = countertops.fold(0, (acc, ct) -> acc + ct.cutouts.length);
  Expect.equal(totalCutouts, 2); // sink + hob cutouts
  Expect.that(report.hardware.hingeCount >= 16);
  Expect.that(report.hardware.plinthLegCount >= 32);
  Expect.that(report.hardware.totalEdgeBandingM > 20.0);
  Expect.that(report.sheetCount() >= 3);
  Expect.that(report.utilizationPercent() > 0.0);
  Expect.equal(report.mepIssues.length, 0);

  // Round-trip every nested DXF sheet for Casa Pátio T2 through DxfReader.
  for (sheet in BuildingMillwork.sheetDxfs(report)) {
    final parsed = DxfReader.tryRead(sheet.dxf).unwrap();
    Expect.equal(parsed.warnings.length, 0);
    Expect.that(parsed.curves.count(c -> c.layer == "OUTLINE") >= 4);
  }

  // BuildingPackage emits millwork/cut-list.csv, millwork/hardware-bom.csv, millwork/part-labels.csv, and millwork/sheet-*.dxf.
  final t2Pkg = BuildingPackage.build(t2Plan, BuildingPackageOptions(revision: "R-MW-T2")).unwrap();
  Expect.that(t2Pkg.millwork.hasMillwork());
  Expect.equal(t2Pkg.millwork.sheetCount(), report.sheetCount());
  final cutFile = t2Pkg.file("millwork/cut-list.csv");
  final bomFile = t2Pkg.file("millwork/hardware-bom.csv");
  final labelsFile = t2Pkg.file("millwork/part-labels.csv");
  Expect.that(cutFile != null && cutFile.text.contains("sink_base"));
  Expect.that(bomFile != null && bomFile.text.contains("hinge_soft_close_110"));
  Expect.that(labelsFile != null
    && labelsFile.text.startsWith("sheet_index,panel_id,unit_id,label,material,thickness_mm,width_mm,height_mm,"
    + "rotated,edge_banding,tape_mm,drill_count,dado_count\n"));
  final mwDxfs = [for (f in t2Pkg.files) if (f.name.startsWith("millwork/") && f.name.endsWith(".dxf")) f];
  Expect.equal(mwDxfs.length, report.sheetCount());
  Expect.that(t2Pkg.index.contains("millwork/cut-list.csv"));
  Expect.that(t2Pkg.index.contains("millwork/hardware-bom.csv"));
  Expect.that(t2Pkg.index.contains("millwork/part-labels.csv"));
  for (f in mwDxfs) Expect.that(t2Pkg.index.contains(f.name));

  // Respecting includeDxf = false omits millwork/*.dxf while keeping CSV registers.
  final noDxfPkg = BuildingPackage.build(t2Plan,
    BuildingPackageOptions(revision: "R-MW-NODXF", includeDxf: false, includeIfc: false)).unwrap();
  Expect.that(noDxfPkg.file("millwork/cut-list.csv") != null);
  Expect.that(noDxfPkg.file("millwork/hardware-bom.csv") != null);
  Expect.that(!noDxfPkg.files.exists(f -> f.name.endsWith(".dxf")));

  // Companion millwork takeoff on BuildingBudget without affecting existing budget lines.
  final t2Budget = BuildingBudget.compute(t2Plan, revision: "R-MW-T2", domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(t2Budget.millwork != null);
  Expect.that(t2Budget.millworkSummary().contains("nested sheets"));

  // 2. Warehouse 500 has no cabinet runs or kitchen millwork -> emits zero millwork/* files.
  final whPlan = Plan.load(millworkWarehouseSource).unwrap();
  final whReport = BuildingMillwork.analyze(whPlan);
  Expect.that(!whReport.hasMillwork());
  Expect.equal(whReport.units.length, 0);
  Expect.equal(whReport.sheetCount(), 0);
  Expect.equal(whReport.mepIssues.length, 0);

  final whPkg = BuildingPackage.build(whPlan, BuildingPackageOptions(revision: "R-MW-WH")).unwrap();
  Expect.that(!whPkg.millwork.hasMillwork());
  Expect.that(!whPkg.files.exists(f -> f.name.startsWith("millwork/")));
  Expect.that(!whPkg.index.contains("millwork/"));
  final whBudget = BuildingBudget.compute(whPlan, revision: "R-MW-WH", domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(whBudget.millwork == null);
  Expect.equal(whBudget.millworkSummary(), "");
}

@:test function drawerBaseRoleAndMepServiceBoxConflictSurfaceInBuildingCheckAndWarnings():Void {
  // Dedicated kitchen building fixture with a drawer base, tall pantry, and a ServiceBox trapped behind the pantry.
  final conflictSource = 'Building "Kitchen MEP Conflict" #km1 {\n'
    + '  exterior = #ext\n'
    + '  partition = #part\n'
    + '  assembly "Exterior" #ext {\n'
    + '    layer "Core" #ext_core { thickness = 140mm }\n'
    + '  }\n'
    + '  assembly "Partition" #part {\n'
    + '    layer "Core" #part_core { thickness = 100mm }\n'
    + '  }\n'
    + '  level "Ground" #l0 {\n'
    + '    elevation = 0mm\n'
    + '    height = 2800mm\n'
    + '    space "Kitchen" #kit {\n'
    + '      use = "kitchen"\n'
    + '      width = 3600mm\n'
    + '      depth = 3000mm\n'
    + '      defaults furniture { width = 600mm depth = 600mm }\n'
    + '      furniture "Pantry Tower" #k_pantry { face = "north" along = 0mm role = "pantry" }\n'
    + '      furniture "Drawer Base" #k_drawers { after = #k_pantry role = "storage" }\n'
    + '      furniture "Sink Base" #k_sink { after = #k_drawers role = "sink" }\n'
    + '      serviceBox "Trapped Board" #sb_clash {\n'
    + '        face = "north"\n'
    + '        along = 100mm\n'
    + '        z = 1200mm\n'
    + '        width = 360mm\n'
    + '        depth = 100mm\n'
    + '        height = 500mm\n'
    + '        spaces = 24\n'
    + '      }\n'
    + '      servicePoint "DB" #db {\n'
    + '        device = "board"\n'
    + '        face = "north"\n'
    + '        along = 280mm\n'
    + '        offset = -50mm\n'
    + '        height = 1450mm\n'
    + '      }\n'
    + '      servicePoint "Kitchen Socket" #s1 {\n'
    + '        device = "socket"\n'
    + '        circuit = "01"\n'
    + '        face = "east"\n'
    + '        along = 1000mm\n'
    + '        height = 450mm\n'
    + '      }\n'
    + '    }\n'
    + '  }\n'
    + '  circuit "Kitchen sockets" #cir1 { code = "01" type = "sockets" group = "A" }\n'
    + '  serviceRun "Kitchen power" #sr1 {\n'
    + '    system = "electrical"\n'
    + '    diameter = 20mm\n'
    + '    path = [#db, #s1]\n'
    + '  }\n'
    + '}\n';

  final plan = Plan.load(conflictSource).unwrap();
  final report = BuildingMillwork.analyze(plan);
  Expect.that(report.hasMillwork());
  Expect.equal(report.hardware.drawerSlidePairs, 3);
  Expect.that(BuildingMillwork.hardwareBomCsv(report).contains("drawer_slide_pair,"));

  // CabinetMepAudit detects the electrical board trapped behind the north-wall tall pantry tower!
  Expect.that(report.mepErrorCount() >= 1);
  Expect.that(report.mepIssues.exists(i -> i.severity == MepIssueSeverity.Error
    && i.code == CabinetMepAudit.CODE_SERVICE_BEHIND_TALL && i.serviceId == "sb_clash"));

  // BuildingCheck surfaces the MEP conflict in millworkIssues and problems.
  final check = BuildingCheck.read(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.that(check.millworkIssues.exists(i -> i.code == CabinetMepAudit.CODE_SERVICE_BEHIND_TALL));
  Expect.that(check.problems.exists(p -> p.contains(CabinetMepAudit.CODE_SERVICE_BEHIND_TALL)
    && p.contains("sb_clash")));
  Expect.that(check.report().contains("Millwork:"));

  // BuildingWarnings exposes the conflict for the desktop editor's PlanChecksPopover.
  final mwWarnings = BuildingWarnings.millworkWarnings(CabinetryMillwork().summarize(plan));
  Expect.that(mwWarnings.length >= 1);
  Expect.that(mwWarnings[0].target.match(WarningTarget.MillworkIssue(0)));
  Expect.equal(mwWarnings[0].levelId, "l0");
  Expect.equal(mwWarnings[0].elementId, "kit");
  Expect.that(mwWarnings[0].reason.contains("sb_clash"));
  final allWarnings = BuildingWarnings.all(plan, AecBuildingDefaults.domains());
  Expect.equal(BuildingWarnings.count(plan, AecBuildingDefaults.domains()), allWarnings.length);
  Expect.that(allWarnings.exists(w -> w.reason.contains("sb_clash")));

  // Also verify a wall-hosted `baseRun` (`CabinetRun`) detects a socket trapped below worktop behind the run.
  final runConflictSource = 'Building "Wall Run MEP Conflict" #wmc1 {\n'
    + '  partition = #e1\n'
    + '  assembly "Kitchen wall" #e1 {\n'
    + '    layer "Core" #e11 { thickness = 100mm }\n'
    + '  }\n'
    + '  level "Ground" #10 {\n'
    + '    elevation = 0mm\n'
    + '    height = 2700mm\n'
    + '    partition "Base cabinet host" #w1 {\n'
    + '      assembly = #e1\n'
    + '      startX = 0mm\n'
    + '      startY = 0mm\n'
    + '      endX = 3200mm\n'
    + '      endY = 0mm\n'
    + '      baseRun "Kitchen base run" #c1 { along = 250mm count = 4 side = "positive" }\n'
    + '    }\n'
    + '  }\n'
    + '  circuit "Kitchen sockets" #cir2 { code = "01" type = "sockets" group = "A" }\n'
    + '  servicePoint "Board" #db2 {\n'
    + '    device = "board"\n'
    + '    level = #10\n'
    + '    x = 3000mm\n'
    + '    y = 40mm\n'
    + '    z = 1500mm\n'
    + '  }\n'
    + '  servicePoint "Trapped Socket" #sp_low {\n'
    + '    device = "socket"\n'
    + '    circuit = "01"\n'
    + '    level = #10\n'
    + '    x = 550mm\n'
    + '    y = 40mm\n'
    + '    z = 500mm\n'
    + '  }\n'
    + '  serviceRun "Kitchen power" #sr2 {\n'
    + '    system = "electrical"\n'
    + '    diameter = 20mm\n'
    + '    path = [#db2, #sp_low]\n'
    + '  }\n'
    + '}\n';
  final runPlan = Plan.load(runConflictSource).unwrap();
  final runReport = BuildingMillwork.analyze(runPlan);
  Expect.that(runReport.mepIssues.exists(i -> i.code == CabinetMepAudit.CODE_SERVICE_BELOW_WORKTOP
    && i.serviceId == "sp_low"));
  Expect.that(BuildingWarnings.millworkWarnings(CabinetryMillwork().summarize(runPlan)).exists(w -> w.elementId == "w1"
    && w.reason.contains("sp_low")));
}

@:test function allFiveCanonicalBuildingsPassMillworkMepAuditWithZeroErrors():Void {
  final cases = [
    {
      name: "housing-t1",
      source: millworkT1Source,
      path: "aec/framing/examples/housing-t1.hxon",
      expectMillwork: true,
      residential: true
    },
    {
      name: "housing-t2",
      source: millworkT2Source,
      path: "aec/framing/examples/housing-t2.hxon",
      expectMillwork: true,
      residential: true
    },
    {
      name: "housing-t3",
      source: millworkT3Source,
      path: "aec/framing/examples/housing-t3.hxon",
      expectMillwork: true,
      residential: true
    },
    {
      name: "housing-two-storey-hip",
      source: millworkSerraSource,
      path: "aec/framing/examples/housing-two-storey-hip.hxon",
      expectMillwork: true,
      residential: true
    },
    {
      name: "warehouse-500",
      source: millworkWarehouseSource,
      path: "aec/building/examples/warehouse-500.hxon",
      expectMillwork: false,
      residential: false
    }
  ];

  for (c in cases) {
    final plan = loadMillworkCanonical(c.source, c.path);
    final report = BuildingMillwork.analyze(plan);
    Expect.that(report.hasMillwork() == c.expectMillwork, '${c.name} hasMillwork');
    Expect.that(report.mepErrorCount() == 0,
      '${c.name} millwork MEP errors: ${[for (i in report.mepIssues) i.message].join("; ")}');
    Expect.that(BuildingWarnings.millworkWarnings(CabinetryMillwork().summarize(plan)).length == 0,
      '${c.name} millwork warnings');

    final check = BuildingCheck.read(plan, domains: AecBuildingDefaults.domains()).unwrap();
    Expect.that(check.millworkIssues.length == 0, '${c.name} BuildingCheck millwork issues');
    if (c.residential) {
      Expect.that(check.problems.length == 0, '${c.name} BuildingCheck problems: ${check.problems.join("; ")}');
    }
  }
}

@:test function millworkExportFilesSupportsOptionalCncGcodeDialects():Void {
  final plan = Plan.load(straightKitchenSource).unwrap();
  final report = BuildingMillwork.analyze(plan);
  Expect.that(report.hasMillwork());
  final sheets = report.sheetCount();
  Expect.that(sheets >= 3);

  // Default exportFiles() preserves exact file list (4 CSVs + sheet DXFs) with zero CNC files.
  final baseFiles = BuildingMillwork.exportFiles(report);
  Expect.equal(baseFiles.length, 4 + sheets);
  Expect.that(!baseFiles.exists(f -> f.name.startsWith("cnc/")));
  final partLabels = baseFiles.find(f -> f.name == "part-labels.csv")
    ?? throw Exception("Missing part-labels.csv");
  Expect.that(partLabels.content
    .startsWith("sheet_index,panel_id,unit_id,label,material,thickness_mm,width_mm,height_mm,rotated,"
    + "edge_banding,tape_mm,drill_count,dado_count\n"));
  final placedCount = (report.nesting ?? throw Exception("Missing nesting")).panelCount;
  final labelLines = partLabels.content.trim().split("\n");
  Expect.equal(labelLines.length, 1 + placedCount);
  Expect.equal(labelLines[1].split(",").length, 13);
  Expect.equal(partLabels.content, BuildingMillwork.partLabelsCsv(report));

  // Dialect and hold-down validation helpers + CncExportOptions.resolveProfile().
  Expect.equal(BuildingMillwork.validateCncDialect("GRBL").unwrap(), "grbl");
  Expect.equal(BuildingMillwork.validateCncDialect("linuxcnc").unwrap(), "linuxcnc");
  Expect.equal(BuildingMillwork.validateCncDialect("Fanuc").unwrap(), "fanuc");
  Expect.that(BuildingMillwork.validateCncDialect("bad_dialect").isErr());

  Expect.equal(BuildingMillwork.parseCncHoldDown("").unwrap(), CncHoldDownMode.Tabs);
  Expect.equal(BuildingMillwork.parseCncHoldDown("TABS").unwrap(), CncHoldDownMode.Tabs);
  Expect.equal(BuildingMillwork.parseCncHoldDown("onion-skin").unwrap(), CncHoldDownMode.OnionSkin);
  Expect.equal(BuildingMillwork.parseCncHoldDown("onionskin").unwrap(), CncHoldDownMode.OnionSkin);
  Expect.equal(BuildingMillwork.parseCncHoldDown("vacuum").unwrap(), CncHoldDownMode.OnionSkin);
  Expect.equal(BuildingMillwork.parseCncHoldDown("none").unwrap(), CncHoldDownMode.None);
  Expect.that(BuildingMillwork.parseCncHoldDown("clamps").isErr());

  final disabledOpts = CncExportOptions();
  Expect.that(!disabledOpts.enabled());
  Expect.that(disabledOpts.resolveProfile().unwrap() == null);
  final vacProfile = CncExportOptions(dialect: "LINUXCNC", bores: true,
    holdDown: CncHoldDownMode.OnionSkin).resolveProfile().unwrap()
    ?? throw Exception("Expected resolved vacuum profile");
  Expect.equal(vacProfile, materia.cabinetry.PanelCnc.RouterProfile.vacuumTable("linuxcnc"));
  final noneProfile = CncExportOptions(dialect: "grbl", holdDown: CncHoldDownMode.None).resolveProfile().unwrap()
    ?? throw Exception("Expected resolved profile");
  Expect.equal(noneProfile.holdDown, materia.cabinetry.PanelCnc.HoldDownStrategy.None);

  // GRBL export uses CNC-safe kerf (no kerf overlap warnings) and appends cnc/cnc-summary.csv + cnc/sheet-*.nc.
  final grblFiles = BuildingMillwork.exportFiles(report, CncExportOptions(dialect: "grbl"));
  final grblDxfs = [for (f in grblFiles) if (f.name.endsWith(".dxf")) f];
  final grblNcFiles = [for (f in grblFiles) if (f.name.startsWith("cnc/") && f.name.endsWith(".nc")) f];
  Expect.equal(grblNcFiles.length, grblDxfs.length);
  Expect.equal(grblFiles.length, 4 + grblDxfs.length + 1 + grblNcFiles.length);
  Expect.that(grblFiles.exists(f -> f.name == "part-labels.csv"));
  final summaryFile = grblFiles.find(f -> f.name == "cnc/cnc-summary.csv")
    ?? throw Exception("Missing cnc/cnc-summary.csv");
  Expect.that(summaryFile.content
    .startsWith("sheet_index,filename,material,thickness_mm,dialect,panel_count,cutout_count,dado_count,drill_count,"
    + "hinge_bore_count,pass_count,"));
  Expect.that(summaryFile.content.contains(",grbl,"));
  Expect.that(!summaryFile.content.contains("kerf"), "CNC export must use CNC-safe kerf with zero kerf warnings");
  final summaryLines = summaryFile.content.trim().split("\n");
  Expect.equal(summaryLines.length, 1 + grblNcFiles.length);
  Expect.equal(summaryLines[1].split(",").length, 15);
  for (nc in grblNcFiles) {
    Expect.that(nc.content.contains("G21 G90 G17 G61"));
    Expect.that(nc.content.contains("M0 (load tool T1)"));
    Expect.that(!nc.content.contains("T1 M6"));
  }

  // bores=true enables multi-tool shop-floor T2 (5 mm shelf pins) + T3 (35 mm hinge cups) + T1 dados.
  final shopFiles = BuildingMillwork.exportFiles(report, CncExportOptions(dialect: "linuxcnc", bores: true));
  final shopNcFiles = [for (f in shopFiles) if (f.name.startsWith("cnc/") && f.name.endsWith(".nc")) f];
  Expect.that(shopNcFiles.exists(f -> f.content.contains("T2 M6")), "Expected T2 5 mm drill tool change with bores");
  Expect.that(shopNcFiles.exists(f -> f.content.contains("T3 M6")),
    "Expected T3 35 mm hinge tool change with bores");

  // holdDown=OnionSkin emits 0.3 mm onion-skin roughing depth (Z-17.7 on 18 mm board) + skim pass and zero tabs (no Z-15.5 tab lifts).
  final onionFiles = BuildingMillwork.exportFiles(report,
    CncExportOptions(dialect: "linuxcnc", bores: true, holdDown: CncHoldDownMode.OnionSkin));
  final onionCarcassNc = onionFiles.find(f -> f.name.startsWith("cnc/") && f.name.contains("carcass-18mm")
    && f.name.endsWith(".nc")) ?? throw Exception("Missing 18 mm carcass onion-skin .nc");
  final tabsCarcassNc = shopNcFiles.find(f -> f.name.contains("carcass-18mm"))
    ?? throw Exception("Missing 18 mm carcass tabs .nc");
  Expect.that(tabsCarcassNc.content.contains("Z-15.5"), "Tabs mode should emit 2.5 mm tab bridge height (Z-15.5)");
  Expect.that(onionCarcassNc.content.contains("Z-17.7"),
    "Onion-skin mode should rough to 0.3 mm above spoilboard (Z-17.7)");
  Expect.that(onionCarcassNc.content.contains("Z-18.2"), "Onion-skin mode should skim-cut cleanly through (Z-18.2)");
  Expect.that(!onionCarcassNc.content.contains("Z-15.5"), "Onion-skin mode must not emit holding tab lifts (Z-15.5)");

  // Shop-floor CNC profile enables T2 shelf-pin drills, T3 35 mm hinge cups, and T1 back dados.
  final shopPrograms = BuildingMillwork.sheetCncPrograms(report,
    materia.cabinetry.PanelCnc.RouterProfile.shopFloor("linuxcnc"));
  var totalDados = 0;
  var totalDrills = 0;
  var totalHinges = 0;
  for (p in shopPrograms) {
    totalDados += p.summary.dadoCount;
    totalDrills += p.summary.drillCount;
    totalHinges += p.summary.hingeBoreCount;
  }
  Expect.that(totalDados > 0, "Expected carcass back-panel dados in shop-floor CNC programs");
  Expect.that(totalDrills > 0, "Expected System-32 shelf-pin drills in shop-floor CNC programs");
  Expect.that(totalHinges > 0, "Expected 35 mm hinge-cup bores in shop-floor CNC programs");

  // LinuxCNC and Fanuc exports emit dialect-specific G-code cleanly.
  final linuxNc = BuildingMillwork.exportFiles(report, CncExportOptions(dialect: "linuxcnc"))
    .find(f -> f.name.startsWith("cnc/") && f.name.endsWith(".nc"))
    ?? throw Exception("Missing LinuxCNC .nc file");
  Expect.that(linuxNc.content.contains("T1 M6"));
  Expect.that(linuxNc.content.contains("\nM2\n"));

  final fanucNc = BuildingMillwork.exportFiles(report, CncExportOptions(dialect: "fanuc"))
    .find(f -> f.name.startsWith("cnc/") && f.name.endsWith(".nc"))
    ?? throw Exception("Missing Fanuc .nc file");
  Expect.that(fanucNc.content.startsWith("%\nO0001 "));
  Expect.that(fanucNc.content.contains("\nM30\n%\n"));

  // Default BuildingMillwork.analyze uses CNC router kerf (8 mm) so cncNesting hits the fast path without re-nesting.
  final defaultNest = report.nesting ?? throw Exception("Missing default nesting");
  for (sheet in defaultNest.sheets) Expect.equal(sheet.kerfMm, 8.0);
  final fastCncNest = BuildingMillwork.cncNesting(report) ?? throw Exception("Missing cncNesting");
  Expect.equal(fastCncNest.sheets.length, defaultNest.sheets.length);
  for (sheet in fastCncNest.sheets) Expect.equal(sheet.kerfMm, 8.0);

  // Explicit PanelSaw mode nests at 4 mm kerf, while cncNesting still upgrades safely to 8 mm for router G-code.
  final sawReport = BuildingMillwork.analyze(plan,
    materia.cabinetry.PanelNesting.SheetBoardSpec.forMode(materia.cabinetry.PanelNesting.SheetCuttingMode.PanelSaw));
  final sawNest = sawReport.nesting ?? throw Exception("Missing saw nesting");
  for (sheet in sawNest.sheets) Expect.equal(sheet.kerfMm, 4.0);
  final upgradedNest = BuildingMillwork.cncNesting(sawReport) ?? throw Exception("Missing upgraded CNC nesting");
  for (sheet in upgradedNest.sheets) Expect.equal(sheet.kerfMm, 8.0);
}

@:test function fullKitchenMultiUnitRunProducesCutoutsTallBreakWallBracketsCncAndMepAudit():Void {
  final plan = Plan.load(fullKitchenSource).unwrap();
  final wall = plan.levels[0].walls[0];
  final baseRun = wall.cabinetRun ?? throw Exception("Missing base run");
  Expect.equal(baseRun.slots[0].kind, CabinetSlotKind.Drawer);
  Expect.equal(baseRun.slots[1].kind, CabinetSlotKind.Sink);
  Expect.equal(baseRun.slots[2].kind, CabinetSlotKind.Hob);
  Expect.equal(baseRun.slots[3].kind, CabinetSlotKind.Tall);
  Expect.equal(wall.wallCabinetRuns[0].slots[0].kind, CabinetSlotKind.Wall);
  final report = BuildingMillwork.analyze(plan);

  Expect.that(report.hasMillwork());
  // 4 floor units (drawer, sink, hob, tall) + 1 countertop (breaking before tall tower) + 2 wall units (zero countertop) = 7.
  Expect.equal(report.units.length, 7);
  Expect.equal(report.units.count(u -> u.kind == MillworkKind.DrawerBase), 1);
  Expect.equal(report.units.count(u -> u.kind == MillworkKind.SinkBase), 1);
  Expect.equal(report.units.count(u -> u.kind == MillworkKind.HobBase), 1);
  Expect.equal(report.units.count(u -> u.kind == MillworkKind.TallPantry), 1);
  Expect.equal(report.units.count(u -> u.kind == MillworkKind.Wall), 2);
  Expect.equal(report.units.count(u -> u.kind == MillworkKind.Countertop), 1);

  // Countertop spans only the 3 base-height slots (600 + 800 + 600 = 2000 mm), cleanly broken before the tall tower.
  final worktop = report.units.find(u -> u.kind == MillworkKind.Countertop)
    ?? throw Exception("Missing worktop");
  Expect.equal(worktop.widthMm, 2000.0);
  Expect.equal(worktop.cutouts.length, 2);
  Expect.that(worktop.cutouts.exists(c -> c.kind == "sink" && c.id == "u2_cutout"));
  Expect.that(worktop.cutouts.exists(c -> c.kind == "hob" && c.id == "u3_cutout"));

  // Wall cabinets carry wall brackets (2 sets x 2 units = 4) and drawers carry 3 slide pairs.
  Expect.equal(report.hardware.wallBracketSets, 4);
  Expect.equal(report.hardware.drawerSlidePairs, 3);
  Expect.equal(report.hardware.plinthLegCount, 16); // 4 floor units x 4 legs; wall units add 0 plinth legs
  Expect.equal(report.mepIssues.length, 0);

  // All nested DXFs round-trip cleanly with 0 warnings.
  final dxfs = BuildingMillwork.sheetDxfs(report);
  Expect.that(dxfs.length >= 3);
  for (entry in dxfs) {
    final parsed = DxfReader.tryRead(entry.dxf).unwrap();
    Expect.equal(parsed.warnings.length, 0);
  }

  // Shop-floor CNC programs include dados + shelf pins + hinge cups with zero kerf warnings.
  final profile = materia.cabinetry.PanelCnc.RouterProfile.shopFloor("linuxcnc");
  final sheetPrograms = BuildingMillwork.sheetCncPrograms(report, profile);
  var totalDados = 0;
  var totalDrills = 0;
  var totalHinges = 0;
  for (prog in sheetPrograms) {
    totalDados += prog.summary.dadoCount;
    totalDrills += prog.summary.drillCount;
    totalHinges += prog.summary.hingeBoreCount;
    Expect.that(!prog.summary.warnings.exists(w -> w.toLowerCase().contains("kerf")),
      'Unexpected kerf warning on ${prog.filename}: ${prog.summary.warnings.join("; ")}');
  }
  Expect.that(totalDados > 0, "Expected back/drawer dados in full kitchen CNC programs");
  Expect.that(totalDrills > 0, "Expected System-32 shelf-pin drills in full kitchen CNC programs");
  Expect.that(totalHinges > 0, "Expected 35 mm hinge-cup bores in full kitchen CNC programs");

  // Worktop CNC program cuts both sink & hob cutouts with zero kerf warnings.
  final worktopBoard = materia.cabinetry.PanelNesting.SheetBoardSpec
    .forMode(materia.cabinetry.PanelNesting.SheetCuttingMode.CncRouter, 38.0);
  final worktopNest = materia.cabinetry.PanelNesting.nest(worktop.panels, worktopBoard).unwrap();
  final worktopPrograms = materia.cabinetry.PanelCnc.generateAll(worktopNest, profile);
  Expect.equal(worktopPrograms.length, 1);
  Expect.equal(worktopPrograms[0].summary.cutoutCount, 2);
  Expect.that(!worktopPrograms[0].summary.warnings.exists(w -> w.toLowerCase().contains("kerf")));

  // MEP audit on the mixed run: socket behind tall tower (x=2500, z=1500) triggers error; backsplash socket (x=500, z=1150) clears.
  final mepKitchen = fullKitchenSource.trim().removeSuffix("}")
    + '  circuit "Kitchen sockets" #cir_fk { code = "01" type = "sockets" group = "A" }\n'
    + '  servicePoint "Board" #db_fk { device = "board" level = #10 x = 3050mm y = 40mm z = 1500mm }\n'
    + '  servicePoint "Backsplash Socket" #sp_ok { device = "socket" circuit = "01" level = #10 x = 500mm y = 40mm z = 1150mm }\n'
    + '  servicePoint "Trapped Fridge Socket" #sp_tall { device = "socket" circuit = "01" level = #10 x = 2500mm y = 40mm z = 1500mm }\n'
    + '  serviceRun "Kitchen power A" #sr_fk1 { system = "electrical" diameter = 20mm path = [#db_fk, #sp_tall] }\n'
    + '  serviceRun "Kitchen power B" #sr_fk2 { system = "electrical" diameter = 20mm path = [#db_fk, #sp_ok] }\n'
    + '}\n';
  final mepPlan = Plan.load(mepKitchen).unwrap();
  final mepReport = BuildingMillwork.analyze(mepPlan);
  Expect.that(mepReport.mepIssues.exists(i -> i.code == CabinetMepAudit.CODE_SERVICE_BEHIND_TALL
    && i.serviceId == "sp_tall"));
  Expect.that(!mepReport.mepIssues.exists(i -> i.serviceId == "sp_ok"));
}
