import std.test.Shards;

/** Sharded sheet-router check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class SheetRouterChecksRunner {
  public static function main():Void {
    final args = std.process.Environment.arguments();
    if (args.length > 0 && !args[0].startsWith("--")) {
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
      {name: "RouterContourSampler", run: () -> RouterContourSampler.run(std.process.Environment.arguments())},
      {name: "SheetRouterAtcMass", run: SheetRouterAtcMass.main},
      {name: "SheetRouterAtcChecks", run: SheetRouterAtcChecks.main},
      {name: "SheetRouterCuttingChecks", run: () -> SheetRouterCuttingChecks.run([])},
      {
        name: "SheetRouterElectricalExport",
        run: () -> SheetRouterElectricalExport.run(std.process.Environment.arguments())
      },
      {name: "SheetRouterSheetChecks", run: () -> SheetRouterSheetChecks.run([])},
      {name: "SheetRouterVacuumChecks", run: SheetRouterVacuumChecks.main},
      {name: "SheetRouterSizingChecks", run: SheetRouterSizingChecks.main}
    ]);
  }
}
