import CadKit;
import materia.cam.CamJobCompiler;
import materia.cam.CamToolCatalog;
import materia.cnc.CncController;
import materia.cnc.CncLatheWriter;
import materia.cnc.CncWriter;
import materia.jobs.MachiningJobExtension;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.ToolpathOp;
import std.Result;
import std.fs.Files;

/** Turning a revolved shaft: its exact silhouette, gouge-free roughing and the lathe post. */
class CamTurningTests {
  static inline final FIXTURES:String = "fixtures";

  @:threadScoped("assertion count of this test run")
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    final before = CadKit.resourceCountsGetChecked();
    catalog();
    shaft();
    refusals();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(),
      'turning leaked shapes (${before.get_shapeCount()} -> ${after.get_shapeCount()})');
    check(after.get_meshCount() == before.get_meshCount(), "turning leaked meshes");
    check(after.get_operationCount() == before.get_operationCount(), "turning leaked operations");
    return assertions;
  }

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw 'CamTurningTests: $message';
  }

  static function require<T, E>(result:Result<T, E>, label:String):T return switch result {
    case Ok(value): value;
    case Err(error): throw 'CamTurningTests: $label: $error';
  };

  static function load(path:String, ?edit:(String) -> String):MachiningJobAttachment {
    var source = require(Files.readText(path), path);
    if (edit != null) source = edit(source);
    final payload = require(MachiningJobExtension.documentKind().buildAttachmentPayload(path, source, null), path);
    return payload as? MachiningJobAttachment ?? throw 'No machining job in $path';
  }

  static function catalog():Void {
    check(CamToolCatalog.all().length == 28, 'catalog has 28 tools, got ${CamToolCatalog.all().length}');
    for (id in ["cnmg-80-rough", "dnmg-55-finish", "grooving-3mm", "boring-bar-12mm", "threading-60deg"]) {
      final tool = CamToolCatalog.lookup(id) ?? throw 'missing $id';
      check(CamToolCatalog.isTurning(tool.type), '$id is a lathe tool');
      final slow = require(CamToolCatalog.recommendTurning(tool, "aluminium", 100), id);
      final fast = require(CamToolCatalog.recommendTurning(tool, "aluminium", 20), id);
      check(fast.rpm > slow.rpm, '$id spins faster on a smaller diameter');
      check(Math.abs(fast.feedMmPerMin - fast.rpm * fast.chipLoadMm) < 0.1, '$id feeds per revolution');
    }
    final insert = CamToolCatalog.lookup("grooving-3mm") ?? throw "missing grooving insert";
    check(insert.diameter == 3.0, "the grooving insert is 3 mm wide");
  }

  /** The shaft's outer radius at work Z, the larger one on a shoulder; millimetres. */
  static function partRadius(z:Float):Float {
    var radius = 0.0;
    for (run in [[-11.0, 0.0, 12.0], [-15.0, -11.0, 10.0], [-40.0, -15.0, 16.0], [-60.0, -40.0, 20.0]]) {
      if (z >= run[0] - 1e-9 && z <= run[1] + 1e-9) radius = Math.max(radius, run[2]);
    }
    return radius;
  }

  static function shaft():Void {
    final job = load('$FIXTURES/stepped-shaft.job.hxon');
    check(job.stock.x == 44 && job.stock.y == 44 && job.stock.z == 62, "round stock gives its envelope");
    check(job.explicit().isErr(), "a turning job has no explicit form");
    final compiled = require(CamJobCompiler.compile(job), "compile");
    check(compiled.setups.length == 1 && compiled.setups[0].turning, "one turning setup");
    check(compiled.operations.length == 6, "all turning operations compile");
    for (op in compiled.operations) {
      check(op.cycleTimeSeconds > 0 && op.peakForceN > 0 && op.peakPowerW > 0, '${op.id} has estimates');
    }
    check(compiled.totalCycleTimeSeconds > 0, "cycle time");
    check(Math.abs(compiled.operations[0].depthMm - 2.0) < 1e-6, "facing takes the stock off the front");
    check(Math.abs(compiled.operations[3].depthMm - 2.0) < 1e-6,
      'the groove is 2 mm below its rim, got ${compiled.operations[3].depthMm}');
    check(Math.abs(compiled.operations[5].depthMm - 0.6134 * 1.5) < 1e-6, "metric thread depth");

    var roughPoints = 0;
    var deepestRough = 100.0;
    final finishPoints:Array<Array<Float>> = [];
    var grooveFloor = 100.0;
    var boreWidest = 0.0;
    var boreDeepest = 0.0;
    var counterboreDeepest = 0.0;
    var threadRoot = 100.0;
    var threadPasses = 0;
    var threading = false;
    for (op in compiled.program.ops) {
      switch op {
        case FeedPerRevolution(_, _, distance, _):
          threading = distance > 0;
          if (threading) check(Math.abs(distance - 0.0015) < 1e-12, "thread pitch is recorded");
        case Move(kind, Line(from, to), _, _, span):
          check(from.y == 0 && to.y == 0, "turning stays in the XZ plane");
          final id = span.featureRef ?? "";
          final radius = to.x * 1000;
          final z = to.z * 1000;
          if (id == "rough") {
            // The approach from the park and every pass, sampled along its length.
            for (i in 0...33) {
              final r = (from.x + (to.x - from.x) * i / 32) * 1000;
              final at = (from.z + (to.z - from.z) * i / 32) * 1000;
              roughPoints++;
              if (partRadius(at) > 0 && r < partRadius(at) + 0.25 - 1e-6) {
                check(false, 'roughing gouges at r=$r z=$at (part ${partRadius(at)})');
              }
            }
            if (kind == MoveKind.Cut) deepestRough = Math.min(deepestRough, radius);
          }
          if (id == "finish" && kind == MoveKind.Cut) finishPoints.push([radius, z]);
          if (id == "relief" && kind == MoveKind.Cut) grooveFloor = Math.min(grooveFloor, radius);
          if (id == "bore" && kind == MoveKind.Cut) {
            boreWidest = Math.max(boreWidest, radius);
            boreDeepest = Math.min(boreDeepest, z);
            if (radius > 7 + 1e-6) counterboreDeepest = Math.min(counterboreDeepest, z);
          }
          if (threading) {
            threadPasses++;
            threadRoot = Math.min(threadRoot, radius);
            check(Math.abs(z + 13.0) < 1e-6 || Math.abs(z + 12.5) < 1e-6, 'thread runs out into the groove, z=$z');
          }
        case _:
      }
    }
    check(roughPoints > 100 && Math.abs(deepestRough - 12.25) < 1e-6,
      'roughing stops at the allowance, got $deepestRough');
    // The extracted silhouette, followed exactly with the groove bridged.
    final contour = [
      [12.0, 0.0], [12.0, -15.0], [16.0, -15.0], [16.0, -40.0], [20.0, -40.0], [20.0, -60.0]
    ];
    check(finishPoints.length == contour.length, 'finishing contour has ${finishPoints.length} points');
    for (i in 0...contour.length) {
      check(Math.abs(finishPoints[i][0] - contour[i][0]) < 1e-6 && Math.abs(finishPoints[i][1] - contour[i][1]) < 1e-6,
        'finish point $i is ${finishPoints[i]}');
    }
    check(Math.abs(grooveFloor - 10.0) < 1e-6, 'groove floor, got $grooveFloor');
    check(Math.abs(boreWidest - 8.0) < 1e-6 && Math.abs(boreDeepest + 25.0) < 1e-6, "bore profile");
    check(Math.abs(counterboreDeepest + 10.0) < 1e-6, 'counterbore stops at its step, got $counterboreDeepest');
    check(threadPasses >= 8 && Math.abs(threadRoot - (12 - 0.6134 * 1.5)) < 1e-6, 'thread root $threadRoot');

    final gcode = CncLatheWriter.write(compiled.program);
    check(gcode.startsWith("G18 G21 G90 G94\nG7\n"), "lathe header, diameter mode");
    check(gcode.contains("G54") && gcode.contains("T0101 M6") && gcode.contains("T0505 M6"), "offset and turret");
    check(gcode.contains("G97 S") && gcode.contains("G0 ") && gcode.contains("G1 "), "spindle and moves");
    check(gcode.contains(" K1.5\n") && gcode.contains("G33 X"), "synchronized threading");
    check(gcode.contains("G1 X24 Z-15 F"), "X is written as a diameter");
    check(gcode.endsWith("M5\nM2\n"), "footer");
    final radial = CncLatheWriter.write(compiled.program, {diameterMode: false});
    check(radial.contains("\nG8\n") && radial.contains("G1 X12 Z-15 F"), "radius mode");
    var refused = false;
    try CncWriter.write(compiled.program, CncController()) catch (_:Exception) refused = true;
    check(refused, "a milling post refuses a lathe program");
  }

  static function refusal(path:String, edit:(String) -> String, expected:String):Void {
    switch CamJobCompiler.compile(load(path, edit)) {
      case Ok(_):
        check(false, 'expected a refusal: $expected');
      case Err(message):
        check(message.contains(expected), 'expected "$expected", got: $message');
    }
  }

  static function refusals():Void {
    final shaft = '$FIXTURES/stepped-shaft.job.hxon';
    refusal(shaft, s -> s.replace("z = [-20mm, -2mm]", "z = [-20mm, 20mm]"), "Chuck Jaws");
    refusal(shaft, s -> s.replace("tool = #t3 }", "tool = #t2 }"), "cannot do groove");
    // A thread needs its diameter turned to size, over its whole length.
    final finish = '  operation "Finish" #finish { kind = "od_finish" tool = #t2 }\n';
    refusal(shaft, s -> s.replace(finish, "").replace("allowance = 0.25mm", "allowance = 2mm"), "not turned to size");
    refusal(shaft, s -> s.replace(finish, "").replace("allowance = 0.25mm", "z_end = -5mm"), "not turned to size");
    refusal(shaft, s -> s.replace("diameter = 44mm", "diameter = 30mm"), "smaller than the part");
    refusal(shaft, s -> s.replace('part = "stepped-shaft.part.hxon"', 'part = "flip-plate.part.hxon#Plate"'),
      "not turnable");
    final unpitched = require(Files.readText(shaft), shaft).replace(" pitch = 1.5mm", "");
    check(MachiningJobExtension.documentKind().buildAttachmentPayload(shaft, unpitched, null).isErr(),
      "a thread needs a pitch");
  }
}
