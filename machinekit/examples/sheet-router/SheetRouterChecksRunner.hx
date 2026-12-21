import std.test.Shards;

/** Sharded sheet-router check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class SheetRouterChecksRunner {
  public static function main():Void {
    var args = Sys.args();
    if (args.length > 0 && !StringTools.startsWith(args[0], "--")) {
      switch args[0] {
        case "contour-sampler":
          RouterContourSampler.run(args.slice(1));
          return;
        case "cutting":
          SheetRouterCuttingChecks.run(args.slice(1));
          return;
        case "electrical":
          SheetRouterElectricalExport.run(args.slice(1));
          return;
        case "sheet-ops":
          SheetRouterSheetChecks.run(args.slice(1));
          return;
        default:
      }
    }
    Shards.run([
      {name: "RouterContourSampler", run: () -> RouterContourSampler.run(Sys.args())},
      {name: "SheetRouterAtcMass", run: SheetRouterAtcMass.main},
      {name: "SheetRouterAtcChecks", run: SheetRouterAtcChecks.main},
      {name: "SheetRouterCuttingChecks", run: () -> SheetRouterCuttingChecks.run([])},
      {name: "SheetRouterElectricalExport", run: () -> SheetRouterElectricalExport.run(Sys.args())},
      {name: "SheetRouterSheetChecks", run: () -> SheetRouterSheetChecks.run([])},
      {name: "SheetRouterVacuumChecks", run: SheetRouterVacuumChecks.main},
      {name: "SheetRouterSizingChecks", run: SheetRouterSizingChecks.main}
    ]);
  }
}
