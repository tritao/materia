import materia.arch.Plan;
import materia.arch.Preview;
import materia.arch.RoomResize;
import std.text.StringBuilder;

class Main {
  static function grid(n:Int):String {
    final text = StringBuilder();
    text.append('Building "Grid" #1 {
      exterior = "e0" partition = "e1"
      assembly "Envelope" #e0 { layer "Exterior" #e01 { thickness = 300mm } }
      assembly "Partition" #e1 { layer "Interior" #e11 { thickness = 120mm } }
      level "Ground" #10 { elevation = 0m height = 3m slab = 200mm
');
    for (y in 0...n) {
      for (x in 0...n) {
        final id = y * n + x;
        text.append('space "Room $id" #a$id { use = "office" x = ${x * 4000}mm y = ${y * 3000}mm width = 4m depth = 3m }\n');
      }
    }
    text.append("}}");
    return text.toString();
  }

  static function median(samples:Array<Float>):Float {
    samples.sort((a, b) -> std.Comparison.compare(a, b));
    return Math.fround(samples[2] * 1000000) / 1000;
  }

  static function accepted(step:String, result:Result<Plan, String>):Plan return switch result {
    case Ok(plan): plan;
    case Err(error): throw Exception('Benchmark $step failed: $error');
  };

  static function run(n:Int):Void {
    final source = grid(n);
    final load = [];
    final cold = [];
    final warm = [];
    final preview = [];
    final reload = [];
    var count = 0;
    for (_ in 0...5) {
      final start = std.time.Clock.unixTime();
      final plan = accepted("load", Plan.load(source));
      final loaded = std.time.Clock.unixTime();
      final area = plan.usableAreaM2();
      final measured = std.time.Clock.unixTime();
      final cached = plan.usableAreaM2();
      final ready = std.time.Clock.unixTime();
      final next = accepted("resize", RoomResize.moveBoundary(plan, "a0", East, 4100));
      final end = std.time.Clock.unixTime();
      final rebuilt = accepted("reload", Plan.load(next.binding.document.source));
      reload.push(std.time.Clock.unixTime() - end);
      if (Preview.svg(next) != Preview.svg(rebuilt) || next.usableAreaM2() != rebuilt.usableAreaM2())
        throw Exception("Incremental result differs from full resolution");
      final level = plan.levels[0];
      count = level.spaces.length + level.walls.length + level.slabs.length;
      final rooms = next.levels[0].spaces;
      if (level.spaces.length != n * n || cached != area || area <= 0 || plan.binding.document.source != source
        || level.spaces[0].width != 4000 || rooms[0].width != 4100 || rooms[1].x != 4100 || rooms[1].east() != 8000) {
        throw Exception("Invalid benchmark geometry");
      }
      load.push(loaded - start);
      cold.push(measured - loaded);
      warm.push(ready - measured);
      preview.push(end - ready);
    }
    println('$n x $n | $count | ${median(load)} | ${median(cold)} | ${median(warm)} | ${median(preview)} | ${median(reload)}');
  }

  static function main():Void {
    final output = std.process.Environment.variable("ARCHKIT_GRID_OUTPUT");
    if (output != null) {
      if (std.fs.Files.create(output, std.bytes.Bytes.ofString(grid(20))) is Err(error)) {
        throw Exception('Could not create $output: ${error.describe()}');
      }
      return;
    }
    println("Grid | Elements | Load ms | Cold area ms | Cached area ms | Divider preview ms | Full reload ms");
    for (n in [5, 10, 20]) run(n);
  }
}
