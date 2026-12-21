import std.test.Shards;

/** Sharded tool-service check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class ToolServiceRunner {
  public static function main():Void {
    Shards.run([
      {name: "ToolServiceChecks", run: ToolServiceChecks.main},
      {name: "FairinoAdapterPreview", run: FairinoAdapterPreview.main},
      {name: "ToolServicePreview", run: ToolServicePreview.main}
    ]);
  }
}
