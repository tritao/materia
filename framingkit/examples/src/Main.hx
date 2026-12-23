import archkit.HousingCost;
import archkit.HousingCost.HousingPrices;
import archkit.HousingMeasures;

function main():Void {
  final args = std.process.Environment.arguments();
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
