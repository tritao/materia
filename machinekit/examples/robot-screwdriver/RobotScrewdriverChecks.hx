import std.test.Shards;

/** Sharded robot-screwdriver check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class RobotScrewdriverChecks {
  public static function main():Void {
    Shards.run([
      {name: "ScrewdrivingAssemblyPreview", run: ScrewdrivingAssemblyPreview.main},
      {name: "ScrewdrivingPreview", run: ScrewdrivingPreview.main},
      {name: "ThreadDrawingPreview", run: ThreadDrawingPreview.main},
      {name: "ScrewdrivingOnePreview", run: ScrewdrivingOnePreview.main},
      {name: "FasteningPreview", run: FasteningPreview.main},
      {name: "ThreadPreview", run: ThreadPreview.main},
      {name: "PickPlaceFastenPreview", run: PickPlaceFastenPreview.main}
    ]);
  }
}
