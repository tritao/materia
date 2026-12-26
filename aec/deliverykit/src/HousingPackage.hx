package deliverykit;

import archkit.DrawingSet;
import archkit.OpeningSchedule;
import archkit.OpeningSchedule.OpeningQuery;
import archkit.Plan;
import archkit.RoomSchedule;
import archkit.RoomSchedule.RoomQuery;
import archkit.SheetExport;
import archkit.Sheets;
import codes.pt.Rule.RuleResult;
import drawingkit.Sheet;
import framingkit.ShopPanels.ShopPanel;
import framingkit.authoring.FramingAuthoring;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.crypto.Sha256;
import std.fs.Files;
import std.fs.Path;

struct PackageFile {
  public final name:String;
  public final use:String;
  public final text:String;
}

/** Resolved in-memory building delivery bundle ready to inspect or write to disk. */
class HousingPackageResult {
  public final revision:String;
  public final plan:Plan;
  public final sheets:ReadonlyArray<Sheet>;
  public final files:ReadonlyArray<PackageFile>;
  public final index:String;

  public function new(revision:String, plan:Plan, sheets:Array<Sheet>, files:Array<PackageFile>, index:String) {
    this.revision = revision;
    this.plan = plan;
    this.sheets = sheets;
    this.files = files;
    this.index = index;
  }

  public function file(name:String):Null<PackageFile> return files.find(f -> f.name == name);
}

/** One review issue of a building. Every file is resolved from the same source, whose hash is the revision. */
class HousingPackage {
  /** Resolves all sheets, schedules, steel registers, budgets, and BOM in memory from `plan`. */
  public static function build(plan:Plan, revision:String = ""):Result<HousingPackageResult, String> {
    final rev = revision.trim() != "" ? revision.trim() : computeRevision(plan.binding.document.source);
    final sheeted = plan.binding.value.sheet.length > 0 ? plan : try DrawingSet.createDeliverySet(plan);
    final pages:Array<Sheet> = [];
    for (s in sheeted.binding.value.sheet) {
      final page = try Sheets.compose(sheeted, s.header.id ?? "");
      final issue = page.problem();
      if (issue != "") return Err('Sheet ${s.number}: $issue');
      pages.push(page);
    }
    final files = try registers(sheeted, rev);
    final idx = index(sheeted, rev, files);
    return Ok(new HousingPackageResult(rev, sheeted, pages, files, idx));
  }

  public static function write(house:String, directory:String):Result<String, String> {
    final plan = try DeliveryCli.loadHouse(house);
    final revision = computeRevision(plan.binding.document.source);
    final pkg = try build(plan, revision);
    final out = Path.of(directory);
    if (!Files.metadata(out).isOk())
      try Files.createDirectory(out).mapErr(e -> 'Cannot create $directory: ${e.describe()}');
    try SheetExport.pdf(pkg.plan, null, out.join("drawings.pdf").toString());
    for (f in pkg.files) try save(out, f.name, f.text);
    try save(out, "index.md", pkg.index);
    return Ok('$revision: ${pkg.sheets.length} sheets and ${pkg.files.length + 2} files in $directory');
  }

  static function computeRevision(source:String):String {
    final digest = Sha256.digest(Bytes.ofString(source)).toHex();
    return "R-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(10));
  }

  static function registers(plan:Plan, revision:String):Result<Array<PackageFile>, String> {
    final building = plan.building;
    final framing = new framingkit.ResolvedFraming(building);
    final wallPanels = try ShopPanel.all(framing);
    final kits = new framingkit.AssemblyPlan(framing, new framingkit.AssemblyPlan.KitLimits(revision:),
      new framingkit.ProductionPlan.ProductionLimits());
    final manual = new framingkit.HouseManual(kits);
    final rooms = new RoomSchedule(plan, new RoomQuery());
    final doors = new OpeningSchedule(plan, new OpeningQuery("doors"));
    final windows = new OpeningSchedule(plan, new OpeningQuery("windows"));

    final result = [
      new PackageFile("assembly-manual.html", "Steel elevations, kits and fixings. Open in a browser", manual.html()),
      new PackageFile("kit-labels.html", "Printable label for each kit and member",
        framingkit.AssemblyReport.labels(kits)),
      new PackageFile("kit-list.csv", "Receiving register for shop-cut steel, by kit and member", kits.register()),
      new PackageFile("house-fixings.csv", "Every steel fixing and its world position", manual.csv()),
      new PackageFile("cut-list.csv", "Shop-cut steel members and lengths",
        framingkit.SteelFraming.cutList(building, framing)),
      new PackageFile("steel-reconciliation.csv", "All steel members by supply route. Each is counted once",
        new framingkit.SteelReconciliation(kits.production.audit).csv()),
      new PackageFile("machining.csv", "Holes, notches and other steel operations",
        framingkit.SteelFraming.machiningSchedule(building, framing)),
      new PackageFile("connection-audit.csv", "Checks on steel connections",
        new framingkit.ConnectionAudit(framing).csv()),
      new PackageFile("raft-edge.csv", "Base support over the raft", framingkit.DeckRaftReview.csv(building)),
      new PackageFile("wall-panels.csv", "Weight, balance point, contents and transport position of each wall panel",
        ShopPanel.csv(wallPanels, new framingkit.ShopPanels.LorryLimits())),
      new PackageFile("cables.csv", "Every power and data cable, its wall panel, joint and length",
        framingkit.authoring.CableRun.csv(framingkit.authoring.CableRun.all(plan, wallPanels))),
      new PackageFile("service-frames.csv", "Steel, pipes, fittings and site joints of each water frame",
        framingkit.authoring.WorkshopFrame.csv(plan)),
      new PackageFile("rooms.csv", "Rooms and areas across all storeys", rooms.csv(RoomSchedule.columns())),
      new PackageFile("doors.csv", "Doors across all storeys", doors.csv(OpeningSchedule.columns("doors"))),
      new PackageFile("windows.csv", "Windows across all storeys", windows.csv(OpeningSchedule.columns("windows"))),
      new PackageFile("openings.csv", "Doors and windows for suppliers", OpeningSchedule.supplierCsv(plan)),
      new PackageFile("opening-installation.csv", "Door and window installation dimensions",
        framingkit.OpeningInstallation.csv(building)),
      new PackageFile("services.csv", "Water, waste, extract and rainwater routes",
        archkit.ServiceLayout.csv(plan, FramingAuthoring.extension())),
      new PackageFile("electrical.csv", "Devices and circuits", archkit.ElectricalLayout.csv(plan))
    ];
    if (HousingBoards.csv(plan) is Ok(boardsCsv))
      result.push(new PackageFile("wall-boards.csv", "Wall board areas and pieces", boardsCsv));
    if (HousingFloor.cuts(plan) is Ok(floorCuts))
      result.push(new PackageFile("floor-insulation.csv", "Floor insulation cuts", floorCuts));
    if (archkit.RainwaterReview.csv(plan, codes.pt.Rainfall.regionA()) is Ok(rainCsv))
      result.push(new PackageFile("rainwater.csv", "Gutter, downpipe and drain check", rainCsv));
    if (archkit.RoofMoistureReview.csv(plan) is Ok(moistureCsv))
      result.push(new PackageFile("roof-moisture.csv", "Condensation check under the roof panel", moistureCsv));

    final budget = try BuildingBudget.compute(plan, revision:);
    result.push(new PackageFile("budget.md", "Building budget summary", budget.summary()));
    final rateSheet = budget.rateSheet;
    if (rateSheet != null) {
      result.push(new PackageFile("costs.csv", "Quantities, rates and totals", rateSheet.csv(budget.measures)));
      result.push(new PackageFile("budget.csv", "Materials, waste and labour budget by category", budget.csv()));
      final account = switch HousingAccounting.read(plan, rateSheet, revision:) {
        case Ok(acc): acc;
        case Err(_): budget.account;
      };
      result.push(new PackageFile("accounting.csv", "Reconciled building quantity account", account.csv()));
    } else {
      result.push(new PackageFile("costs.csv", "Materials, waste and labour budget by category", budget.csv()));
      result.push(new PackageFile("accounting.csv", "Reconciled building quantity account", budget.account.csv()));
    }
    final panels = budget.measures.panels;
    if (panels != null)
      result.push(new PackageFile("roof-panels.csv", "Roof panel pieces and lengths", panels.csv()));

    if (framing.purlins.length > 0)
      result.push(new PackageFile("roof-steel.csv", "Purlins, beams, posts and ceiling carriers",
        framingkit.PurlinRoof.schedule(framing.purlins)));
    switch BlueprintBomBridge.fromPlan(plan) {
      case Ok(bom) if (bom.items.length > 0):
        result.push(new PackageFile("bom.csv", "Component and opening BOM reconciled across all storeys", bom.csv()));
      default:
    }
    if (plan.components.length > 0) {
      if (KitLockfile.capturePlan(plan) is Ok(lockText))
        result.push(new PackageFile("kit-lockfile.hxon", "Deterministic ADR-006 component blueprint lockfile",
          lockText));
    }
    result.push(new PackageFile("rules-pt.csv",
      "Portuguese rules for rooms, power and telecom, checked against the model",
      RuleResult.csv(try RuleResult.all(plan))));
    switch archkit.BoardSchedule.resolve(plan) {
      case Ok(board) if (board != null):
        result.push(new PackageFile("board.csv", "Breakers, cable sizes and spaces in the electrical board",
          board.csv()));
      default:
    }
    return Ok(result);
  }

  static function index(plan:Plan, revision:String, files:Array<PackageFile>):String {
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
    lines.push("| drawings.pdf | All the sheets above |");
    for (f in files) lines.push('| ${f.name} | ${f.use} |');
    return lines.join("\n") + "\n";
  }

  static function save(directory:Path, name:String, text:String):Result<Void, String>
    return Files.writeAtomicText(directory.join(name), text).mapErr(e -> 'Cannot write $name: ${e.describe()}');
}
