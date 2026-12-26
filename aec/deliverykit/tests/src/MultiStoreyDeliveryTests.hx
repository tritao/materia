import archkit.DrawingSet;
import archkit.OpeningSchedule;
import archkit.OpeningSchedule.OpeningQuery;
import archkit.RoomSchedule;
import archkit.RoomSchedule.RoomQuery;
import archkit.Sheets;
import deliverykit.DeliveryCli;
import deliverykit.HouseCheck;
import deliverykit.HousingPackage;
import drawingkit.SheetSvg;
import framingkit.authoring.FramingPipeline;
import std.test.Expect;

final twoStoreyHipPath = "../../framingkit/examples/housing-two-storey-hip.hxon";
final housingT2Path = "../../framingkit/examples/housing-t2.hxon";
final warehouse500Path = "../examples/warehouse-500.hxon";

@:test function houseCheckAndDefaultCheckAllIncludeTwoStoreyHip():Void {
  Expect.that(DeliveryCli.defaultHouses.contains("housing-two-storey-hip.hxon"));
  Expect.that(DeliveryCli.defaultHouses.contains("housing-t1.hxon"));
  Expect.that(DeliveryCli.defaultHouses.contains("housing-t2.hxon"));
  Expect.that(DeliveryCli.defaultHouses.contains("housing-t3.hxon"));

  final plan = DeliveryCli.loadHouse(twoStoreyHipPath).unwrap();
  final check = HouseCheck.read(plan).unwrap();
  Expect.equal(check.problems.length, 0);
  final report = check.report();
  Expect.that(report.contains("Clashes: none"));
  Expect.that(report.contains("0 errors"));
  Expect.that(report.contains("BuildingBudget, 0 unresolved"));
  Expect.that(report.contains("No problems found."));
  final brief = check.brief("housing-two-storey-hip.hxon");
  Expect.that(brief.startsWith("ok  housing-two-storey-hip.hxon:"));
}

@:test function twoStoreyHipDeliverySheetsCoverPerStoreyPlansRoofAndSchedules():Void {
  final plan = FramingPipeline.loadFile(twoStoreyHipPath).unwrap();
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
  final rooms = new RoomSchedule(set, new RoomQuery());
  Expect.equal(rooms.count, 12);
  Expect.that(rooms.lines.exists(r -> r.storey == "Ground") && rooms.lines.exists(r -> r.storey == "Upper"));

  final doors = new OpeningSchedule(set, new OpeningQuery("doors"));
  Expect.that(doors.count >= 9);
  Expect.that(doors.lines.exists(r -> r.storey == "Ground") && doors.lines.exists(r -> r.storey == "Upper"));

  final windows = new OpeningSchedule(set, new OpeningQuery("windows"));
  Expect.that(windows.count >= 10);
  Expect.that(windows.lines.exists(r -> r.storey == "Ground") && windows.lines.exists(r -> r.storey == "Upper"));
}

@:test function housingPackageBuildsCleanlyForMultiStoreySingleStoreyAndWarehouse():Void {
  // 1. Multi-storey Casa Serra T3 (2 storeys, hip/dormer roof, BuildingBudget + ADR-006 lockfile/BOM).
  final serraPlan = DeliveryCli.loadHouse(twoStoreyHipPath).unwrap();
  final serraPkg = HousingPackage.build(serraPlan, "R-SERRA").unwrap();
  Expect.that(serraPkg.sheets.length >= 8);
  for (page in serraPkg.sheets) {
    Expect.equal(page.problem(), "");
    Expect.that(SheetSvg.render(page).isOk());
  }
  for (name in [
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
    "costs.csv",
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

  // 2. Single-storey Casa Pátio T2 continues to build cleanly with Pataias pricing & full delivery sheets.
  final t2Plan = DeliveryCli.loadHouse(housingT2Path).unwrap();
  final t2Pkg = HousingPackage.build(t2Plan, "R-T2").unwrap();
  Expect.that(t2Pkg.sheets.length >= 7);
  Expect.that(t2Pkg.file("costs.csv") != null);
  Expect.that(t2Pkg.file("accounting.csv") != null);
  Expect.that(t2Pkg.file("rooms.csv") != null);
  Expect.that(t2Pkg.file("doors.csv") != null);
  Expect.that(t2Pkg.file("windows.csv") != null);

  // 3. Industrial Warehouse 500 continues to build cleanly with BuildingBudget & delivery sheets.
  final whPlan = DeliveryCli.loadHouse(warehouse500Path).unwrap();
  final whPkg = HousingPackage.build(whPlan, "R-WH500").unwrap();
  Expect.that(whPkg.sheets.length >= 7);
  Expect.that(whPkg.file("costs.csv") != null);
  Expect.that((whPkg.file("budget.md")?.text ?? "").contains("0 unresolved"));
  Expect.that(whPkg.file("rooms.csv") != null);
}
