import std.test.Shards;

/** The Blueprint workbench suite (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class BlueprintTests {
  static function main():Void {
    final everything = Shards.run([
      {name: "MoveCopyTests", run: MoveCopyTests.main, weight: 0.05},
      {name: "MaterialMassInertiaTests", run: MaterialMassInertiaTests.run},
      {name: "BlueprintSessionTests", run: BlueprintSessionTests.run, weight: 2.0},
      {name: "BlueprintDirectAssemblyTests", run: BlueprintDirectAssemblyTests.run},
      {name: "AssemblyPatternTests", run: AssemblyPatternTests.run},
      {name: "AssemblySourceLinkTests", run: AssemblySourceLinkTests.run, weight: 0.2},
      {name: "WrappedRecipeTests", run: WrappedRecipeTests.run, weight: 0.2},
      {name: "AecBlueprintTests", run: AecBlueprintTests.run}
    ]);
    if (everything) println("Blueprint tests passed");
  }
}
