package deliverykit;

import archkit.Plan;
import deliverykit.HousingCost.HousingPrices;
import framingkit.ShopPanels.ShopPanel;
import projectkit.authoring.DocumentVariant;
import std.fs.Path;
import std.process.Environment;
import std.time.DateTime;
import supplykit.ShipmentPlan;
import supplykit.SupplyCatalog;
import supplykit.SupplyPlan;

/** CLI command dispatcher for house checks, takeoffs, packages, and manufacturing reports. */
class DeliveryCli {
  /** Every command accepts a complete house or a variant of one. */
  public static function loadHouse(path:String):Plan return Plan.load(DocumentVariant.open(path).unwrap()).unwrap();

  /** Houses built from shared files break together, so one that cannot be read must not hide the rest. */
  public static function checkAll(paths:Array<String>):Bool {
    var failed = 0;
    for (path in paths) {
      final name = Path.of(path).name();
      switch readCheck(path) {
        case Ok(check):
          println(check.brief(name));
          if (check.problems.length > 0) failed++;
        case Err(reason):
          println('PROBLEM  $name: $reason');
          failed++;
      }
    }
    println(failed == 0
      ? 'All ${paths.length} houses are clear.' : '$failed of ${paths.length} houses need attention.');
    return failed == 0;
  }

  static function readCheck(path:String):Result<HouseCheck, String> {
    try {
      return HouseCheck.read(try Plan.load(try DocumentVariant.open(path)));
    } catch (error:Exception) return Err(error.message);
  }

  static function productionLimits(options:Array<String>):framingkit.ProductionPlan.ProductionLimits {
    final values:Map<String, Float> = [];
    for (arg in options) {
      final pair = arg.split("=");
      if (pair.length != 2
        || !["deck", "payload", "short", "long", "kerf", "trim", "startup", "extra"].contains(pair[0])
        || values.exists(pair[0])) throw new Exception('Unknown or duplicate production option "$arg"');
      values.set(pair[0], Float.parse(pair[1]).unwrap());
    }
    final defaults = new framingkit.ProductionPlan.ProductionLimits();
    return new framingkit.ProductionPlan.ProductionLimits(values.get("deck") ?? defaults.deck,
      values.get("payload") ?? defaults.payload, values.get("short") ?? defaults.shortBar,
      values.get("long") ?? defaults.longBar, values.get("kerf") ?? defaults.kerf,
      values.get("trim") ?? defaults.trim, values.get("startup") ?? defaults.startLoss,
      values.get("extra") ?? defaults.extra);
  }

  static function assembly(args:Array<String>):Void {
    if (args.length < 2) throw new Exception("Usage: --assembly|--kit-list|--kit-labels building.hxon [key=value ...]");
    final guide = args[0] == "--wall-guide" || args[0] == "--wall-fixings";
    if (guide && args.length < 3) throw new Exception("Expected building.hxon wall_id [key=value ...]");
    final prod:Array<String> = [];
    final opts:Map<String, String> = [];
    for (arg in args.slice(guide ? 3 : 2)) {
      final pair = arg.split("=");
      if (!["kitKg", "kitCount", "kitSpan", "revision"].contains(pair[0])) prod.push(arg);
      else {
        if (pair.length != 2 || opts.exists(pair[0])) throw new Exception('Invalid kit option "$arg"');
        opts.set(pair[0], pair[1]);
      }
    }
    final defaults = new framingkit.AssemblyPlan.KitLimits();
    final limits = new framingkit.AssemblyPlan.KitLimits(Float.parse(opts.get("kitKg") ?? '${defaults.mass}').unwrap(),
      Int.parse(opts.get("kitCount") ?? '${defaults.count}').unwrap(),
      Float.parse(opts.get("kitSpan") ?? '${defaults.span}').unwrap(), opts.get("revision") ?? defaults.revision);
    final building = loadHouse(args[1]).building;
    final plan = new framingkit.AssemblyPlan(new framingkit.ResolvedFraming(building), limits, productionLimits(prod));
    if (guide) {
      final sheet = new framingkit.WallGuide(plan, args[2]);
      print(args[0] == "--wall-guide" ? sheet.html() : sheet.csv());
      return;
    }
    print(switch args[0] {
      case "--house-manual": new framingkit.HouseManual(plan).html();
      case "--house-fixings": new framingkit.HouseManual(plan).csv();
      case "--kit-list": plan.register();
      case "--kit-labels": framingkit.AssemblyReport.labels(plan);
      default: framingkit.AssemblyReport.read(plan);
    });
  }

  public static function run(rawArgs:Array<String>, defaultSource:String = ""):Void {
    final args = rawArgs.copy();
    if (args.length > 0 && args[0] == "--installation") {
      if (args.length != 2) throw new Exception("Usage: --installation building.hxon");
      final plan = loadHouse(args[1]);
      print(framingkit.OpeningInstallation.csv(plan.building));
      return;
    }
    if (args.length > 0 && args[0] == "--rainwater") {
      if (args.length != 2) throw new Exception("Usage: --rainwater building.hxon");
      final plan = loadHouse(args[1]);
      print(archkit.RainwaterReview.csv(plan, codes.pt.Rainfall.regionA()).unwrap());
      return;
    }
    if (args.length > 0 && args[0] == "--roof-moisture") {
      if (args.length != 2) throw new Exception("Usage: --roof-moisture building.hxon");
      final plan = loadHouse(args[1]);
      print(archkit.RoofMoistureReview.csv(plan).unwrap());
      return;
    }
    if (args.length > 0 && args[0] == "--heat-loads") {
      if (args.length != 2) throw new Exception("Usage: --heat-loads building.hxon");
      print(archkit.HeatLoadReview.read(loadHouse(args[1]), codes.pt.OesteClimate.design()).unwrap().csv());
      return;
    }
    if (args.length > 0 && args[0] == "--check") {
      if (args.length != 2 && args.length != 3) throw new Exception("Usage: --check building.hxon [before.hxon]");
      final check = HouseCheck.read(loadHouse(args[1]), args.length == 3 ? loadHouse(args[2]) : null).unwrap();
      println(check.report());
      if (check.problems.length > 0) Environment.exit(1);
      return;
    }
    if (args.length > 0 && args[0] == "--check-all") {
      if (args.length < 2) throw new Exception("Usage: --check-all building.hxon ...");
      if (!checkAll(args.slice(1))) Environment.exit(1);
      return;
    }
    if (args.length > 0 && args[0] == "--package") {
      if (args.length != 3) throw new Exception("Usage: --package building.hxon output-directory");
      switch HousingPackage.write(args[1], args[2]) {
        case Ok(summary): println(summary);
        case Err(message): throw new Exception(message);
      }
      return;
    }
    if (args.length > 0 && args[0] == "--accounting") {
      if (args.length != 2 && args.length != 3) throw new Exception("Usage: --accounting building.hxon [self|hired]");
      final plan = loadHouse(args[1]);
      final option = args.length == 3 ? args[2] : "self";
      final cost = new HousingCost(HousingMeasures.read(plan).unwrap(),
        HousingPrices.parse(HousingPrices.defaults()).unwrap());
      print(HousingAccounting.read(plan, cost, option: option).unwrap().csv());
      return;
    }
    if (args.length > 0 && args[0] == "--submission-pt") {
      if (args.length != 3 && args.length != 4)
        throw new Exception("Usage: --submission-pt building.hxon new-directory [details.txt]");
      final details = codes.pt.SubmissionDetails.parse(args.length == 4 ? std.fs.Files.readText(args[3]).unwrap() : "");
      println(codes.pt.Submission.create(loadHouse(args[1]), details.unwrap()).unwrap().write(args[2]).unwrap());
      return;
    }
    if (args.length > 0 && args[0] == "--shop-panels") {
      if (args.length != 2) throw new Exception("Usage: --shop-panels building.hxon");
      final frame = new framingkit.ResolvedFraming(loadHouse(args[1]).building);
      print(ShopPanel.csv(ShopPanel.all(frame).unwrap(), new framingkit.ShopPanels.LorryLimits()));
      return;
    }
    if (args.length > 0 && args[0] == "--deck-raft") {
      if (args.length != 2) throw new Exception("Usage: --deck-raft building.hxon");
      final plan = loadHouse(args[1]);
      print(framingkit.DeckRaftReview.csv(plan.building));
      return;
    }
    if (args.length > 0
      && [
        "--assembly",
        "--kit-list",
        "--kit-labels",
        "--wall-guide",
        "--wall-fixings",
        "--house-manual",
        "--house-fixings"
      ].contains(args[0])) {
      assembly(args);
      return;
    }
    if (args.length > 0 && ["--production", "--batch-plan"].contains(args[0])) {
      if (args.length < 2) throw new Exception("Usage: --production|--batch-plan building.hxon [key=value ...]");
      final limits = productionLimits(args.slice(2));
      final building = loadHouse(args[1]).building;
      final audit = framingkit.ManufacturingAudit.resolve(new framingkit.ResolvedFraming(building));
      final plan = new framingkit.ProductionPlan(audit, limits);
      print(args[0] == "--batch-plan" ? plan.schedule() : framingkit.ProductionReport.read(building.label, plan));
      return;
    }
    if (args.length > 0 && ["--manufacturing", "--part-register", "--standardisation", "--steel"].contains(args[0])) {
      if (args.length != 2 && args.length != 3)
        throw new Exception("Usage: --manufacturing|--part-register|--standardisation|--steel building.hxon [window_mm]");
      final plan = loadHouse(args[1]);
      final window = args.length == 3 ? Float.parse(args[2]).unwrap() : 15.0;
      final frame = new framingkit.ResolvedFraming(plan.building);
      if (args[0] == "--manufacturing") {
        print(framingkit.ManufacturingReport.read(frame, window));
        return;
      }
      final audit = framingkit.ManufacturingAudit.resolve(frame, window);
      print(switch args[0] {
        case "--part-register": audit.register();
        case "--steel": new framingkit.SteelReconciliation(audit).csv();
        default: audit.comparisons();
      });
      return;
    }
    if (args.length > 0 && args[0] == "--costs") {
      args.shift();
      final custom = args.length > 0 && args[0] == "--prices";
      if (custom) args.shift();
      if (args.length < (custom ? 2 : 1) || args.length > (custom ? 3 : 2))
        throw new Exception("Usage: --costs [--prices catalogue.tsv] baseline.hxon [variant.hxon]");
      final prices = HousingPrices.parse(custom
        ? std.fs.Files.readText(args.shift() ?? "").unwrap() : HousingPrices.defaults()).unwrap();
      function load(path:String):HousingMeasures return HousingMeasures.read(loadHouse(path)).unwrap();
      final base = load(args[0]);
      final current = args.length == 1 ? base : load(args[1]);
      print(new HousingCost(current, prices).csv(base));
      return;
    }
    if (args.length > 0 && ["--shopping", "--offers", "--shipments"].contains(args[0])) {
      final command = args[0], dated = args.length > 2 && !args[args.length - 1].endsWith(".hxon");
      final date = dated ? DateTime.parseIso(args.pop() ?? "").unwrap() : DateTime.now();
      if (args.length != 3 && !(command == "--shopping" && args.length == 2))
        throw new Exception("Usage: --shopping|--offers|--shipments supplies.hxon building.hxon [date]\n"
          + "       --shopping equipment.hxon [date]");
      final catalog = SupplyCatalog.load(std.fs.Files.readText(args[1]).unwrap(),
        path -> std.fs.Files.readText(path).mapErr(error -> 'Cannot read $path: ${error.describe()}'),
        args[1]).unwrap();
      if (args.length == 2) {
        print(SupplyPlan.read(catalog, null, date).unwrap().shoppingList());
        return;
      }
      final building = loadHouse(args[2]);
      final cost = new HousingCost(HousingMeasures.read(building).unwrap(),
        HousingPrices.parse(HousingPrices.defaults()).unwrap());
      final house = HousingSupplies.read(building, cost).unwrap();
      final plan = SupplyPlan.read(catalog, house, date).unwrap();
      print(switch command {
        case "--shopping": plan.shoppingList();
        case "--offers": house.comparison(plan).unwrap();
        default: ShipmentPlan.report(ShipmentPlan.read(plan).unwrap());
      });
      return;
    }
    final fitout = args.remove("--fitout");
    final insulation = args.remove("--floor-insulation");
    final floor = args.remove("--floor-outlines");
    final boards = args.remove("--wall-boards");
    final panels = args.remove("--roof-panels");
    final containment = args.remove("--containment");
    final electrical = args.remove("--electrical");
    final services = args.remove("--services");
    final clashes = args.remove("--service-clashes");
    final lots = args.remove("--opening-lots");
    final openings = args.remove("--openings");
    final detail = args.remove("--base-detail");
    final machining = args.remove("--machining");
    final takeoff = args.remove("--takeoff");
    if (detail && (args.length != 2 || machining || takeoff))
      throw new Exception("Usage: --base-detail wall-id building.hxon");
    final wall = detail ? args.shift() : "";
    final plan = args.length == 0 ? Plan.load(defaultSource).unwrap() : loadHouse(args[0]);
    if (fitout) {
      print(new HousingFitout(plan.building).csv().unwrap());
      return;
    }
    if (insulation) {
      print(HousingFloor.cuts(plan).unwrap());
      return;
    }
    if (floor) {
      print(HousingFloor.csv(plan));
      return;
    }
    if (boards) {
      print(HousingBoards.csv(plan).unwrap());
      return;
    }
    if (panels) {
      final layout = HousingMeasures.read(plan).unwrap().panels;
      if (layout == null) throw new Exception("Choose a catalogue sandwich-panel roof");
      print(layout.csv());
      return;
    }
    if (containment) {
      print(new archkit.ServiceReview(archkit.ServiceLayout.resolve(plan).unwrap()).csv());
      return;
    }
    if (electrical) {
      print(archkit.ElectricalLayout.csv(plan));
      return;
    }
    if (clashes) {
      print(archkit.ServiceReview.clashCsv(plan).unwrap());
      return;
    }
    if (services) {
      print(archkit.ServiceLayout.csv(plan));
      return;
    }
    if (lots) {
      print(HousingOpenings.csv(plan));
      return;
    }
    if (openings) {
      print(archkit.OpeningSchedule.supplierCsv(plan));
      return;
    }
    final building = plan.building;
    print(detail ? framingkit.RaftDetail.svg(new framingkit.ResolvedFraming(building), wall ?? "") : takeoff
      ? framingkit.WallSheathing.takeoff(building) : machining
      ? framingkit.SteelFraming.machiningSchedule(building) : framingkit.SteelFraming.cutList(building));
  }
}
