import archkit.HousingCost;
import archkit.HousingCost.HousingPrices;
import archkit.HousingMeasures;

function productionLimits(options:Array<String>):framingkit.ProductionPlan.ProductionLimits {
  final values:Map<String, Float> = [];
  for (arg in options) {
    final pair = arg.split("=");
    if (pair.length != 2 || !["deck", "payload", "short", "long", "kerf", "trim", "startup", "extra"].contains(pair[0])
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

function assembly(args:Array<String>):Void {
  if (args.length < 2) throw new Exception("Usage: --assembly|--kit-list|--kit-labels building.hxd [key=value ...]");
  final guide = args[0] == "--wall-guide" || args[0] == "--wall-fixings";
  if (guide && args.length < 3) throw new Exception("Expected building.hxd wall_id [key=value ...]");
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
  final building = archkit.Plan.load(std.fs.Files.readText(args[1]).unwrap()).unwrap().building;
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

function main():Void {
  final args = std.process.Environment.arguments();
  if (args.length > 0 && args[0] == "--installation") {
    if (args.length != 2) throw new Exception("Usage: --installation building.hxd");
    final plan = archkit.Plan.load(std.fs.Files.readText(args[1]).unwrap()).unwrap();
    print(framingkit.OpeningInstallation.csv(plan.building));
    return;
  }
  if (args.length > 0 && args[0] == "--rainwater") {
    if (args.length != 2) throw new Exception("Usage: --rainwater building.hxd");
    final plan = archkit.Plan.load(std.fs.Files.readText(args[1]).unwrap()).unwrap();
    print(archkit.RainwaterReview.csv(plan).unwrap());
    return;
  }
  if (args.length > 0 && args[0] == "--roof-moisture") {
    if (args.length != 2) throw new Exception("Usage: --roof-moisture building.hxd");
    final plan = archkit.Plan.load(std.fs.Files.readText(args[1]).unwrap()).unwrap();
    print(archkit.RoofMoistureReview.csv(plan).unwrap());
    return;
  }
  if (args.length > 0 && args[0] == "--package") {
    if (args.length != 3) throw new Exception("Usage: --package building.hxd output-directory");
    switch HousingPackage.write(args[1], args[2]) {
      case Ok(summary): println(summary);
      case Err(message): throw new Exception(message);
    }
    return;
  }
  if (args.length > 0 && args[0] == "--deck-raft") {
    if (args.length != 2) throw new Exception("Usage: --deck-raft building.hxd");
    final plan = archkit.Plan.load(std.fs.Files.readText(args[1]).unwrap()).unwrap();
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
    if (args.length < 2) throw new Exception("Usage: --production|--batch-plan building.hxd [key=value ...]");
    final limits = productionLimits(args.slice(2));
    final building = archkit.Plan.load(std.fs.Files.readText(args[1]).unwrap()).unwrap().building;
    final audit = framingkit.ManufacturingAudit.resolve(new framingkit.ResolvedFraming(building));
    final plan = new framingkit.ProductionPlan(audit, limits);
    print(args[0] == "--batch-plan" ? plan.schedule() : framingkit.ProductionReport.read(building.label, plan));
    return;
  }
  if (args.length > 0 && ["--manufacturing", "--part-register", "--standardisation"].contains(args[0])) {
    if (args.length != 2 && args.length != 3)
      throw new Exception("Usage: --manufacturing|--part-register|--standardisation building.hxd [window_mm]");
    final plan = archkit.Plan.load(std.fs.Files.readText(args[1]).unwrap()).unwrap();
    final window = args.length == 3 ? Float.parse(args[2]).unwrap() : 15.0;
    final frame = new framingkit.ResolvedFraming(plan.building);
    if (args[0] == "--manufacturing") {
      print(framingkit.ManufacturingReport.read(frame, window));
      return;
    }
    final audit = framingkit.ManufacturingAudit.resolve(frame, window);
    print(args[0] == "--part-register" ? audit.register() : audit.comparisons());
    return;
  }
  if (args.length > 0 && args[0] == "--costs") {
    args.shift();
    final custom = args.length > 0 && args[0] == "--prices";
    if (custom) args.shift();
    if (args.length < (custom ? 2 : 1) || args.length > (custom ? 3 : 2))
      throw new Exception("Usage: --costs [--prices catalogue.tsv] baseline.hxd [variant.hxd]");
    final prices = HousingPrices.parse(custom
      ? std.fs.Files.readText(args.shift() ?? "").unwrap() : HousingPrices.defaults()).unwrap();
    function load(path:String):HousingMeasures
      return HousingMeasures.read(archkit.Plan.load(std.fs.Files.readText(path).unwrap()).unwrap()).unwrap();
    final base = load(args[0]);
    final current = args.length == 1 ? base : load(args[1]);
    print(new HousingCost(current, prices).csv(base));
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
  final lots = args.remove("--opening-lots");
  final openings = args.remove("--openings");
  final detail = args.remove("--base-detail");
  final machining = args.remove("--machining");
  final takeoff = args.remove("--takeoff");
  if (detail && (args.length != 2 || machining || takeoff))
    throw new Exception("Usage: --base-detail wall-id building.hxd");
  final wall = detail ? args.shift() : "";
  final source = args.length == 0 ? Embed.text("../wall.hxd") : std.fs.Files.readText(args[0]).unwrap();
  final plan = archkit.Plan.load(source).unwrap();
  if (fitout) {
    print(new archkit.HousingFitout(plan.building).csv().unwrap());
    return;
  }
  if (insulation) {
    print(archkit.HousingFloor.cuts(plan).unwrap());
    return;
  }
  if (floor) {
    print(archkit.HousingFloor.csv(plan));
    return;
  }
  if (boards) {
    print(archkit.HousingBoards.csv(plan).unwrap());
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
  if (services) {
    print(archkit.ServiceLayout.csv(plan));
    return;
  }
  if (lots) {
    print(archkit.HousingOpenings.csv(plan));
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
