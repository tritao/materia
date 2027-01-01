import materia.arch.DrawingSet;
import materia.arch.OpeningSchedule;
import materia.arch.OpeningSchedule.OpeningQuery;
import materia.arch.RoomSchedule;
import materia.arch.RoomSchedule.RoomQuery;
import materia.arch.SheetExport;
import materia.arch.Sheets;
import materia.building.BuildingBudget;
import materia.building.BuildingCheck;
import materia.building.delivery.AecBuildingDefaults;
import materia.building.delivery.BuildingCli;
import materia.building.delivery.BuildingPackage;
import materia.building.delivery.BuildingPackage.BuildingPackageOptions;
import materia.drawing.SheetSvg;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import materia.supply.SupplyCatalog;
import materia.supply.SupplyPlan;
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;
import std.time.DateTime;

final twoStoreyHipPath = "../../framing/examples/housing-two-storey-hip.hxon";
final housingT2Path = "../../framing/examples/housing-t2.hxon";
final warehouse500Path = "../examples/warehouse-500.hxon";

@:test function houseCheckAndDefaultCheckAllIncludeTwoStoreyHip():Void {
  WasmTestFs.ensure();
  Expect.that(BuildingCli.defaultHouses.contains("housing-two-storey-hip.hxon"));
  Expect.that(BuildingCli.defaultHouses.contains("housing-t1.hxon"));
  Expect.that(BuildingCli.defaultHouses.contains("housing-t2.hxon"));
  Expect.that(BuildingCli.defaultHouses.contains("housing-t3.hxon"));

  final plan = BuildingCli.loadHouse(twoStoreyHipPath).unwrap();
  final check = BuildingCheck.read(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(check.problems.length, 0);
  final report = check.report();
  Expect.that(report.contains("Clashes: none"));
  Expect.that(report.contains("0 errors"));
  Expect.that(report.contains("BuildingBudget, 0 unresolved"));
  Expect.that(report.contains("when the team assembles the frame"));
  Expect.that(report.contains("No problems found."));
  final brief = check.brief("housing-two-storey-hip.hxon");
  Expect.that(brief.startsWith("ok  housing-two-storey-hip.hxon:"));
  Expect.that(brief.contains("team,") && brief.contains("hired"));
}

@:test function twoStoreyHipDeliverySheetsCoverPerStoreyPlansRoofAndSchedules():Void {
  WasmTestFs.ensure();
  final plan = FramingPipeline.loadFile(twoStoreyHipPath, extensions: MepAuthoring.extensions()).unwrap();
  final set = DrawingSet.createDeliverySet(plan).unwrap();
  final sheets = set.binding.value.sheet;

  // Dedicated per-storey floor plan sheets + roof plan + elevations + sections + room/door/window schedules.
  final groundSheet = sheets.find(s -> s.viewport.exists(v -> v.view == "10"));
  final upperSheet = sheets.find(s -> s.viewport.exists(v -> v.view == "20"));
  final roofSheet = sheets.find(s -> s.viewport.exists(v -> v.view == Sheets.roofPlanView));
  Expect.that(groundSheet != null && upperSheet != null && roofSheet != null);
  final groundId = groundSheet?.header?.id ?? "";
  final upperId = upperSheet?.header?.id ?? "";
  final roofId = roofSheet?.header?.id ?? "";
  Expect.that(groundId != upperId, "Ground and Upper storeys must occupy distinct floor plan sheets");
  Expect.equal(groundSheet?.viewport?.length ?? 0, 1);
  Expect.equal(upperSheet?.viewport?.length ?? 0, 1);
  Expect.that(groundSheet != null && groundSheet.viewport[0].dimensions);
  Expect.that(upperSheet != null && upperSheet.viewport[0].dimensions);

  // Every sheet composes cleanly without geometry/margin problems and renders valid SVG.
  for (s in sheets) {
    final page = Sheets.compose(set, s.header.id ?? "").unwrap();
    Expect.equal(page.problem(), "");
    final svg = SheetSvg.render(page).unwrap();
    Expect.that(svg.contains("<svg"));
  }

  // Ground and Upper floor plan SVGs contain storey room labels (including furnished rooms).
  final groundSvg = SheetSvg.render(Sheets.compose(set, groundId).unwrap()).unwrap();
  Expect.that(groundSvg.contains("Living + dining"));
  Expect.that(groundSvg.contains("Kitchen"));
  Expect.that(groundSvg.contains("Stair hall"));

  final upperSvg = SheetSvg.render(Sheets.compose(set, upperId).unwrap()).unwrap();
  Expect.that(upperSvg.contains("Primary bedroom"));
  Expect.that(upperSvg.contains("Bedroom 2"));
  Expect.that(upperSvg.contains("Bedroom 3"));
  Expect.that(upperSvg.contains("Upper gallery"));
  Expect.that(upperSvg.contains("Study"));

  // Roof plan SVG shows hip slope summary and shed dormer label.
  final roofSvg = SheetSvg.render(Sheets.compose(set, roofId).unwrap()).unwrap();
  Expect.that(roofSvg.contains("hip 38%"));
  Expect.that(roofSvg.contains("South dormer"));

  // Multi-storey schedules include all 12 rooms and openings from both Ground and Upper storeys.
  final rooms = RoomSchedule(set, RoomQuery());
  Expect.equal(rooms.count, 12);
  Expect.that(rooms.lines.exists(r -> r.storey == "Ground") && rooms.lines.exists(r -> r.storey == "Upper"));

  final doors = OpeningSchedule(set, OpeningQuery("doors"));
  Expect.that(doors.count >= 9);
  Expect.that(doors.lines.exists(r -> r.storey == "Ground") && doors.lines.exists(r -> r.storey == "Upper"));

  final windows = OpeningSchedule(set, OpeningQuery("windows"));
  Expect.that(windows.count >= 10);
  Expect.that(windows.lines.exists(r -> r.storey == "Ground") && windows.lines.exists(r -> r.storey == "Upper"));
}

@:test function housingPackageBuildsCleanlyForMultiStoreySingleStoreyAndWarehouse():Void {
  WasmTestFs.ensure();
  // 1. Multi-storey Casa Serra T3 (2 storeys, hip/dormer roof, BuildingBudget + ADR-006 lockfile/BOM).
  final serraPlan = BuildingCli.loadHouse(twoStoreyHipPath).unwrap();
  final serraPkg = BuildingPackage.build(serraPlan, BuildingPackageOptions(revision: "R-SERRA")).unwrap();
  Expect.that(serraPkg.sheets.length >= 8);
  for (page in serraPkg.sheets) {
    Expect.equal(page.problem(), "");
    Expect.that(SheetSvg.render(page).isOk());
  }
  for (name in [
    BuildingPackage.ifcFileName,
    "assembly-manual.html",
    "kit-labels.html",
    "kit-list.csv",
    "house-fixings.csv",
    "cut-list.csv",
    "steel-reconciliation.csv",
    "machining.csv",
    "connection-audit.csv",
    "wall-panels.csv",
    "rooms.csv",
    "doors.csv",
    "windows.csv",
    "openings.csv",
    "services.csv",
    "electrical.csv",
    "wall-boards.csv",
    "costs.csv",
    "budget.csv",
    "budget.md",
    "accounting.csv",
    "bom.csv",
    "kit-lockfile.hxon",
    "rules-pt.csv",
    "board.csv"
  ]) {
    final f = serraPkg.file(name);
    Expect.that(f != null && f.text.trim() != "", 'Missing or empty bundle file $name');
  }
  final serraBoards = serraPkg.file("wall-boards.csv")?.text ?? "";
  Expect.that(serraBoards.contains("10/") && serraBoards.contains("20/"));
  final roomsCsv = serraPkg.file("rooms.csv")?.text ?? "";
  Expect.that(roomsCsv.contains("Ground") && roomsCsv.contains("Upper"));
  Expect.that(roomsCsv.contains("Living + dining") && roomsCsv.contains("Primary bedroom"));
  final doorsCsv = serraPkg.file("doors.csv")?.text ?? "";
  Expect.that(doorsCsv.contains("Ground") && doorsCsv.contains("Upper"));
  final windowsCsv = serraPkg.file("windows.csv")?.text ?? "";
  Expect.that(windowsCsv.contains("Ground") && windowsCsv.contains("Upper"));
  final budgetMd = serraPkg.file("budget.md")?.text ?? "";
  Expect.that(budgetMd.contains("0 unresolved"));
  Expect.that(serraPkg.index.contains("A101 | Ground floor plan"));
  Expect.that(serraPkg.index.contains("A102 | Upper floor plan"));
  Expect.that(serraPkg.index.contains("A151 | Roof plan"));
  final serraDxfs = [for (f in serraPkg.files) if (f.name.startsWith("sheets/") && f.name.endsWith(".dxf")) f];
  Expect.equal(serraDxfs.length, serraPkg.sheets.length);
  for (f in serraDxfs) {
    Expect.that(f.name.startsWith("sheets/"), 'Expected DXF under sheets/, got ${f.name}');
    Expect.that(f.text.contains("AC1009") && f.text.contains("ENTITIES") && f.text.contains("0\nLINE\n")
      && f.text.contains("0\nTEXT\n") && f.text.contains("0\nEOF\n"), 'Invalid DXF R12 in ${f.name}');
    Expect.that(serraPkg.index.contains(f.name), 'Missing ${f.name} in index.md');
  }
  final serraMillworkDxfs = [for (f in serraPkg.files)
    if (f.name.startsWith("millwork/") && f.name.endsWith(".dxf")) f];
  Expect.that(serraMillworkDxfs.length >= 1);
  Expect.that(serraPkg.file("millwork/cut-list.csv") != null);
  Expect.that(serraPkg.file("millwork/hardware-bom.csv") != null);
  final serraGroundDxf = serraPkg.file("sheets/A101-ground-floor-plan.dxf")?.text ?? "";
  Expect.that(serraGroundDxf.contains("Living + dining") && serraGroundDxf.contains("Kitchen"));
  final serraUpperDxf = serraPkg.file("sheets/A102-upper-floor-plan.dxf")?.text ?? "";
  Expect.that(serraUpperDxf.contains("Primary bedroom") && serraUpperDxf.contains("Bedroom 2"));
  final serraRoofDxf = serraPkg.file("sheets/A151-roof-plan.dxf")?.text ?? "";
  Expect.that(serraRoofDxf.contains("hip 38%"));
  final serraIfc = serraPkg.file(BuildingPackage.ifcFileName)?.text ?? "";
  Expect.that(serraIfc.contains("ISO-10303-21;") && serraIfc.contains("FILE_SCHEMA(('IFC4'))")
    && serraIfc.contains("IFCBUILDINGSTOREY") && serraIfc.contains("IFCWALL") && serraIfc.contains("IFCROOF")
    && serraIfc.contains("END-ISO-10303-21;"));
  Expect.that(serraPkg.index.contains(BuildingPackage.ifcFileName));

  // 2. Single-storey Casa Pátio T2 continues to build cleanly with unified BuildingBudget + Pataias pricing & sheets.
  final t2Plan = BuildingCli.loadHouse(housingT2Path).unwrap();
  final t2Pkg = BuildingPackage.build(t2Plan, BuildingPackageOptions(revision: "R-T2")).unwrap();
  Expect.that(t2Pkg.sheets.length >= 7);
  final t2Dxfs = [for (f in t2Pkg.files) if (f.name.startsWith("sheets/") && f.name.endsWith(".dxf")) f];
  Expect.equal(t2Dxfs.length, t2Pkg.sheets.length);
  for (f in t2Dxfs) {
    Expect.that(f.name.startsWith("sheets/"));
    Expect.that(f.text.contains("AC1009") && f.text.contains("ENTITIES") && f.text.contains("0\nEOF\n"));
  }
  Expect.that(t2Pkg.file("millwork/cut-list.csv") != null);
  Expect.that(t2Pkg.file("millwork/hardware-bom.csv") != null);
  Expect.that(t2Pkg.files.exists(f -> f.name.startsWith("millwork/") && f.name.endsWith(".dxf")));
  final t2Ifc = t2Pkg.file(BuildingPackage.ifcFileName)?.text ?? "";
  Expect.that(t2Ifc.contains("ISO-10303-21;") && t2Ifc.contains("FILE_SCHEMA(('IFC4'))")
    && t2Ifc.contains("IFCBUILDINGSTOREY") && t2Ifc.contains("IFCWALL") && t2Ifc.contains("IFCROOF")
    && t2Ifc.contains("END-ISO-10303-21;"));
  Expect.that(t2Pkg.file("costs.csv") != null);
  Expect.that(t2Pkg.file("budget.csv") != null);
  Expect.that(t2Pkg.file("budget.md") != null);
  Expect.that(t2Pkg.file("accounting.csv") != null);
  Expect.that(t2Pkg.file("wall-boards.csv") != null);
  Expect.that(t2Pkg.file("rooms.csv") != null);
  Expect.that(t2Pkg.file("doors.csv") != null);
  Expect.that(t2Pkg.file("windows.csv") != null);

  // 3. Industrial Warehouse 500 builds cleanly with unified BuildingBudget, wall-boards.csv & delivery sheets.
  final whPlan = BuildingCli.loadHouse(warehouse500Path).unwrap();
  final whPkg = BuildingPackage.build(whPlan, BuildingPackageOptions(revision: "R-WH500")).unwrap();
  Expect.that(whPkg.sheets.length >= 7);
  final whDxfs = [for (f in whPkg.files) if (f.name.endsWith(".dxf")) f];
  Expect.equal(whDxfs.length, whPkg.sheets.length);
  for (f in whDxfs) {
    Expect.that(f.name.startsWith("sheets/"));
    Expect.that(f.text.contains("AC1009") && f.text.contains("ENTITIES") && f.text.contains("0\nEOF\n"));
  }
  final whIfc = whPkg.file(BuildingPackage.ifcFileName)?.text ?? "";
  Expect.that(whIfc.contains("ISO-10303-21;") && whIfc.contains("FILE_SCHEMA(('IFC4'))")
    && whIfc.contains("IFCBUILDINGSTOREY") && whIfc.contains("IFCWALL") && whIfc.contains("IFCROOF")
    && whIfc.contains("END-ISO-10303-21;"));
  Expect.that(whPkg.file("costs.csv") != null);
  Expect.that(whPkg.file("wall-boards.csv") != null);
  Expect.that((whPkg.file("budget.md")?.text ?? "").contains("0 unresolved"));
  Expect.that(whPkg.file("rooms.csv") != null);
}

@:test function housingPackageSaveWritesPdfA2bSvgDxfAndIfcOnHostAndWasm():Void {
  WasmTestFs.ensure();
  final dir = TempDir.create("delivery-pkg-").unwrap();
  defer dir.dispose();

  final plan = BuildingCli.loadHouse(twoStoreyHipPath).unwrap();
  final pkg = BuildingPackage.build(plan, BuildingPackageOptions(revision: "R-FULL")).unwrap();
  final outDir = dir.path.join("serra-pkg").toString();
  final written = BuildingPackage.savePackage(pkg, outDir).unwrap();

  final pdfFiles = written.filter(p -> p.endsWith(".pdf"));
  final svgFiles = written.filter(p -> p.endsWith(".svg"));
  final sheetDxfFiles = written.filter(p -> p.contains("/sheets/") && p.endsWith(".dxf"));
  final millworkDxfFiles = written.filter(p -> p.contains("/millwork/") && p.endsWith(".dxf"));
  final ifcFiles = written.filter(p -> p.endsWith(".ifc"));

  Expect.equal(pdfFiles.length, pkg.sheets.length + 1);
  Expect.equal(svgFiles.length, pkg.sheets.length);
  Expect.equal(sheetDxfFiles.length, pkg.sheets.length);
  Expect.equal(millworkDxfFiles.length, pkg.millwork.sheetCount());
  Expect.equal(ifcFiles.length, 1);

  final combinedPdf = Files.read(dir.path.join("serra-pkg/drawings.pdf")).unwrap();
  Expect.that(combinedPdf.length > 2048 && combinedPdf.getString(0, 8) == "%PDF-1.7");
  Expect.that(bytesContainAscii(combinedPdf, "<pdfaid:part>2</pdfaid:part>"));

  final groundPdf = Files.read(dir.path.join("serra-pkg/sheets/A101-ground-floor-plan.pdf")).unwrap();
  Expect.that(groundPdf.length > 1024 && groundPdf.getString(0, 8) == "%PDF-1.7");
  Expect.that(bytesContainAscii(groundPdf, "<pdfaid:conformance>B</pdfaid:conformance>"));

  final inMemoryPdf = BuildingPackage.renderDrawingsPdf(pkg).unwrap();
  Expect.that(inMemoryPdf.length > 2048 && inMemoryPdf.getString(0, 8) == "%PDF-1.7");

  final ifcText = Files.readText(dir.path.join("serra-pkg/model.ifc")).unwrap();
  Expect.that(ifcText.contains("ISO-10303-21;") && ifcText.contains("FILE_SCHEMA(('IFC4'))")
    && ifcText.contains("IFCBUILDINGSTOREY") && ifcText.contains("IFCWALL") && ifcText.contains("IFCROOF"));
}

function bytesContainAscii(haystack:Bytes, needle:String):Bool {
  final target = Bytes.ofString(needle);
  if (target.length == 0 || target.length > haystack.length) return false;
  final limit = haystack.length - target.length + 1;
  for (i in 0...limit) {
    var matched = true;
    for (j in 0...target.length) {
      if (haystack.get(i + j) != target.get(j)) {
        matched = false;
        break;
      }
    }
    if (matched) return true;
  }
  return false;
}

@:test function deliveryCliIfcExportsValidIfc4Step():Void {
  WasmTestFs.ensure();
  final dir = TempDir.create("delivery-ifc-").unwrap();
  defer dir.dispose();

  final outFile = dir.path.join("nested/casa-serra.ifc");
  BuildingCli.dispatch(["--ifc", twoStoreyHipPath, outFile.toString()]).unwrap();
  final ifcText = Files.readText(outFile).unwrap();
  Expect.that(ifcText.contains("ISO-10303-21;") && ifcText.contains("FILE_SCHEMA(('IFC4'))")
    && ifcText.contains("IFCBUILDINGSTOREY") && ifcText.contains("IFCWALL") && ifcText.contains("IFCROOF")
    && ifcText.contains("END-ISO-10303-21;"));

  // Bad argument count refuses cleanly.
  Expect.that(BuildingCli.dispatch(["--ifc"]).isErr());
  Expect.that(BuildingCli.dispatch(["--ifc", twoStoreyHipPath, outFile.toString(), "extra"]).isErr());
}

@:test function deliveryCliDxfExportsSingleSheetAndFullSet():Void {
  WasmTestFs.ensure();
  final dir = TempDir.create("delivery-dxf-").unwrap();
  defer dir.dispose();

  // Full drawing set export to a directory.
  final setDir = dir.path.join("serra-dxf");
  BuildingCli.dispatch(["--dxf", twoStoreyHipPath, setDir.toString()]).unwrap();
  final a101Path = setDir.join("A101-ground-floor-plan.dxf");
  final a151Path = setDir.join("A151-roof-plan.dxf");
  final a101Text = Files.readText(a101Path).unwrap();
  final a151Text = Files.readText(a151Path).unwrap();
  Expect.that(a101Text.contains("AC1009") && a101Text.contains("Living + dining") && a101Text.contains("0\nEOF\n"));
  Expect.that(a151Text.contains("AC1009") && a151Text.contains("hip 38%") && a151Text.contains("0\nEOF\n"));

  // Single sheet export by sheet number to an explicit .dxf file matches SheetExport.dxfText.
  final singleFile = dir.path.join("ground.dxf").toString();
  BuildingCli.dispatch(["--dxf", twoStoreyHipPath, singleFile, "A101"]).unwrap();
  final singleText = Files.readText(singleFile).unwrap();
  Expect.equal(singleText, a101Text);
  final plan = DrawingSet.createDeliverySet(BuildingCli.loadHouse(twoStoreyHipPath).unwrap()).unwrap();
  final groundId = plan.binding.value.sheet.find(s -> s.number == "A101")?.header?.id ?? "";
  Expect.equal(singleText, SheetExport.dxfText(plan, groundId).unwrap());

  // Refusals: unknown sheet, multi-sheet single .dxf without sheet ID, bad arg count.
  Expect.that(BuildingCli.dispatch(["--dxf", twoStoreyHipPath, dir.path.join("bad.dxf").toString(), "Z999"]).isErr());
  Expect.that(BuildingCli.dispatch(["--dxf", twoStoreyHipPath, dir.path.join("multi.dxf").toString()]).isErr());
  Expect.that(BuildingCli.dispatch(["--dxf", twoStoreyHipPath]).isErr());
}

@:test function unifiedBuildingBudgetAndSuppliesWorkAcrossSingleStoreyTwoStoreyAndWarehouse():Void {
  WasmTestFs.ensure();
  final catalog = SupplyCatalog.load(Embed.text("../../../../core/supply/examples/supplies.hxon"),
    path -> switch path {
      case "suppliers.hxon": Ok(Embed.text("../../../../core/supply/examples/suppliers.hxon"));
      case "materials.hxon": Ok(Embed.text("../../../../core/supply/examples/materials.hxon"));
      default: Err('Missing $path');
    }).unwrap();
  final today = DateTime.parseIso("2026-12-24").unwrap();

  // 2-storey Casa Serra: unified takeoff + BuildingBudget + Pataias rate-sheet comparison + SupplyPlan.
  final serraPlan = BuildingCli.loadHouse(twoStoreyHipPath).unwrap();
  final serraBudget = BuildingBudget.compute(serraPlan, null, catalog, today, "R-SERRA",
    AecBuildingDefaults.domains()).unwrap();
  Expect.that(serraBudget.account.verifyComplete().isOk());
  Expect.that(serraBudget.rateSheet != null);
  Expect.that(serraBudget.teamTotalIncVat() > 100000.0);
  Expect.that(serraBudget.hiredTotalIncVat() > serraBudget.teamTotalIncVat());
  Expect.that(serraBudget.measures.get("floor_steel_kg") > 0.0);
  Expect.that(serraBudget.measures.get("roof_kg") > 0.0);
  Expect.that(serraBudget.measures.get("ext_wall_m2") > 100.0);
  Expect.that(serraBudget.measures.get("worktop_m") > 2.0);
  final serraSupplies = serraBudget.supplies(serraPlan).unwrap();
  Expect.equal(serraSupplies.find("wall_height_mm") ?? 0.0, 3150.0);
  final serraSupplyPlan = SupplyPlan.read(catalog, serraSupplies, today).unwrap();
  Expect.that(serraSupplyPlan.shoppingList().contains("Wall linings"));
  Expect.that(serraSupplies.comparison(serraSupplyPlan).unwrap().contains("PT32"));

  // Industrial Warehouse 500: unified takeoff + BuildingBudget (general, no residential rateSheet) + SupplyPlan.
  final whPlan = BuildingCli.loadHouse(warehouse500Path).unwrap();
  final whBudget = BuildingBudget.compute(whPlan, null, catalog, today, "R-WH500",
    AecBuildingDefaults.domains()).unwrap();
  Expect.that(whBudget.account.verifyComplete().isOk());
  Expect.that(whBudget.rateSheet == null);
  Expect.equal(whBudget.teamTotalIncVat(), whBudget.grandTotalIncVat);
  Expect.that(whBudget.measures.get("ext_wall_m2") > 400.0);
  Expect.that(whBudget.measures.get("steel_kg") > 5000.0);
  final whSupplies = whBudget.supplies(whPlan).unwrap();
  Expect.equal(whSupplies.find("wall_height_mm") ?? 0.0, 6000.0);
  final whSupplyPlan = SupplyPlan.read(catalog, whSupplies, today).unwrap();
  Expect.that(whSupplyPlan.shoppingList().contains("Wall linings"));
  Expect.that(whSupplies.comparison(whSupplyPlan).unwrap().contains("PT32"));
}
