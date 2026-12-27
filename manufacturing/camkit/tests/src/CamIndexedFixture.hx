import cadkit.modeling.Part;
import camkit.CamJob;
import camkit.CamWaterline;
import cnckit.CncCompiler;
import cnckit.CncController;
import cnckit.CncWriter;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.path.ToolpathOp;
import toolpathkit.setup.Setup;
import toolpathkit.tool.Tool;

/** Waterline around an overhanging part, then an indexed job with tapping and boring through G55 and the A word. */
class CamIndexedFixture {
  public static function run(check:(Bool, String) -> Void):Void {
    // A Ø20 post under a Ø28 cap: the cap's shadow keeps the cutter off the post's sides below it.
    var post = Part.cylinderSpan(10, 0, 10), cap = Part.cylinderSpan(14, 10, 12);
    var part = Part.fuseAll([post, cap]), stock = Part.box(40, 40, 14, Center, Center, Min);
    var levels = CamWaterline.clear(part.shape, null, stock.shape, 14, [11, 8, 4, 0],
      new CamWaterlineTool(radius: 3, stickout: 20, holderRadius: 8), 2.4, 0.0);
    check(levels.length == 4, "one waterline per level");
    var nearest = Math.POSITIVE_INFINITY, farthest = 0.0;
    for (level in levels) {
      check(level.loops.length > 0 && !level.loops[0].linked, 'level ${level.z} enters from above');
      var lowest = Math.POSITIVE_INFINITY;
      for (loop in level.loops) {
        for (geometry in loop.path) {
          var length = GeometryTools.length(geometry);
          for (i in 0...9) {
            var p = GeometryTools.pointAt(geometry, length * i / 8), r = Math.sqrt(p.x * p.x + p.y * p.y);
            lowest = Math.min(lowest, r);
            farthest = Math.max(farthest, Math.max(Math.abs(p.x), Math.abs(p.y)));
            check(Math.abs(p.z - level.z) < 1e-12, "loops lie on their level");
          }
        }
      }
      check(Math.abs(lowest - 0.017) < 1e-6, 'level ${level.z} keeps the cutter on the cap shadow: ${lowest}');
      nearest = Math.min(nearest, lowest);
    }
    check(Math.abs(farthest - 0.023) < 1e-6, 'outer ring reaches the stock edge: $farthest');
    // Finishing runs the cap's shadow at the cutter radius, clockwise round the outside (climb); a short cutter whose
    // holder would meet the cap gets no lap below it.
    var laps = CamWaterline.finish(part.shape, null, stock.shape, 14, [11, 8, 4, 0], new CamWaterlineTool(radius: 3,
      stickout: 20,
      holderRadius: 8), 0.0);
    for (level in laps) {
      check(level.loops.length == 1, 'one finishing lap at ${level.z}');
      var area = 0.0;
      for (geometry in level.loops[0].path) {
        var length = GeometryTools.length(geometry);
        for (i in 0...8) {
          var a = GeometryTools.pointAt(geometry, length * i / 8),
            b = GeometryTools.pointAt(geometry, length * (i + 1) / 8);
          check(Math.abs(Math.sqrt(a.x * a.x + a.y * a.y) - 0.017) < 1e-6, "finishing lap on the grown shadow");
          area += a.x * b.y - b.x * a.y;
        }
      }
      check(area < 0, "finishing climbs: clockwise round the outside");
      var entry = level.loops[0].entry;
      check(entry != null && Math.abs(Math.sqrt(entry.x * entry.x + entry.y * entry.y) - 0.018) < 1e-9,
        "a lap is entered 1 mm off the wall, outside the part");
    }
    var short = CamWaterline.finish(part.shape, null, stock.shape, 14, [11, 8, 4], new CamWaterlineTool(radius: 3,
      stickout: 2,
      holderRadius: 8), 0.0);
    check(short[0].loops.length == 1 && short[1].loops.length == 0 && short[2].loops.length == 0,
      "the holder keeps a short cutter off the cap");
    // A clamp beside the post: rings keep the cutter and its holder off it, and no finishing lap follows it.
    var clamp = Part.box(6, 40, 30, Center, Center, Min).translated(new cadkit.modeling.Vector(-20, 0, 0));
    var held = CamWaterline.clear(part.shape, clamp.shape, stock.shape, 14, [8, 4], new CamWaterlineTool(radius: 3,
      stickout: 20,
      holderRadius: 8), 2.4, 0.0);
    var lapped = CamWaterline.finish(part.shape, clamp.shape, stock.shape, 14, [8, 4], new CamWaterlineTool(radius: 3,
      stickout: 20,
      holderRadius: 8), 0.0);
    for (level in held.concat(lapped)) {
      for (loop in level.loops) {
        for (geometry in loop.path) {
          var length = GeometryTools.length(geometry);
          for (i in 0...9) {
            var p = GeometryTools.pointAt(geometry, length * i / 8);
            // The clamp stands above the holder at both levels, so the tool centre keeps the holder's 8 mm off its footprint.
            var dx = Math.max(0, Math.max(-0.023 - p.x, p.x + 0.017)), dy = Math.max(0, Math.abs(p.y) - 0.02);
            check(Math.sqrt(dx * dx + dy * dy) >= 0.008 - 1e-6, 'the clamp keeps the holder off: (${p.x}, ${p.y})');
          }
        }
      }
    }
    for (level in lapped) {
      for (loop in level.loops) {
        for (geometry in loop.path) {
          var p = GeometryTools.pointAt(geometry, 0);
          check(Math.abs(Math.sqrt(p.x * p.x + p.y * p.y) - 0.017) < 1e-6, "finishing follows the part only");
        }
      }
    }
    clamp.close();
    for (s in [post, cap, part, stock]) s.close();

    var mill = new Tool(2, 0.08, 0.006, null, null, 0.02),
      tap = new Tool(3, 0.09, 0.003),
      boring = new Tool(4, 0.1, 0.02);
    var holes = [new Vec3(0.0, 0.0, 0.0)];
    var job = new CamJob(0.03, 10000, new Vec3(0, 0, 0.2)).index("A", Math.PI / 2).waterline(levels, mill, 0.05)
      .index("A", Math.PI / 2).tap(holes, tap, -0.006, 0.002, 0.0005, 2000).bore(holes, boring, -0.008, 0.002, 0.003);
    var program = job.finish(new Setup("2", new Vec3(0.1, 0.2, -0.3)));
    var indexes = 0;
    for (op in program.ops) {
      if (op is PositionJoint(_, _, _)) {
        indexes++;
      }
    }
    check(indexes == 1, "an unchanged index is not repeated");
    var controller = new CncController();
    for (tool in [mill, tap, boring]) controller.toolLibrary.set(tool);
    controller.setRotaryAxis("A");
    controller.setWorkOffset(55, 0.1, 0.2, -0.3);
    var source = CncWriter.write(program, controller);
    check(source.contains("G55") && source.contains("G0 A90"), "indexed job writes G55 and the A word");
    check(source.contains("S2000 M4"), "tapping reverses the spindle at the bottom");
    var compiled = CncCompiler.compileDetailed(source, controller, new Vec3(0.1, 0.2, -0.1));
    check(compiled.diagnostics.length == 0, 'indexed job compiles back: ${compiled.diagnostics}');
    var written = [for (op in program.ops) switch op {
      case Move(_, _, _, _, _), PositionJoint(_, _, _): op;
      case _: null;
    }].filter(o -> o != null);
    var read = [for (op in compiled.program.ops) switch op {
      case Move(_, _, _, _, _), PositionJoint(_, _, _): op;
      case _: null;
    }].filter(o -> o != null);
    check(written.length == read.length,
      'moves and indexes survive the round trip: ${written.length} vs ${read.length}');
    for (i in 0...written.length) {
      switch [written[i], read[i]] {
        case [Move(_, a, _, _, _), Move(_, b, _, _, _)]:
          var ea = GeometryTools.pointAt(a, GeometryTools.length(a)),
            eb = GeometryTools.pointAt(b, GeometryTools.length(b));
          check(ea.distanceTo(eb) < 1e-9, 'move $i ends where it was written');
        case [PositionJoint(ja, pa, _), PositionJoint(jb, pb, _)]:
          check(ja == jb && Math.abs(pa - pb) < 1e-9, 'index $i survives');
        case _: throw 'round trip reordered operation $i';
      }
    }
  }
}
