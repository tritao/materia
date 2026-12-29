package materia.building;

import materia.arch.DrawingSet;
import materia.arch.OpeningSchedule;
import materia.arch.OpeningSchedule.OpeningQuery;
import materia.arch.Plan;
import materia.arch.RoomSchedule;
import materia.arch.RoomSchedule.RoomQuery;
import materia.arch.Sheets;
import materia.bim.IfcExporter;
import materia.building.BuildingMillwork.BuildingMillworkReport;
import materia.codes.pt.Rule.RuleResult;
import materia.drawing.Sheet;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import materia.framing.ShopPanels.ShopPanel;
import materia.framing.authoring.FramingAuthoring;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.crypto.Sha256;
import std.fs.Files;
import std.fs.Path;
import std.text.StringBuilder;
import materia.supply.SupplyCatalog;

struct BuildingPackageFile {
  public final name:String;
  public final use:String;
  public final text:String;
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
  public static inline final ifcFileName:String = "model.ifc";

  /**
   * Resolves all sheets, DXF/SVG drawings, pure-data IFC4 model, schedules, steel registers, budgets, and BOM
   * in memory from `plan`.
   */
  public static function build(plan:Plan, revision:String = "", ?catalog:SupplyCatalog, includeSvg:Bool = true,
      includeDxf:Bool = true, includeIfc:Bool = true):Result<BuildingPackageResult, String> {
    final rev = revision.trim() != "" ? revision.trim() : computeRevision(plan.binding.document.source);
    final sheeted = plan.binding.value.sheet.length > 0 ? plan : try DrawingSet.createDeliverySet(plan);
    final pages:Array<Sheet> = [];
    final sheetFiles:Array<BuildingPackageFile> = [];
    final usedNames:Map<String, Bool> = [];
    final framing = plan.framing ?? FramingAuthoring.extension();
    for (s in sheeted.binding.value.sheet) {
      final page = try Sheets.compose(sheeted, s.header.id ?? "", null, framing);
      final issue = page.problem();
      if (issue != "") return Err('Sheet ${s.number}: $issue');
      pages.push(page);
      final dxfName = uniqueSheetFileName(s.number, s.header.labels[0], page.id, usedNames);
      if (includeDxf) {
        final dxf = try SheetDxf.render(page).mapErr(reason -> 'Sheet ${s.number} DXF: $reason');
        sheetFiles.push(BuildingPackageFile('sheets/$dxfName', 'CAD R12 DXF for ${s.number} · ${s.header.labels[0]}',
          dxf));
      }
      if (includeSvg) {
        final svg = try SheetSvg.render(page).mapErr(reason -> 'Sheet ${s.number} SVG: $reason');
        final svgName = dxfName.removeSuffix(".dxf") + ".svg";
        sheetFiles.push(BuildingPackageFile('sheets/$svgName', 'Vector SVG for ${s.number} · ${s.header.labels[0]}',
          svg));
      }
    }
    if (includeIfc) {
      final ifc = try IfcExporter.exportBuilding(sheeted.building)
        .mapErr(reason -> 'IFC4 export: $reason');
      sheetFiles.push(BuildingPackageFile(ifcFileName, 'Pure-data IFC4 STEP building model (${sheeted.building.label})',
        ifc));
    }
    final reg = try registers(sheeted, rev, catalog, includeDxf);
    final files = sheetFiles.concat(reg.files);
    final idx = index(sheeted, rev, files);
    return Ok(BuildingPackageResult(rev, sheeted, pages, files, idx, reg.budget, reg.millwork));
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
    if (!Files.metadata(out).isOk())
      try Files.createDirectory(out).mapErr(e -> 'Cannot create $directory: ${e.describe()}');
    final written:Array<String> = [];
    if (includePdf && pkg.sheets.length > 0) {
      final pdfPath = out.join("drawings.pdf").toString();
      try SheetPdf.write([for (p in pkg.sheets) p], pdfPath);
      written.push(pdfPath);
      final sheetsDir = out.join("sheets");
      if (!Files.metadata(sheetsDir).isOk())
        try Files.createDirectory(sheetsDir).mapErr(e -> 'Cannot create ${sheetsDir.toString()}: ${e.describe()}');
      final stems = sheetFileStems(pkg.plan, pkg.sheets);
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

  static function sheetFileStems(plan:Plan, pages:ReadonlyArray<Sheet>):Array<String> {
    final defs = plan.binding.value.sheet;
    final usedNames:Map<String, Bool> = [];
    final stems:Array<String> = [];
    for (i in 0...pages.length) {
      final page = pages[i];
      final def = i < defs.length ? defs[i] : null;
      final num = def?.number ?? "";
      final title = def != null && def.header.labels.length > 0 ? def.header.labels[0] : "";
      stems.push(uniqueSheetFileName(num, title, page.id, usedNames).removeSuffix(".dxf"));
    }
    return stems;
  }

  /** Returns a safe `<number>-<slug>.dxf` filename for a drawing sheet. */
  public static function sheetFileName(number:String, title:String, fallbackId:String = "sheet"):String {
    final num = sanitizeToken(number, false);
    final slug = sanitizeToken(title, true);
    final stem = if (num != "" && slug != "") '$num-$slug' else if (num != "") num else if (slug != "") slug else {
      final fallback = sanitizeToken(fallbackId, true);
      fallback != "" ? fallback : "sheet";
    };
    return stem + ".dxf";
  }

  internal static function uniqueSheetFileName(number:String, title:String, fallbackId:String,
      used:Map<String, Bool>):String {
    final base = sheetFileName(number, title, fallbackId);
    if (!used.exists(base)) {
      used.set(base, true);
      return base;
    }
    final stem = base.splitOnceLast(".")?.before ?? base;
    final tag = sanitizeToken(fallbackId, true);
    var candidate = tag != "" ? '$stem-$tag.dxf' : '$stem-2.dxf';
    var n = 2;
    while (used.exists(candidate)) {
      candidate = '$stem-$n.dxf';
      n++;
    }
    used.set(candidate, true);
    return candidate;
  }

  static function sanitizeToken(text:String, lowercase:Bool):String {
    final folded = (lowercase ? text.toLowerCase() : text)
      .replace("á", "a").replace("à", "a").replace("â", "a").replace("ã", "a").replace("ä", "a")
      .replace("Á", "A").replace("À", "A").replace("Â", "A").replace("Ã", "A").replace("Ä", "A")
      .replace("é", "e").replace("è", "e").replace("ê", "e").replace("ë", "e")
      .replace("É", "E").replace("È", "E").replace("Ê", "E").replace("Ë", "E")
      .replace("í", "i").replace("ì", "i").replace("î", "i").replace("ï", "i")
      .replace("Í", "I").replace("Ì", "I").replace("Î", "I").replace("Ï", "I")
      .replace("ó", "o").replace("ò", "o").replace("ô", "o").replace("õ", "o").replace("ö", "o")
      .replace("Ó", "O").replace("Ò", "O").replace("Ô", "O").replace("Õ", "O").replace("Ö", "O")
      .replace("ú", "u").replace("ù", "u").replace("û", "u").replace("ü", "u")
      .replace("Ú", "U").replace("Ù", "U").replace("Û", "U").replace("Ü", "U")
      .replace("ç", "c").replace("Ç", "C").replace("ñ", "n").replace("Ñ", "N");
    final out = StringBuilder();
    var lastDash = true;
    for (cp in folded.codePoints()) {
      final isAlnum = (cp >= "a".code && cp <= "z".code) || (cp >= "A".code && cp <= "Z".code)
        || (cp >= "0".code && cp <= "9".code);
      if (isAlnum) {
        out.append(String.fromCharCode(cp));
        lastDash = false;
      } else if (!lastDash) {
        out.append("-");
        lastDash = true;
      }
    }
    final raw = out.toString();
    return raw.endsWith("-") ? raw.slice(raw.startIndex(), raw.utf8Bytes().textIndex(raw.byteLength() - 1)) : raw;
  }

  public static function write(house:String, directory:String):Result<String, String> {
    final plan = try BuildingCli.loadHouse(house);
    final revision = computeRevision(plan.binding.document.source);
    final pkg = try build(plan, revision);
    final written = try savePackage(pkg, directory);
    return Ok('$revision: ${pkg.sheets.length} sheets and ${written.length} files in $directory');
  }

  static function computeRevision(source:String):String {
    final digest = Sha256.digest(Bytes.ofString(source)).toHex();
    return "R-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(10));
  }

  static function registers(plan:Plan, revision:String, ?catalog:SupplyCatalog,
      includeDxf:Bool = true):Result<{
        files:Array<BuildingPackageFile>,
        budget:BuildingBudget,
        millwork:BuildingMillworkReport
      }, String> {
    final building = plan.building;
    final framing = materia.framing.ResolvedFraming(building);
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

    final budget = try BuildingBudget.compute(plan, null, catalog, null, revision);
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
    switch BlueprintBomBridge.fromPlan(plan) {
      case Ok(bom) if (bom.items.length > 0):
        result.push(BuildingPackageFile("bom.csv", "Component and opening BOM reconciled across all storeys",
          bom.csv()));
      default:
    }
    if (plan.components.length > 0) {
      if (KitLockfile.capturePlan(plan) is Ok(lockText)) {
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
    final millwork = BuildingMillwork.analyze(plan);
    if (millwork.hasMillwork()) {
      result.push(BuildingPackageFile("millwork/cut-list.csv",
        "CNC millwork panel cut list with dimensions, grain, and edge banding",
        BuildingMillwork.cutListCsv(millwork)));
      result.push(BuildingPackageFile("millwork/hardware-bom.csv",
        "Millwork hardware BOM, edge-banding takeoff, and nested sheet stock counts",
        BuildingMillwork.hardwareBomCsv(millwork)));
      if (includeDxf) {
        for (sheet in BuildingMillwork.sheetDxfs(millwork)) {
          result.push(BuildingPackageFile(sheet.name,
            'CNC nested panel cutting sheet #${sheet.sheetIndex} (${sheet.material} ${sheet.thicknessMm} mm R12 DXF)',
            sheet.dxf));
        }
      }
    }
    return Ok({files: result, budget: budget, millwork: millwork});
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
    if (parent != null) {
      final dir:Path = parent;
      if (!Files.metadata(dir).isOk())
        try Files.createDirectory(dir).mapErr(e -> 'Cannot create ${dir.toString()}: ${e.describe()}');
    }
    return Files.writeAtomicText(target, text).mapErr(e -> 'Cannot write $name: ${e.describe()}');
  }
}
