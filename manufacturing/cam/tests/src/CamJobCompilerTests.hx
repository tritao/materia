import CadKit;
import materia.cam.CamJobCompiler;
import materia.cam.CamToolCatalog;
import materia.cnc.CncController;
import materia.cnc.CncWriter;
import materia.jobs.MachiningJobExtension;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import std.Result;
import std.fs.Files;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.CutterZone;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.ToolpathOp;

class CamJobCompilerTests {
  static inline final FIXTURES:String = "fixtures";
  static inline final ROUTER_JOB:String = "../../../machines/cnc-router/jobs/mount-plate.job.hxon";

  @:threadScoped("assertion count of this test run")
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    catalog();
    withoutLeaks("part job", partJob);
    withoutLeaks("cutter profiles", cutterProfiles);
    withoutLeaks("fixture collision", fixtureCollision);
    withoutLeaks("part errors", partErrors);
    withoutLeaks("legacy job", legacyJob);
    withoutLeaks("flipped setups", flippedSetups);
    withoutLeaks("indexed setup", indexedSetup);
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

  /** The highest point and widest radius of one zone of a tool's shape, and where the zone starts; millimetres. */
  static function zone(profile:CutterProfile, wanted:CutterZone):{bottom:Float, top:Float, radius:Float} {
    var bottom = Math.POSITIVE_INFINITY;
    var top = 0.0;
    var radius = 0.0;
    for (segment in profile.segments) {
      if (CutterProfile.zoneOf(segment) != wanted) continue;
      final start = CutterProfile.startOf(segment);
      final end = CutterProfile.endOf(segment);
      bottom = Math.min(bottom, start.z * 1000);
      top = Math.max(top, end.z * 1000);
      radius = Math.max(radius, end.r * 1000);
    }
    return {bottom: bottom, top: top, radius: radius};
  }

  static function checkZone(profile:CutterProfile, wanted:CutterZone, bottom:Float, top:Float, radius:Float,
      label:String):Void {
    final got = zone(profile, wanted);
    check(Math.abs(got.bottom - bottom) < 1e-6 && Math.abs(got.top - top) < 1e-6
      && Math.abs(got.radius - radius) < 1e-6,
      '$label: expected $bottom..$top r$radius, got ${got.bottom}..${got.top} r${got.radius}');
  }

  /** The recess plate with 8 mm flutes on its mill and an outline shallow enough for them. */
  static function shortFlutes(typeLine:String):MachiningJobAttachment {
    return load('$FIXTURES/recess-plate.job.hxon', source -> source.replace('catalog = "endmill-6mm-3fl-carbide"',
      'catalog = "endmill-6mm-3fl-carbide" flute_length = 8mm $typeLine')
      .replace('side = "outside"', 'side = "outside" depth = 6mm'));
  }

  static function compiledTool(typeLine:String):CutterProfile {
    final compiled = require(CamJobCompiler.compile(shortFlutes(typeLine)), "compile");
    return compiled.program.tools.tool(1).cutter ?? throw "CamJobCompilerTests: the mill has no shape";
  }

  static function cutterProfiles():Void {
    // The outline cuts 12 mm deep, past 8 mm flutes.
    final deep = load('$FIXTURES/recess-plate.job.hxon', source -> source.replace('catalog = "endmill-6mm-3fl-carbide"',
      'catalog = "endmill-6mm-3fl-carbide" flute_length = 8mm'));
    switch CamJobCompiler.compile(deep) {
      case Ok(_):
        check(false, "a cut past the flutes is rejected");
      case Err(message):
        check(message.contains("exceeds flute length"), 'the reach is named: $message');
    }
    final compiled = require(CamJobCompiler.compile(shortFlutes("")), "compile");
    final mill = compiled.program.tools.tool(1).cutter ?? throw "CamJobCompilerTests: the mill has no shape";
    checkZone(mill, Cutting, 0, 8, 3, "flat flutes");
    checkZone(mill, Shank, 8, 23, 3, "flat shank");
    checkZone(mill, Holder, 23, 63, 12, "flat holder");
    // In the 12 mm stock the shank of these flutes starts where a deeper cut would still be in material.
    check(zone(mill, Shank).bottom < 12, "short flutes bring the shank within the stock depth");

    final drill = compiled.program.tools.tool(2).cutter ?? throw "CamJobCompilerTests: the drill has no shape";
    final tip = 2.75 / Math.tan(59 * Math.PI / 180);
    check(Math.abs(CutterProfile.endOf(drill.segments[0]).z * 1000 - tip) < 1e-6, "drill has a 118 degree point");
    check(zone(drill, Shank).radius == zone(drill, Cutting).radius && zone(drill, Holder).radius == 12,
      "drill has a shank and holder");

    final ball = compiledTool('tool_type = "ball"');
    check(ball.segments[0].match(Arc(_, _, _, _, _, _, _)), "ball nose has a round tip");
    checkZone(ball, Cutting, 0, 8, 3, "ball flutes");
    final chamfer = compiledTool('tool_type = "chamfer"');
    check(Math.abs(CutterProfile.endOf(chamfer.segments[0]).z * 1000 - 3) < 1e-6, "chamfer has a 90 degree tip");
    checkZone(chamfer, Holder, 23, 63, 12, "chamfer holder");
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

  static function flippedSetups():Void {
    final job = load('$FIXTURES/flip-plate.job.hxon');
    check(job.setups.length == 2 && job.setup?.id == "op1", "both setups are declared, the first is primary");
    final compiled = require(CamJobCompiler.compile(job), "compile");
    check(compiled.setups.length == 2 && compiled.operations.length == 2, "both setups compile");
    final under = compiled.setups[1];
    check(under.setupId == "op2" && under.workOffset == "G55" && under.orientation == "bottom", "Op2 is the flip");
    for (result in compiled.setups) {
      check(result.cycleTimeSeconds > 0 && !result.turning, '${result.setupId} has a cycle time');
      check(result.program.ops.exists(op -> op.match(Move(Cut, _, _, _, _))), '${result.setupId} cuts');
    }
    check(Math.abs(compiled.operations[0].depthMm - 4.0) < 1e-6, "top pocket depth");
    check(Math.abs(compiled.operations[1].depthMm - 3.0) < 1e-6, "underside pocket depth");
    // Turned about X, the underside pocket at (18, 10) lies at (18, -10) of the flipped work zero.
    var cuts = 0;
    var deepest = 0.0;
    for (op in under.program.ops) {
      if (op is Move(Cut, Line(_, to), _, _, _)) {
        cuts++;
        deepest = Math.min(deepest, to.z);
        check(to.x >= 0.011 - 1e-9 && to.x <= 0.025 + 1e-9 && to.y >= -0.017 - 1e-9 && to.y <= -0.003 + 1e-9,
          'Op2 cuts inside the underside pocket: ${to.x}, ${to.y}');
      }
    }
    check(cuts > 0 && Math.abs(deepest + 0.003) < 1e-9, 'Op2 reaches the pocket floor, got $deepest');
    check(compiled.program.ops.count(op -> op.match(ProgramStop(_))) == 1, "one stop to flip the part");
    check(compiled.program.ops.count(op -> op.match(End(_))) == 1, "one end");
    check(compiled.program.setups.length == 2, "the combined program has both offsets");
    final gcode = CncWriter.write(compiled.program, CncController());
    check(gcode.contains("G54") && gcode.contains("M0") && gcode.contains("G55"), "combined G-code");
    check(CncWriter.write(under.program, CncController()).contains("G55"), "Op2 posts alone");
  }

  static function indexedSetup():Void {
    final job = load('$FIXTURES/indexed-block.job.hxon');
    final compiled = require(CamJobCompiler.compile(job), "compile");
    check(compiled.setups.length == 2, "both setups compile");
    final side = compiled.setups[1];
    check(side.indexAxis == "A" && side.indexAngleDeg == 90 && side.workOffset == "G55", "indexed setup");
    var indexed = false;
    for (op in side.program.ops) {
      if (op is PositionJoint("A", angle, _)) indexed = indexed || Math.abs(angle - Math.PI / 2) < 1e-12;
    }
    check(indexed, "indexes A to 90 degrees");
    check(Math.abs(compiled.operations[1].depthMm - 8.0) < 1e-6,
      'the side hole keeps its depth, got ${compiled.operations[1].depthMm}');
    final holes = compiled.operations[1].holes;
    check(holes.length == 1 && Math.abs(holes[0].x - 0.015) < 1e-7 && Math.abs(holes[0].y) < 1e-7,
      'the side hole is under the spindle: $holes');
    final controller = CncController();
    controller.setRotaryAxis("A");
    final gcode = CncWriter.write(compiled.program, controller);
    check(gcode.contains("G55") && gcode.contains("G0 A90") && gcode.contains("G0 A0"), "indexed G-code");
    check(!gcode.contains("M0\n"), "indexing needs no operator stop");
  }
}
