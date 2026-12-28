import CadKit;
import camkit.CamJobCompiler;
import camkit.CamToolCatalog;
import componentkit.extensions.MachiningJobExtension;
import componentkit.extensions.MachiningJobExtension.MachiningJobAttachment;
import std.Result;
import std.fs.Files;
import toolpathkit.path.MoveKind;
import toolpathkit.path.ToolpathOp;

class CamJobCompilerTests {
  static inline final FIXTURES:String = "fixtures";
  static inline final ROUTER_JOB:String = "../../../machines/cnc-router/jobs/mount-plate.job.hxon";

  @:threadScoped("assertion count of this test run")
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    catalog();
    withoutLeaks("part job", partJob);
    withoutLeaks("fixture collision", fixtureCollision);
    withoutLeaks("part errors", partErrors);
    withoutLeaks("legacy job", legacyJob);
    return assertions;
  }

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw 'CamJobCompilerTests: $message';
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

  static function load(path:String, ?edit:(String) -> String):MachiningJobAttachment {
    var source = read(path);
    if (edit != null) source = edit(source);
    final payload = require(MachiningJobExtension.documentKind().buildAttachmentPayload(path, source, null), path);
    return payload as? MachiningJobAttachment ?? throw 'No machining job in $path';
  }

  static function require<T, E>(result:Result<T, E>, label:String):T return switch result {
    case Ok(value): value;
    case Err(error): throw 'CamJobCompilerTests: $label: $error';
  };

  static function read(path:String):String return require(Files.readText(path), path);

  static function catalog():Void {
    final tools = CamToolCatalog.all();
    check(tools.length >= 18, "catalog embeds the standard tools");
    for (tool in tools) check(CamToolCatalog.lookup(tool.id) != null, 'catalog finds ${tool.id}');
    check(CamToolCatalog.lookup("no-such-tool") == null, "unknown catalog tool");
    final mill = CamToolCatalog.lookup("endmill-6mm-3fl-carbide") ?? throw "missing 6 mm mill";
    check(mill.diameter == 6.0 && mill.flutes == 3 && mill.fluteLength == 20.0, "catalog dimensions are millimetres");
    final aluminium = require(CamToolCatalog.recommendCut(mill, "aluminium"), "aluminium");
    final stainless = require(CamToolCatalog.recommendCut(mill, "stainless-304"), "stainless");
    check(aluminium.rpm > stainless.rpm, "aluminium spins faster than stainless");
    check(aluminium.surfaceSpeedMPerMin > stainless.surfaceSpeedMPerMin, "aluminium takes a higher surface speed");
    check(aluminium.feedMmPerMin > stainless.feedMmPerMin, "aluminium feeds faster");
    check(aluminium.specificCuttingForceNPerMm2 == 800, "material cutting force is used");
    check(CamToolCatalog.recommendCut(mill, "unobtainium").isErr(), "unknown material is refused");
  }

  static function partJob():Void {
    final job = load('$FIXTURES/recess-plate.job.hxon');
    check(job.explicit().isErr(), "a CAM-resolved job has no explicit form");
    final compiled = require(CamJobCompiler.compile(job), "compile");
    check(compiled.materialId == "aluminium", "stock material resolves");
    check(compiled.operations.length == 3, "all operations compile");
    final pocket = compiled.operations[0];
    check(Math.abs(pocket.depthMm - 4.0) < 1e-6, 'pocket depth follows the face, got ${pocket.depthMm}');
    final drill = compiled.operations[1];
    check(drill.rpm == 9000, "authored rpm overrides the catalog");
    check(Math.abs(drill.depthMm - 12.0) < 1e-6, 'through holes reach the bottom, got ${drill.depthMm}');
    check(drill.holes.length == 4, 'bolt circle has four holes, got ${drill.holes.length}');
    final offset = 0.035 / Math.sqrt(2.0);
    for (x in [-offset, offset]) {
      for (y in [-offset, offset]) {
        check(drill.holes.exists(h -> Math.abs(h.x - x) < 1e-7 && Math.abs(h.y - y) < 1e-7),
          'missing hole at $x, $y');
      }
    }
    check(Math.abs(compiled.operations[2].depthMm - 12.0) < 1e-6, "profile cuts through the plate");
    var bottomPlunges = 0;
    var deepest = 0.0;
    var highestCut = -1.0;
    var recessCutsNearCentre = false;
    for (op in compiled.program.ops) {
      if (op is Move(kind, Line(from, to), _, _, _)) {
        deepest = Math.min(deepest, to.z);
        // Selected faces are lifted to the stock top: nothing feeds from above the approach clearance.
        if (kind == MoveKind.Cut || kind == MoveKind.Ramp) highestCut = Math.max(highestCut, to.z);
        if (kind == MoveKind.Plunge && Math.abs(to.z + 0.012) < 1e-9 && Math.abs(Math.abs(to.x) - offset) < 1e-7) {
          bottomPlunges++;
        }
        // The pilot hole in the recess floor goes down, so it is no island to steer around.
        if (kind == MoveKind.Cut && Math.abs(to.z + 0.004) < 1e-9 && Math.abs(from.y) < 0.002 && from.x * to.x < 0) {
          recessCutsNearCentre = true;
        }
      }
    }
    check(bottomPlunges >= 4, "each bolt hole is drilled to the bottom");
    check(Math.abs(deepest + 0.012) < 1e-9, "nothing cuts below the stock");
    check(highestCut <= 0.001 + 1e-9, 'cutting starts at the stock top, got $highestCut');
    check(recessCutsNearCentre, "the pocket clears over the pilot hole");
    check(compiled.totalCycleTimeSeconds > 0 && compiled.peakForceN > 0 && compiled.peakPowerW > 0,
      "estimates are non-zero");
    check(compiled.setup.stock != null && compiled.setup.stock.fixtures.length == 1, "fixtures reach the setup");
  }

  static function fixtureCollision():Void {
    final job = load('$FIXTURES/recess-plate.job.hxon',
      source -> source.replace("x = [-85mm, -70mm]", "x = [-70mm, -60mm]"));
    switch CamJobCompiler.compile(job) {
      case Ok(_):
        check(false, "a clamp in the cutting path is rejected");
      case Err(message):
        check(message.contains("Clamp L") && message.contains("op_outline"), 'collision is named: $message');
    }
  }

  static function partErrors():Void {
    final wrongBody = load('$FIXTURES/recess-plate.job.hxon', source -> source.replace("#Plate\"", "#Lid\""));
    check(CamJobCompiler.compile(wrongBody).isErr(), "unknown body is refused");
    final wideDrill = load('$FIXTURES/recess-plate.job.hxon',
      source -> source.replace("drill-5.5mm-carbide", "drill-8.5mm-carbide"));
    check(CamJobCompiler.compile(wideDrill).isErr(), "a drill wider than the hole is refused");
    final noFace = load('$FIXTURES/recess-plate.job.hxon', source -> source.replace("hxon-p1:end", "hxon-p9:end"));
    check(CamJobCompiler.compile(noFace).isErr(), "a missing face is refused");
    // The same part passed in as text, drilling by the pilot hole's own feature.
    final pilot = load('$FIXTURES/recess-plate.job.hxon', source -> source.replace("feature = #h1", "feature = #h2"));
    final part = read('$FIXTURES/recess-plate.part.hxon');
    final compiled = require(CamJobCompiler.compile(pilot, {partSourceOverride: part}), "pilot");
    check(compiled.operations[1].holes.length == 1, "the pilot is one hole");
    check(compiled.warnings.exists(w -> w.contains("undersize")), "a smaller drill is reported");
  }

  static function legacyJob():Void {
    final job = load(ROUTER_JOB);
    check(job.part == null && job.setup == null && job.explicit().isOk(), "legacy job stays fully authored");
    final compiled = require(CamJobCompiler.compile(job), "compile");
    check(compiled.operations.length == 4, "legacy operations compile");
    check(compiled.operations[0].rpm == 16000 && compiled.operations[0].feedMmPerMin == 1200,
      "authored speeds are kept");
    check(compiled.operations[2].holes.length == 4, "legacy bounds give the four-hole pattern");
    check(compiled.operations[2].holes.exists(h -> Math.abs(h.x - 0.02357) < 1e-9 && Math.abs(h.y - 0.02357) < 1e-9),
      "legacy hole spacing");
    check(compiled.totalCycleTimeSeconds > 0 && compiled.peakForceN > 0, "legacy estimates");
  }
}
