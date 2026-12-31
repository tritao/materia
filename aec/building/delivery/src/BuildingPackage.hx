package materia.building.delivery;

import materia.building.BlueprintBomBridge;
import materia.building.BlueprintBomBridge.BlueprintBomOptions;
import materia.building.BuildingBudget;
import materia.building.KitLockfile;
import materia.cabinetry.BuildingMillwork;
import materia.arch.OpeningSchedule;
import materia.arch.OpeningSchedule.OpeningQuery;
import materia.arch.Plan;
import materia.arch.RoomSchedule;
import materia.arch.RoomSchedule.RoomQuery;
import materia.building.delivery.BuildingHandover.HandoverOptions;
import materia.cabinetry.BuildingMillwork.BuildingMillworkReport;
import materia.cabinetry.BuildingMillwork.CncExportOptions;
import materia.codes.pt.Rule.RuleResult;
import materia.drawing.Sheet;
import materia.drawing.SheetPdf;
import materia.framing.ResolvedFraming;
import materia.framing.ShopPanels.ShopPanel;
import materia.framing.authoring.FramingAuthoring;
import materia.supply.SupplyCatalog;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.fs.Files;
import std.fs.Path;

struct BuildingPackageFile {
  public final name:String;
  public final use:String;
  public final text:String;
}

/** Options for `BuildingPackage.build`. */
struct BuildingPackageOptions {
  public final revision:String = "";
  public final catalog:Null<SupplyCatalog> = null;
  public final includeSvg:Bool = true;
  public final includeDxf:Bool = true;
  public final includeIfc:Bool = true;
  public final cnc:CncExportOptions = CncExportOptions();
}

/** Resolved in-memory building delivery bundle ready to inspect or write to disk. */
class BuildingPackageResult {
  public final sheets:ReadonlyArray<Sheet>;
  public final files:ReadonlyArray<BuildingPackageFile>;
  public final millwork:BuildingMillworkReport;

  public function new(public final revision:String, public final plan:Plan, sheets:Array<Sheet>,
      files:Array<BuildingPackageFile>, public final index:String,
      public final budget:BuildingBudget, ?millwork:BuildingMillworkReport) {
    this.sheets = sheets;
    this.files = files;
    this.millwork = millwork ?? BuildingMillwork.empty();
  }

  public function file(name:String):Null<BuildingPackageFile> return files.find(f -> f.name == name);
}

/** One review issue of a building. Every file is resolved from the same source, whose hash is the revision. */
class BuildingPackage {
  /** Deterministic filename of the pure-data IFC4 STEP building model inside a package folder. */
  public static inline final ifcFileName:String = BuildingHandover.ifcFileName;

  /**
   * Resolves all sheets, DXF/SVG drawings, pure-data IFC4 model, schedules, steel registers, budgets, BOM,
   * and millwork (plus optional CNC G-code when `options.cnc` is enabled) in memory from `plan`.
   */
  public static function build(plan:Plan, ?options:BuildingPackageOptions):Result<BuildingPackageResult, String> {
    final opts = options ?? BuildingPackageOptions();
    final handover = try BuildingHandover.assemble(plan, HandoverOptions(revision: opts.revision,
      catalog: opts.catalog, cnc: opts.cnc, includePdf: false,
      includePerSheetPdf: false, includeSvg: opts.includeSvg, includeDxf: opts.includeDxf,
      includeIfc: opts.includeIfc, includeMillwork: true, includeBudgetCsv: false,
      includeVerify: false, strictSheets: true));

    final primaryFiles:Array<BuildingPackageFile> = [];
    final millworkFiles:Array<BuildingPackageFile> = [];
    for (f in handover.files) {
      final entry = BuildingPackageFile(f.path, f.use, f.text ?? "");
      if (f.path.startsWith("millwork/")) millworkFiles.push(entry) else primaryFiles.push(entry);
    }

    final regFiles = try registers(handover.plan, handover.pipeline.framing, handover.budget, handover.revision);
    final files = primaryFiles.concat(regFiles).concat(millworkFiles);
    final idx = index(handover.plan, handover.revision, files);
    return Ok(BuildingPackageResult(handover.revision, handover.plan, [for (p in handover.sheets) p], files, idx,
      handover.budget, handover.millwork));
  }

  /** Render the combined multi-page PDF/A-2b document (`drawings.pdf`) in memory (host & Wasm-safe). */
  public static function renderDrawingsPdf(pkg:BuildingPackageResult):Result<Bytes, String>
    return SheetPdf.render([for (p in pkg.sheets) p], pkg.plan.label);

  /**
   * Write a built `BuildingPackageResult` to `directory` and return the list of written file paths.
   * When `includePdf` is true (default), writes both the combined `drawings.pdf` and per-sheet
   * `sheets/<number>-<slug>.pdf` PDF/A-2b files cleanly on host and Wasm.
   */
  public static function savePackage(pkg:BuildingPackageResult, directory:String,
      includePdf:Bool = true):Result<Array<String>, String> {
    final out = Path.of(directory);
    try BuildingHandover.ensureDirectory(out);
    final written:Array<String> = [];
    if (includePdf && pkg.sheets.length > 0) {
      final pdfPath = out.join("drawings.pdf").toString();
      try SheetPdf.write([for (p in pkg.sheets) p], pdfPath);
      written.push(pdfPath);
      final sheetsDir = out.join("sheets");
      try BuildingHandover.ensureDirectory(sheetsDir);
      final stems = BuildingHandover.sheetFileStems(pkg.plan, pkg.sheets);
      for (i in 0...pkg.sheets.length) {
        final sheetPdfPath = sheetsDir.join('${stems[i]}.pdf').toString();
        try SheetPdf.write([pkg.sheets[i]], sheetPdfPath);
        written.push(sheetPdfPath);
      }
    }
    for (f in pkg.files) {
      try save(out, f.name, f.text);
      written.push(out.join(f.name).toString());
    }
    try save(out, "index.md", pkg.index);
    written.push(out.join("index.md").toString());
    return Ok(written);
  }

  /** Returns a safe `<number>-<slug>.dxf` filename for a drawing sheet. */
  public static function sheetFileName(number:String, title:String, fallbackId:String = "sheet"):String
    return BuildingHandover.sheetFileName(number, title, fallbackId);

  internal static function uniqueSheetFileName(number:String, title:String, fallbackId:String,
      used:Map<String, Bool>):String
    return BuildingHandover.uniqueSheetFileName(number, title, fallbackId, used);

  public static function write(house:String, directory:String, ?cnc:CncExportOptions):Result<String, String> {
    final plan = try BuildingCli.loadHouse(house);
    final revision = BuildingHandover.computeRevision(plan.binding.document.source);
    final pkg = try build(plan, BuildingPackageOptions(revision:, cnc: cnc ?? CncExportOptions()));
    final written = try savePackage(pkg, directory);
    return Ok('$revision: ${pkg.sheets.length} sheets and ${written.length} files in $directory');
  }

  static function registers(plan:Plan, framing:ResolvedFraming, budget:BuildingBudget,
      revision:String):Result<Array<BuildingPackageFile>, String> {
    final building = plan.building;
    final wallPanels = try ShopPanel.all(framing);
    final kits = materia.framing.AssemblyPlan(framing, materia.framing.AssemblyPlan.KitLimits(revision:),
      materia.framing.ProductionPlan.ProductionLimits());
    final manual = materia.framing.HouseManual(kits);
    final rooms = RoomSchedule(plan, RoomQuery());
    final doors = OpeningSchedule(plan, OpeningQuery("doors"));
    final windows = OpeningSchedule(plan, OpeningQuery("windows"));

    final result = [
      BuildingPackageFile("assembly-manual.html", "Steel elevations, kits and fixings. Open in a browser",
        manual.html()),
      BuildingPackageFile("kit-labels.html", "Printable label for each kit and member",
        materia.framing.AssemblyReport.labels(kits)),
      BuildingPackageFile("kit-list.csv", "Receiving register for shop-cut steel, by kit and member", kits.register()),
      BuildingPackageFile("house-fixings.csv", "Every steel fixing and its world position", manual.csv()),
      BuildingPackageFile("cut-list.csv", "Shop-cut steel members and lengths",
        materia.framing.SteelFraming.cutList(building, framing)),
      BuildingPackageFile("steel-reconciliation.csv", "All steel members by supply route. Each is counted once",
        materia.framing.SteelReconciliation(kits.production.audit).csv()),
      BuildingPackageFile("machining.csv", "Holes, notches and other steel operations",
        materia.framing.SteelFraming.machiningSchedule(building, framing)),
      BuildingPackageFile("connection-audit.csv", "Checks on steel connections",
        materia.framing.ConnectionAudit(framing).csv()),
      BuildingPackageFile("raft-edge.csv", "Base support over the raft", materia.framing.DeckRaftReview.csv(building)),
      BuildingPackageFile("wall-panels.csv",
        "Weight, balance point, contents and transport position of each wall panel",
        ShopPanel.csv(wallPanels, materia.framing.ShopPanels.LorryLimits())),
      BuildingPackageFile("cables.csv", "Every power and data cable, its wall panel, joint and length",
        materia.framing.authoring.CableRun.csv(materia.framing.authoring.CableRun.all(plan, wallPanels))),
      BuildingPackageFile("service-frames.csv", "Steel, pipes, fittings and site joints of each water frame",
        materia.framing.authoring.WorkshopFrame.csv(plan)),
      BuildingPackageFile("rooms.csv", "Rooms and areas across all storeys", rooms.csv(RoomSchedule.columns())),
      BuildingPackageFile("doors.csv", "Doors across all storeys", doors.csv(OpeningSchedule.columns("doors"))),
      BuildingPackageFile("windows.csv", "Windows across all storeys", windows.csv(OpeningSchedule.columns("windows"))),
      BuildingPackageFile("openings.csv", "Doors and windows for suppliers", OpeningSchedule.supplierCsv(plan)),
      BuildingPackageFile("opening-installation.csv", "Door and window installation dimensions",
        materia.framing.OpeningInstallation.csv(building)),
      BuildingPackageFile("services.csv", "Water, waste, extract and rainwater routes",
        materia.arch.ServiceLayout.csv(plan, plan.framing ?? FramingAuthoring.extension())),
      BuildingPackageFile("electrical.csv", "Devices and circuits", materia.arch.ElectricalLayout.csv(plan))
    ];
    if (HousingBoards.csv(plan) is Ok(boardsCsv))
      result.push(BuildingPackageFile("wall-boards.csv", "Wall board areas and pieces", boardsCsv));
    if (HousingFloor.cuts(plan) is Ok(floorCuts))
      result.push(BuildingPackageFile("floor-insulation.csv", "Floor insulation cuts", floorCuts));
    if (materia.arch.RainwaterReview.csv(plan, materia.codes.pt.Rainfall.regionA()) is Ok(rainCsv))
      result.push(BuildingPackageFile("rainwater.csv", "Gutter, downpipe and drain check", rainCsv));
    if (materia.arch.RoofMoistureReview.csv(plan) is Ok(moistureCsv))
      result.push(BuildingPackageFile("roof-moisture.csv", "Condensation check under the roof panel", moistureCsv));

    result.push(BuildingPackageFile("budget.md", "Building budget summary", budget.summary()));
    final rateSheet = budget.rateSheet;
    if (rateSheet != null) {
      result.push(BuildingPackageFile("costs.csv", "Quantities, rates and totals", rateSheet.csv(budget.measures)));
      result.push(BuildingPackageFile("budget.csv", "Materials, waste and labour budget by category", budget.csv()));
      final account = switch HousingAccounting.read(plan, rateSheet, revision:) {
        case Ok(acc): acc;
        case Err(_): budget.account;
      };
      result.push(BuildingPackageFile("accounting.csv", "Reconciled building quantity account", account.csv()));
    } else {
      result.push(BuildingPackageFile("costs.csv", "Materials, waste and labour budget by category", budget.csv()));
      result.push(BuildingPackageFile("accounting.csv", "Reconciled building quantity account", budget.account.csv()));
    }
    final panels = budget.measures.panels;
    if (panels != null)
      result.push(BuildingPackageFile("roof-panels.csv", "Roof panel pieces and lengths", panels.csv()));

    if (framing.purlins.length > 0) {
      result.push(BuildingPackageFile("roof-steel.csv", "Purlins, beams, posts and ceiling carriers",
        materia.framing.PurlinRoof.schedule(framing.purlins)));
    }
    switch BlueprintBomBridge.fromPlan(plan, BlueprintBomOptions({domains: AecBuildingDefaults.domains()})) {
      case Ok(bom) if (bom.items.length > 0):
        result.push(BuildingPackageFile("bom.csv", "Component and opening BOM reconciled across all storeys",
          bom.csv()));
      default:
    }
    if (plan.components.length > 0) {
      if (KitLockfile.capturePlan(plan, domains: AecBuildingDefaults.domains()) is Ok(lockText)) {
        result.push(BuildingPackageFile("kit-lockfile.hxon", "Deterministic ADR-006 component blueprint lockfile",
          lockText));
      }
    }
    result.push(BuildingPackageFile("rules-pt.csv",
      "Portuguese rules for rooms, power and telecom, checked against the model",
      RuleResult.csv(try RuleResult.all(plan))));
    switch materia.arch.BoardSchedule.resolve(plan) {
      case Ok(board) if (board != null):
        result.push(BuildingPackageFile("board.csv", "Breakers, cable sizes and spaces in the electrical board",
          board.csv()));
      default:
    }
    return Ok(result);
  }

  static function index(plan:Plan, revision:String, files:Array<BuildingPackageFile>):String {
    final lines = [
      '# ${plan.label}',
      "",
      '**Revision $revision · for review and pricing, not for construction**',
      "",
      "All files come from the same model. The revision changes whenever the model does, so never mix folders.",
      "",
      "| Sheet | Title |",
      "| --- | --- |"
    ];
    for (s in plan.binding.value.sheet) lines.push('| ${s.number} | ${s.header.labels[0]} |');
    lines.push("");
    lines.push("| File | Use |");
    lines.push("| --- | --- |");
    lines.push("| drawings.pdf | All the sheets above (combined PDF/A-2b) |");
    lines.push("| sheets/*.pdf | Individual per-sheet PDF/A-2b drawings |");
    for (f in files) lines.push('| ${f.name} | ${f.use} |');
    return lines.join("\n") + "\n";
  }

  static function save(directory:Path, name:String, text:String):Result<Void, String> {
    final target = directory.join(name);
    final parent = target.parent();
    if (parent != null) try BuildingHandover.ensureDirectory(parent);
    return Files.writeAtomicText(target, text).mapErr(e -> 'Cannot write $name: ${e.describe()}');
  }
}
