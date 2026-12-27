import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import camkit.CamJob;
import camkit.CamSurface;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.path.MoveKind;
import toolpathkit.path.ToolpathOp;
import toolpathkit.tool.CutterProfile;
import toolpathkit.tool.Tool;

/** Ball drop-cutter heights against analytic contacts (plane, cylinder, edge), guides split at the floor, and the job. */
class CamSurfaceFixture {
  public static function run(check:(Bool, String) -> Void):Void {
    // A 40 × 40 × 10 block with a radius-5 half round along X on its top; a radius-3 ball.
    var block = Part.box(40, 40, 10, Center, Center, Min);
    var round = Part.cylinderAlong(5, new Vector(-20, 0, 10), new Vector(1, 0, 0), 40);
    var part = Part.fuseAll([block, round]), surface = new CamSurface(part.shape, Ball(3));
    function near(actual:Float, expected:Float, label:String):Void
      check(Math.abs(actual - expected) < 2e-3, '$label: ${actual} for ${expected}');
    near(surface.tip(0, 15), 10, "ball rests on the flat top");
    near(surface.tip(0, 0), 15, "ball rests on the round's crest");
    near(surface.tip(0, 6), 10 + Math.sqrt(64 - 36) - 3, "ball rests on the round's flank");
    near(surface.tip(0, 21), 10 + Math.sqrt(9 - 1) - 3, "ball rests on the block's edge");
    check(surface.tip(0, 24) == Math.NEGATIVE_INFINITY, "nothing under a ball clear of the block");

    // Across the round: one path, crest to flats; off the edge it stops where the tip falls below the floor.
    var across = surface.project([new CamGuidePoint(0, -15), new CamGuidePoint(0, 15)], 0.1, 9.5, false, 1);
    check(across.length == 1, 'one path across the round: ${across.length}');
    var crest = 0.0;
    for (p in across[0].points) crest = Math.max(crest, p.z);
    near(crest * 1000, 15, "the path crosses the crest");
    near(across[0].points[0].z * 1000, 10, "the path starts on the flat");
    near(across[0].above * 1000, 1, "on the flat the stock lies along the tool");
    var off = surface.project([new CamGuidePoint(0, 15), new CamGuidePoint(0, 30)], 0.1, 9, false, 1);
    // It starts on the flat, the shallower end, and comes down above the stock on the slope it starts on.
    var first = off[0].points[0], last = off[0].points[off[0].points.length - 1];
    check(first.y * 1000 < 15.01, 'the path starts at its shallower end: ${first.y * 1000}');
    check(off.length == 1 && last.y * 1000 <= Math.sqrt(9 - 4) + 20 + 1e-6 && last.y * 1000 > 22,
      'off the edge the path stops where the tip drops below the floor: ${last.y * 1000}');
    // A closed guide round the block, all on the surface, comes back as one closed path.
    var ring = [for (i in 0...72) new CamGuidePoint(21 * Math.cos(i * Math.PI / 36),
      21 * Math.sin(i * Math.PI / 36))];
    var loop = surface.project(ring, 0.5, 9.5, true, 1);
    check(loop.length == 1 && loop[0].points[0].distanceTo(loop[0].points[loop[0].points.length - 1]) < 1e-12,
      'a closed guide gives one closed path');

    // A flat end rests on the highest point under its bottom: the crest when the round is under it, the block's top, or
    // the round's flank at the disc's rim.
    var flat = new CamSurface(part.shape, Flat(3));
    near(flat.tip(0, 15), 10, "flat end rests on the top");
    near(flat.tip(0, 0), 15, "flat end rests on the crest");
    near(flat.tip(0, 7), 10 + Math.sqrt(25 - 16), "flat end rests on the round's flank at its rim");
    near(flat.tip(22, 0), 15, "flat end over the round's end rests on its edge");
    near(flat.tip(0, 8.5), 10, "flat end clear of the round rests on the block");
    check(flat.tip(0, 24) == Math.NEGATIVE_INFINITY, "nothing under a flat end clear of the block");
    // Coming onto the round, the rest height rises faster than a step resolves; between its points the path never runs
    // under it by more than the chord allowance.
    var climb = flat.project([new CamGuidePoint(0, -15), new CamGuidePoint(0, 15)], 0.25, 9.5, false, 1)[0].points,
      under = 0.0;
    for (k in 1...climb.length) {
      for (i in 1...20) {
        var a = climb[k - 1], b = climb[k], f = i / 20;
        var x = (a.x + (b.x - a.x) * f) * 1000, y = (a.y + (b.y - a.y) * f) * 1000, z = (a.z + (b.z - a.z) * f) * 1000;
        under = Math.max(under, flat.tip(x, y) - z);
      }
    }
    check(under < 0.004, 'the flat path keeps above the part between its points: ${under} mm under');

    // The job feeds each path from its start, coming down to the stock allowance over it.
    var ball = new Tool(5, 0.08, 0.006, CutterProfile.ball(0.006, 0.02));
    var program = new CamJob(0.05, 12000).projection(across, ball, 0.02).finish();
    var cutting = 0, lowest = Math.POSITIVE_INFINITY;
    for (op in program.ops) {
      if (op is Move(Cut, geometry, _, _, _)) {
        cutting++;
        lowest = Math.min(lowest, Math.min(GeometryTools.pointAt(geometry, 0).z,
          GeometryTools.pointAt(geometry, GeometryTools.length(geometry)).z));
      }
    }
    check(cutting > 0, "the surface pass cuts");
    near(lowest * 1000, 10, "the pass stays on the surface");
    part.close();
    block.close();
    round.close();
  }
}
