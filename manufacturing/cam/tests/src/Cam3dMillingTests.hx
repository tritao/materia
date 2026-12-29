import CadKit;
import materia.cam.CamJobCompiler;
import materia.cam.CamJobCompiler.CamCompiledJob;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncPost;
import materia.cnc.CncPost.CncPostDialect;
import materia.jobs.MachiningJobExtension;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.ToolpathOp;
import std.Result;
import std.fs.Files;

/** 3D operations of a `.job.hxon`: waterline roughing and finishing, and parallel passes over a surface. */
class Cam3dMillingTests {
  static inline final BOSS:String = "fixtures/capped-boss.job.hxon";
  static inline final RIDGE:String = "fixtures/ridge.job.hxon";

  @:threadScoped("assertion count of this test run")
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    withoutLeaks("waterline job", waterline);
    withoutLeaks("surface job", surface);
    withoutLeaks("3D job errors", errors);
    return assertions;
  }

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw 'Cam3dMillingTests: $message';
  }

  static function withoutLeaks(label:String, body:() -> Void):Void {
    final before = CadKit.resourceCountsGetChecked();
    body();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(),
      '$label leaked shapes (${before.get_shapeCount()} -> ${after.get_shapeCount()})');
    check(after.get_meshCount() == before.get_meshCount(), '$label leaked meshes');
    check(after.get_operationCount() == before.get_operationCount(), '$label leaked operations');
  }

  static function require<T, E>(result:Result<T, E>, label:String):T return switch result {
    case Ok(value): value;
    case Err(error): throw 'Cam3dMillingTests: $label: $error';
  };

  static function load(path:String, ?edit:(String) -> String):MachiningJobAttachment {
    var source = require(Files.readText(path), path);
    if (edit != null) source = edit(source);
    final payload = require(MachiningJobExtension.documentKind().buildAttachmentPayload(path, source, null), path);
    return payload as? MachiningJobAttachment ?? throw 'No machining job in $path';
  }

  /** Points along the cutting moves of one operation, work millimetres. */
  static function cutPoints(compiled:CamCompiledJob, operation:String):Array<Vec3> {
    final points:Array<Vec3> = [];
    for (op in compiled.program.ops) {
      if (op is Move(kind, geometry, _, _, provenance)) {
        if (kind != MoveKind.Cut || provenance.featureRef != operation) continue;
        final length = GeometryTools.length(geometry);
        for (i in 0...9) {
          final p = GeometryTools.pointAt(geometry, length * i / 8);
          points.push(Vec3(p.x * 1000, p.y * 1000, p.z * 1000));
        }
      }
    }
    return points;
  }

  static function posts(compiled:CamCompiledJob):Void {
    final text = CncPost.write(compiled.program, CncPostDialect.LinuxCnc);
    final controller = CncController(materia.cnc.CncDialect.LinuxCnc, compiled.program.tools);
    final stock = compiled.setup.stock ?? throw "Cam3dMillingTests: no stock";
    final read = CncCompiler.compileDetailed(text, controller, Vec3(0, 0, stock.safeZ));
    check(read.diagnostics.length == 0, 'the posted program reads back: ${read.diagnostics}');
  }

  static function waterline():Void {
    final compiled = require(CamJobCompiler.compile(load(BOSS)), "compile boss");
    check(compiled.operations.length == 2, "both waterline operations compile");
    // The cap's shadow keeps a 3 mm cutter this far from the axis, plus the allowance of each operation.
    for (expected in [{id: "op_rough", radius: 17.25}, {id: "op_finish", radius: 17.0}]) {
      final points = cutPoints(compiled, expected.id);
      final levels:Array<Float> = [];
      var nearest = Math.POSITIVE_INFINITY;
      // At levels the clamp stands more than the 20 mm stick-out above, and at the others.
      var held = Math.POSITIVE_INFINITY;
      var clear = Math.POSITIVE_INFINITY;
      for (p in points) {
        if (!levels.exists(z -> Math.abs(z - p.z) < 1e-6)) levels.push(p.z);
        nearest = Math.min(nearest, Math.sqrt(p.x * p.x + p.y * p.y));
        final dx = Math.max(0, Math.max(-34 - p.x, p.x + 30));
        final dy = Math.max(0, Math.abs(p.y) - 10);
        final distance = Math.sqrt(dx * dx + dy * dy);
        // The clamp's top is 16 mm above work zero.
        if (p.z + 20 < 16 - 1e-6) held = Math.min(held, distance);
        else clear = Math.min(clear, distance);
      }
      levels.sort((a, b) -> std.Comparison.compare(b, a));
      check(levels.length == 4, '${expected.id} cuts four levels: $levels');
      for (i in 0...levels.length)
        check(Math.abs(levels[i] - [-4.0, -8.0, -12.0, -14.0][i]) < 1e-6, '${expected.id} level $i: ${levels[i]}');
      check(Math.abs(nearest - expected.radius) < 0.01, '${expected.id} keeps its allowance off the cap: $nearest');
      check(held >= 12.0, '${expected.id} keeps the holder off the clamp: $held');
      check(clear >= 3.0, '${expected.id} keeps the cutter off the clamp: $clear');
    }
    for (summary in compiled.operations) {
      check(Math.abs(summary.depthMm - 14) < 1e-6, '${summary.id} reaches the part floor: ${summary.depthMm}');
      check(summary.cycleTimeSeconds > 0 && summary.peakForceN > 0 && summary.peakPowerW > 0,
        '${summary.id} has estimates');
    }
    posts(compiled);

    final bounded = load(BOSS,
      source -> source.replace("stepdown = 4mm }", "stepdown = 4mm z_start = 10mm z_end = 6mm }"));
    final part = require(CamJobCompiler.compile(bounded), "compile bounded");
    for (summary in part.operations) check(Math.abs(summary.depthMm - 8) < 1e-6, "z_end bounds the levels");
  }

  /** Height of the ridge part under (x, y), millimetres, over its footprint. */
  static function ridge(y:Float):Float return Math.abs(y) < 5 ? 10 + Math.sqrt(25 - y * y) : 10;

  /** The tip height of a 3 mm ball resting on the ridge at `y`. */
  static function rest(y:Float):Float {
    var centre = Math.abs(y) < 8 ? 10 + Math.sqrt(64 - y * y) : 10.0;
    centre = Math.max(centre, 13);
    return centre - 3;
  }

  static function surface():Void {
    final job = load(RIDGE);
    final compiled = require(CamJobCompiler.compile(job), "compile ridge");
    final points = cutPoints(compiled, "op_surface");
    var crest = Math.NEGATIVE_INFINITY;
    var lowest = Math.POSITIVE_INFINITY;
    var worst = 0.0;
    var over = 0;
    final offsets:Array<Float> = [];
    for (p in points) {
      final z = p.z + 16;
      crest = Math.max(crest, z);
      lowest = Math.min(lowest, z);
      if (Math.abs(p.x) <= 20 && Math.abs(p.y) <= 20) {
        over++;
        worst = Math.max(worst, Math.abs(z - rest(p.y)));
        check(z >= ridge(p.y) - 0.02, 'the tip gouges at (${p.x}, ${p.y}): $z');
      }
      // Passes run at 45 degrees: their offsets across that direction are the pass lines.
      final offset = (p.y - p.x) * Math.sqrt(0.5);
      if (!offsets.exists(other -> Math.abs(other - offset) < 0.01)) offsets.push(offset);
    }
    check(over > 1000, 'the passes cover the part: $over points');
    check(worst < 0.05, 'the tip rests on the surface: $worst mm off');
    check(Math.abs(crest - 15) < 0.02, 'the passes climb the crest: $crest');
    check(lowest >= -1e-6, 'the tip stays above the part floor: $lowest');
    offsets.sort((a, b) -> std.Comparison.compare(a, b));
    // A 0.05 mm cusp on a 3 mm ball allows 1.0909 mm between passes.
    final allowed = 2 * Math.sqrt(2 * 3 * 0.05 - 0.05 * 0.05);
    var spacing = Math.POSITIVE_INFINITY;
    var widest = 0.0;
    for (i in 2...offsets.length - 1) {
      spacing = Math.min(spacing, offsets[i] - offsets[i - 1]);
      widest = Math.max(widest, offsets[i] - offsets[i - 1]);
    }
    check(widest <= allowed + 1e-3 && spacing > allowed - 0.03, 'scallop spacing: $spacing..$widest of $allowed');
    check(compiled.operations[0].cycleTimeSeconds > 0 && compiled.operations[0].peakForceN > 0, "estimates");
    posts(compiled);

    final left = load(RIDGE, source -> source.replace("angle = 45deg",
      "angle = 90deg allowance = 0.5mm bounds_x = 10mm bounds_y = 30mm"));
    for (p in cutPoints(require(CamJobCompiler.compile(left), "compile allowance"), "op_surface")) {
      check(Math.abs(p.x) <= 5 + 1e-6 && Math.abs(p.y) <= 15 + 1e-6, "passes stay within the bounds");
      check(Math.abs(p.z + 16 - rest(p.y) - 0.5) < 0.05, 'the allowance is left on: ${p.z + 16} at ${p.y}');
    }

    final clamped = load(RIDGE, source -> source.replace("safe_z = 5mm",
      'safe_z = 5mm\n    fixture "Clamp" { x = [-30mm, -24mm] y = [-8mm, 8mm] z = [0mm, 12mm] }'));
    for (p in cutPoints(require(CamJobCompiler.compile(clamped), "compile clamped"), "op_surface")) {
      final dx = Math.max(0, Math.max(-30 - p.x, p.x + 24));
      final dy = Math.max(0, Math.abs(p.y) - 8);
      check(Math.max(dx, dy) >= 3, 'the passes keep off the clamp: (${p.x}, ${p.y})');
    }
  }

  static function refused(path:String, from:String, to:String, reason:String):Void {
    final source = require(Files.readText(path), path);
    check(source.contains(from), 'the fixture has "$from"');
    final payload = MachiningJobExtension.documentKind()
      .buildAttachmentPayload(path, source.replace(from, to), null);
    final result = switch payload {
      case Ok(value): CamJobCompiler.compile(value as? MachiningJobAttachment ?? throw "no job");
      case Err(message): Err(message);
    };
    switch result {
      case Ok(_): check(false, 'refused: $reason');
      case Err(message): check(message.contains(reason), 'expected "$reason", got: $message');
    }
  }

  static function errors():Void {
    refused(RIDGE, "scallop = 0.05mm", "depth = 2mm", "not depth");
    refused(RIDGE, "scallop = 0.05mm", "scallop = 0mm", "scallop must be positive");
    refused(RIDGE, "ballnose-6mm-2fl-carbide", "endmill-6mm-3fl-carbide", "scallop needs a ball-nose tool");
    refused(RIDGE, "ballnose-6mm-2fl-carbide", "drill-5.5mm-carbide", "cannot do surface_parallel");
    refused(BOSS, "stepdown = 4mm }", "angle = 45deg }", "surface_parallel operations only");
    refused(BOSS, "stepdown = 4mm }", "bounds_x = 10mm }", "no face, feature or bounds");
  }
}
