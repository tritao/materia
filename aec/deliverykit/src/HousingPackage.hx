package deliverykit;

import archkit.Plan;
import archkit.SheetExport;
import codes.pt.Rule.RuleResult;
import deliverykit.HousingCost.HousingPrices;
import framingkit.ShopPanels.ShopPanel;
import projectkit.authoring.DocumentVariant;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.fs.Files;
import std.fs.Path;

struct PackageFile {
  public final name:String;
  public final use:String;
  public final text:String;
}

/** One review issue of a house. Every file is resolved from the same source, whose hash is the revision. */
class HousingPackage {
  static function __init__():Void framingkit.authoring.FramingAuthoring.register();
  public static function write(house:String, directory:String):Result<String, String> {
    final source = try DocumentVariant.open(house);
    final plan = try Plan.load(source);
    final digest = Sha256.digest(Bytes.ofString(source)).toHex();
    final revision = "R-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(10));
    final files = try registers(plan, revision);
    final out = Path.of(directory);
    try Files.createDirectory(out).mapErr(e -> 'Cannot create $directory: ${e.describe()}');
    try SheetExport.pdf(plan, null, out.join("drawings.pdf").toString());
    for (f in files) try save(out, f.name, f.text);
    try save(out, "index.md", index(plan, revision, files));
    return Ok('$revision: ${plan.binding.value.sheet.length} sheets and ${files.length + 2} files in $directory');
  }

  static function registers(plan:Plan, revision:String):Result<Array<PackageFile>, String> {
    final building = plan.building;
    final framing = new framingkit.ResolvedFraming(building);
    final wallPanels = try ShopPanel.all(framing);
    final kits = new framingkit.AssemblyPlan(framing, new framingkit.AssemblyPlan.KitLimits(revision:),
      new framingkit.ProductionPlan.ProductionLimits());
    final manual = new framingkit.HouseManual(kits);
    final measures = try HousingMeasures.read(plan);
    final cost = new HousingCost(measures, try HousingPrices.parse(HousingPrices.defaults()));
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
      new PackageFile("openings.csv", "Doors and windows for suppliers", archkit.OpeningSchedule.supplierCsv(plan)),
      new PackageFile("opening-installation.csv", "Door and window installation dimensions",
        framingkit.OpeningInstallation.csv(building)),
      new PackageFile("wall-boards.csv", "Wall board areas and pieces", try HousingBoards.csv(plan)),
      new PackageFile("floor-insulation.csv", "Floor insulation cuts", try HousingFloor.cuts(plan)),
      new PackageFile("services.csv", "Water, waste, extract and rainwater routes", archkit.ServiceLayout.csv(plan)),
      new PackageFile("electrical.csv", "Devices and circuits", archkit.ElectricalLayout.csv(plan)),
      new PackageFile("rainwater.csv", "Gutter, downpipe and drain check",
        try archkit.RainwaterReview.csv(plan, codes.pt.Rainfall.regionA())),
      new PackageFile("roof-moisture.csv", "Condensation check under the roof panel",
        try archkit.RoofMoistureReview.csv(plan)),
      new PackageFile("costs.csv", "Quantities, rates and totals", cost.csv(measures))
    ];
    if (framing.purlins.length > 0)
      result.push(new PackageFile("roof-steel.csv", "Purlins, beams, posts and ceiling carriers",
        framingkit.PurlinRoof.schedule(framing.purlins)));
    result.push(new PackageFile("rules-pt.csv",
      "Portuguese rules for rooms, power and telecom, checked against the model",
      RuleResult.csv(try RuleResult.all(plan))));
    final board = try archkit.BoardSchedule.resolve(plan);
    if (board != null)
      result.push(new PackageFile("board.csv", "Breakers, cable sizes and spaces in the electrical board",
        board.csv()));
    final panels = measures.panels;
    if (panels != null) result.push(new PackageFile("roof-panels.csv", "Roof panel pieces and lengths", panels.csv()));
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
