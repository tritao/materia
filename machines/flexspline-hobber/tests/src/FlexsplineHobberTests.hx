import std.test.Shards;

/** Sharded flexspline-hobber test and check runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class FlexsplineHobberTests {
  static final PART_SUBCOMMANDS = ["z-bellows", "hob-mesh", "hob-detail", "geometry"];
  static final HOBBER_SUBCOMMANDS = [
    "casting-mass",
    "z-drive-checks",
    "casting-support",
    "foot-checks",
    "purchased-table",
    "loading-sizing",
    "table-tilt-checks",
    "base-report",
    "loading-checks",
    "layout-section",
    "ge-range",
    "scene-bounds",
    "ge-frame",
    "layout-metrics",
    "installation",
    "interferences",
    "reference-budget",
    "wall-cuts",
    "support-sensitivity",
    "reference-loads",
    "scene",
    "cutting"
  ];

  public static function main():Void {
    var args = std.process.Environment.arguments();
    if (args.length > 0 && !args[0].startsWith("--")) {
      if (PART_SUBCOMMANDS.indexOf(args[0]) >= 0) {
        HobberPartTests.main();
        return;
      }
      if (HOBBER_SUBCOMMANDS.indexOf(args[0]) >= 0) {
        FlexsplineHobberChecks.main();
        return;
      }
    }
    var everything = Shards.run([
      {name: "CacheGateTests", run: CacheGateTests.main},
      {name: "FeaturePartEquivalence", run: FeaturePartEquivalence.main},
      {name: "HobberPartTests", run: HobberPartTests.main},
      {name: "FlexsplineHobberChecks", run: FlexsplineHobberChecks.main, weight: 3.0},
      {name: "HobberAccuracyChecks", run: HobberAccuracyChecks.main, weight: 2.0},
      {name: "HobberFrameChecks", run: HobberFrameChecks.main, weight: 2.0},
      {name: "HobberEnclosureChecks", run: HobberEnclosureChecks.main, weight: 2.0}
    ]);
    if (everything) println("Flexspline hobber tests passed");
  }
}
