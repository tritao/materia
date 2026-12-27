import std.test.Shards;

class StockKitCoreTests {
  public static function main():Void {
    final args = std.process.Environment.arguments();
    if (args.length > 0 && args[0] == "boundary-probe") {
      HB4BoundaryProbe.run();
      return;
    }
    if (args.length > 0 && args[0] == "convergence-probe") {
      HB4ConvergenceProbe.run();
      return;
    }
    final everything = Shards.run([
      {name: "RingMetrologyTests", run: RingMetrologyTests.run},
      {name: "HobbingTests", run: HobbingTests.run},
      {name: "RingStockTests", run: RingStockTests.run},
      {name: "HobbingStreamTests", run: HobbingStreamTests.main},
      {name: "HobbingErrorTests", run: HobbingErrorTests.main},
      {name: "StockComponentsChecks", run: StockComponentsChecks.main},
      {name: "SheetPreviewChecks", run: SheetPreviewChecks.run}
    ]);
    if (everything) println("StockKit core tests passed");
  }
}
