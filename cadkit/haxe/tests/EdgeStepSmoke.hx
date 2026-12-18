import cadkit.Mesh;
import cadkit.MeshFeatureEdges;
import cadkit.modeling.Part;
import cadkit.modeling.Selection;
import cadkit.modeling.Vector;

/** Step heights of feature edges: corners draw at any size, steps fade by their height (app/plans/EDGE_SIGNIFICANCE.md). */
class EdgeStepSmoke {
  static var passed = 0;

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw "edge steps: " + message;
    passed++;
  }

  static function steps(part:Part):Array<Float> {
    var mesh:Mesh = part.shape.tessellate(0.1, 0.5);
    var faces = MeshFeatureEdges.triangleFaces(mesh.indexCount, [for (r in mesh.faceRanges) r.faceIndex],
      [for (r in mesh.faceRanges) r.firstIndex], [for (r in mesh.faceRanges) r.indexCount]);
    return MeshFeatureEdges.steps(mesh.vertices, mesh.indices, mesh.vertexCount, mesh.indexCount, faces,
      mesh.edgeSegments,
      mesh.edgeIds);
  }

  static function sizes(part:Part):Array<Float> {
    var mesh:Mesh = part.shape.tessellate(0.1, 0.5);
    var faces = MeshFeatureEdges.triangleFaces(mesh.indexCount, [for (r in mesh.faceRanges) r.faceIndex],
      [for (r in mesh.faceRanges) r.firstIndex], [for (r in mesh.faceRanges) r.indexCount]);
    return MeshFeatureEdges.sizes(mesh.vertices, mesh.indices, mesh.vertexCount, mesh.indexCount, faces,
      mesh.edgeSegments,
      mesh.edgeIds);
  }

  static function near(value:Float, expected:Float):Bool return Math.abs(value - expected) < 1e-6;

  public static function main():Void {
    var box = Part.box(10, 10, 10);
    var plain = steps(box);
    check(plain.length > 0 && plain.filter(h -> h != 0.0).length == 0, "every box edge is a corner");

    var edges = Selection.from(box.shape, Edge);
    var chamfered = box.chamfer(edges, 1.0);
    edges.close();
    check(steps(chamfered).filter(h -> h != 0.0).length == 0, "chamfer edges are corners");

    // A 0.05 mm band raised on a plate: its eight edges are steps of 0.05. The plate's top outline is a ledge out to
    // the band (5 and 7 mm), its bottom outline a corner.
    var plate = Part.box(20, 20, 2), band = Part.box(10, 6, 0.05).translated(new Vector(0, 0, 2));
    var raised = Part.fuseAll([plate, band]).refined();
    var bandSteps = steps(raised);
    check(bandSteps.filter(h -> near(h, 0.05)).length >= 8, 'band edges are 0.05 steps, got $bandSteps');
    check(bandSteps.filter(h -> h != 0.0 && !near(h, 0.05) && !near(h, 5.0) && !near(h, 7.0)).length == 0,
      'only band steps and ledges, got $bandSteps');
    check(bandSteps.filter(h -> h == 0.0).length >= 4, "the plate's bottom outline stays corners");

    // A way-cover skin: a tube with a 0.05 mm proud collar at one end. The collar's end is one ring-shaped face, so
    // its step has to be found from the ring's neighbours, not from the ring's extent.
    var tube = Part.box(20, 20, 30).subtract(Part.box(19.6, 19.6, 32).translated(new Vector(0, 0, -1)));
    var collar = Part.box(20.1, 20.1, 6).subtract(Part.box(19.9, 19.9, 8).translated(new Vector(0, 0, -1)));
    var skin = Part.fuseAll([tube, collar]).refined();
    var skinSteps = steps(skin);
    check(skinSteps.filter(h -> near(h, 0.05)).length >= 8, 'collar edges are 0.05 steps, got $skinSteps');
    // From the collar's step, the skin's outer face runs 24 mm to the tube's end: a 24 mm ledge. Nothing reaches across
    // the tube to the far wall.
    check(skinSteps.filter(h -> h != 0.0 && !near(h, 0.05) && !near(h, 24.0)).length == 0,
      'a tube end is no step across the tube, got $skinSteps');

    // Two nested open channels (a U-section way cover): the outer channel's end steps down 0.25 to the inner one; no
    // edge sees a step across the channel's width from one leg's outer face to the other leg's inner face.
    function channel(half:Float, length:Float, z:Float):Part
      return Part.box(2 * half + 0.4, 10.2,
        length).subtract(Part.box(2 * half, 10, length + 2).translated(new Vector(0, -0.2, -1)))
        .translated(new Vector(0, 0, z));
    var nested = Part.fuseAll([channel(10.25, 20, 0), channel(10, 40, 0)]).refined();
    var nestedSteps = steps(nested);
    // Real steps only: 0.25 between the channels, each leg's 9.9 inner wall (foot to ceiling), the inner channel's 20 mm
    // beyond the outer one. Never the 20.2-20.7 mm from one leg's outer face across to the other leg's inner face.
    check(nestedSteps.filter(h -> h != 0.0 && !near(h, 0.25) && !near(h, 9.9) && !near(h, 20.0)).length == 0,
      'no step across a channel, got $nestedSteps');
    check(nestedSteps.filter(h -> near(h, 0.25)).length > 0,
      'the outer channel steps 0.25 down to the inner, got $nestedSteps');

    // A 10 mm step: the step's two edges carry 10.
    var base = Part.box(20, 20, 10), upper = Part.box(20, 10, 10).translated(new Vector(0, 5, 10));
    var block = Part.fuseAll([base, upper]).refined();
    var blockSteps = steps(block).filter(h -> h != 0.0);
    check(blockSteps.length > 0 && blockSteps.filter(h -> !near(h, 10.0)).length == 0,
      'block step is 10, got $blockSteps');

    // Repeated detail (app/plans/EDGE_DENSITY.md). A sawtooth of 20 teeth 1 mm deep at 2 mm pitch: every other flank is
    // parallel, so each tip and root is already a step of the 1.41 mm between those planes, and fades.
    var profile = [new Vector(-20, -3, 0), new Vector(20, -3, 0)];
    for (k in 0...20) {
      var x = 20 - 2 * k;
      profile.push(new Vector(x - 1, 1, 0));
      profile.push(new Vector(x - 2, 0, 0));
    }
    var sawSizes = sizes(Part.prism(profile, 0, 10)), diagonal = Math.sqrt(2);
    check(sawSizes.filter(h -> near(h, diagonal)).length >= 30, 'sawtooth tips and roots fade as 1.41 mm steps');
    // A bolt head's hexagon (5 mm sides, 10 mm tall): adjacent sides turn 60 degrees, so nothing is a step. Each side edge
    // lies between two alike 5 mm sides, a run of size 2.5; each 5 mm cap edge's own extent gives 2.5 too.
    var hexagon = [for (k in 0...6) new Vector(5 * Math.cos(k * Math.PI / 3), 5 * Math.sin(k * Math.PI / 3), 0)];
    var hexSizes = sizes(Part.prism(hexagon, 0, 10));
    check(hexSizes.length > 0 && hexSizes.filter(h -> !near(h, 2.5)).length == 0,
      'every hexagon edge fades at 2.5, got $hexSizes');
    // A 1 mm plate: its outline lies beside the 20 mm top or bottom, which is no run, so it keeps the size of its own
    // 20 mm length; only its 1 mm upright corners are that small.
    var thin = sizes(Part.box(20, 20, 1));
    check(thin.filter(h -> near(h, 10.0)).length >= 8 && thin.filter(h -> !near(h, 10.0) && !near(h, 0.5)).length == 0,
      'a plate keeps its outline at its own length, got $thin');
    // A chamfer between two wide faces is no run: its 8 mm edges keep their own length, not the 1.41 mm chamfer width.
    var chamferEdges = Selection.from(box.shape, Edge), cham = box.chamfer(chamferEdges, 1.0);
    chamferEdges.close();
    check(sizes(cham).filter(h -> near(h, 4.0)).length >= 12, 'chamfer edges keep their own length');
    check(sizes(box).filter(h -> !near(h, 5.0)).length == 0, 'a 10 mm box: runs of alike faces, and edges 10 mm long');
    // A strip with a row of 3 mm holes: each rim is a dot below a couple of pixels, whatever the strip's faces: at most
    // its 1.5 (and its 2 mm wall beside the strip's top makes a run of 1, which fades it sooner).
    var holes = [for (k in 0...10) Part.cylinderSpan(1.5, -1, 3).translated(new Vector(-45 + 10 * k, 0, 0))];
    var strip = Part.box(100, 10, 2).subtractAll(holes);
    var stripSizes = sizes(strip);
    check(stripSizes.filter(h -> h > 0.0 && h <= 1.5 + 1e-6).length >= 20, 'hole rims fade by their 3 mm diameter');
    check(stripSizes.filter(h -> near(h, 50.0)).length >= 2, "the strip's long outline keeps its own length");
    // Sizes keep every step's height.
    check(sizes(raised).filter(h -> near(h, 0.05)).length >= 8, 'step sizes are the step heights');
    Sys.println('edge steps: $passed checks passed');
  }
}
