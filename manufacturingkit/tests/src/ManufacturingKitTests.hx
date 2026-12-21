import std.test.Shards;

class ManufacturingKitTests {
  public static function main():Void {
    var everything = Shards.run([
      {name: "SheetCuttingTests", run: tests.SheetCuttingTests.run},
      {name: "FoundationModelTests", run: FoundationModelTests.main},
      {name: "CastingDraftSectionTests", run: CastingDraftSectionTests.main},
      {name: "ToolingTests", run: ToolingTests.main},
      {name: "MoldAssemblyPlannerTests", run: MoldAssemblyPlannerTests.main},
      {name: "BoxPlannerTests", run: BoxPlannerTests.main},
      {name: "MoldRegionMathTests", run: MoldRegionMathTests.main}
    ]);
    if (everything) Sys.println("ManufacturingKit tests passed");
  }
}
