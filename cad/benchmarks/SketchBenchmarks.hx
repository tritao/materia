import std.test.Shards;

/** The sketch timing probes; `--only NAME` runs one. */
class SketchBenchmarks {
  static function main():Void {
    Shards.run([
      {name: "SketchEditBenchmark", run: SketchEditBenchmark.main},
      {name: "SketchEditorBenchmark", run: SketchEditorBenchmark.main}
    ]);
  }
}
