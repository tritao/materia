import materia.cad.Mesh;
import materia.cad.MeshFeatureEdges;
import materia.cad.modeling.Part;
import materia.cad.modeling.Selection;
import materia.cad.modeling.Vector;

/** Step heights of feature edges: corners draw at any size, steps fade by their height (app/plans/EDGE_SIGNIFICANCE.md). */
class EdgeStepSmoke {
  static var passed = 0;

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw "edge steps: " + message;
    passed++;
  }

  static function steps(part:Part):Array<Float> {
    final mesh:Mesh = part.shape.tessellate(0.1, 0.5);
    final faces = MeshFeatureEdges.triangleFaces(mesh.indexCount, [for (r in mesh.faceRanges) r.faceIndex],
      [for (r in mesh.faceRanges) r.firstIndex], [for (r in mesh.faceRanges) r.indexCount]);
    return MeshFeatureEdges.steps(mesh.vertices, mesh.indices, mesh.vertexCount, mesh.indexCount, faces,
      mesh.edgeSegments,
      mesh.edgeIds);
  }

  static function sizes(part:Part):Array<Float> {
    final mesh:Mesh = part.shape.tessellate(0.1, 0.5);
    final faces = MeshFeatureEdges.triangleFaces(mesh.indexCount, [for (r in mesh.faceRanges) r.faceIndex],
      [for (r in mesh.faceRanges) r.firstIndex], [for (r in mesh.faceRanges) r.indexCount]);
    return MeshFeatureEdges.sizes({
      vertices: mesh.vertices,
      indices: mesh.indices,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      triangleFaces: faces,
      edgeSegments: mesh.edgeSegments,
      edgeIds: mesh.edgeIds
    });
  }

  static function near(value:Float, expected:Float):Bool return Math.abs(value - expected) < 1e-6;

  public static function main():Void {
    final box = Part.box(10, 10, 10);
    final plain = steps(box);
    check(plain.length > 0 && !plain.any(h -> h != 0.0), "every box edge is a corner");

    final edges = Selection.from(box.shape, Edge);
    final chamfered = box.chamfer(edges, 1.0);
    edges.close();
    check(!steps(chamfered).any(h -> h != 0.0), "chamfer edges are corners");

    // A 0.05 mm band raised on a plate: its eight edges are steps of 0.05. The plate's top outline is a ledge out to
    // the band (5 and 7 mm), its bottom outline a corner.
    final plate = Part.box(20, 20, 2);
    final band = Part.box(10, 6, 0.05).translated(Vector(0, 0, 2));
    final raised = Part.fuseAll([plate, band]).refined();
    final bandSteps = steps(raised);
    check(bandSteps.count(h -> near(h, 0.05)) >= 8, 'band edges are 0.05 steps, got $bandSteps');
    check(!bandSteps.any(h -> h != 0.0 && !near(h, 0.05) && !near(h, 5.0) && !near(h, 7.0)),
      'only band steps and ledges, got $bandSteps');
    check(bandSteps.count(h -> h == 0.0) >= 4, "the plate's bottom outline stays corners");

    // A way-cover skin: a tube with a 0.05 mm proud collar at one end. The collar's end is one ring-shaped face, so
    // its step has to be found from the ring's neighbours, not from the ring's extent.
    final tube = Part.box(20, 20, 30).subtract(Part.box(19.6, 19.6, 32).translated(Vector(0, 0, -1)));
    final collar = Part.box(20.1, 20.1, 6).subtract(Part.box(19.9, 19.9, 8).translated(Vector(0, 0, -1)));
    final skin = Part.fuseAll([tube, collar]).refined();
    final skinSteps = steps(skin);
    check(skinSteps.count(h -> near(h, 0.05)) >= 8, 'collar edges are 0.05 steps, got $skinSteps');
    // From the collar's step, the skin's outer face runs 24 mm to the tube's end: a 24 mm ledge. Nothing reaches across
    // the tube to the far wall.
    check(!skinSteps.any(h -> h != 0.0 && !near(h, 0.05) && !near(h, 24.0)),
      'a tube end is no step across the tube, got $skinSteps');

    // Two nested open channels (a U-section way cover): the outer channel's end steps down 0.25 to the inner one; no
    // edge sees a step across the channel's width from one leg's outer face to the other leg's inner face.
    function channel(half:Float, length:Float, z:Float):Part
      return Part.box(2 * half + 0.4, 10.2,
        length).subtract(Part.box(2 * half, 10, length + 2).translated(Vector(0, -0.2, -1)))
        .translated(Vector(0, 0, z));
    final nested = Part.fuseAll([channel(10.25, 20, 0), channel(10, 40, 0)]).refined();
    final nestedSteps = steps(nested);
    // Real steps only: 0.25 between the channels, each leg's 9.9 inner wall (foot to ceiling), the inner channel's 20 mm
    // beyond the outer one. Never the 20.2-20.7 mm from one leg's outer face across to the other leg's inner face.
    check(!nestedSteps.any(h -> h != 0.0 && !near(h, 0.25) && !near(h, 9.9) && !near(h, 20.0)),
      'no step across a channel, got $nestedSteps');
    check(nestedSteps.any(h -> near(h, 0.25)),
      'the outer channel steps 0.25 down to the inner, got $nestedSteps');

    // A 10 mm step: the step's two edges carry 10.
    final base = Part.box(20, 20, 10);
    final upper = Part.box(20, 10, 10).translated(Vector(0, 5, 10));
    final block = Part.fuseAll([base, upper]).refined();
    final blockSteps = steps(block).filter(h -> h != 0.0);
    check(blockSteps.length > 0 && !blockSteps.any(h -> !near(h, 10.0)),
      'block step is 10, got $blockSteps');

    // Repeated detail (app/plans/EDGE_DENSITY.md). A sawtooth of 20 teeth 1 mm deep at 2 mm pitch: every other flank is
    // parallel, so each tip and root is already a step of the 1.41 mm between those planes, and fades.
    final profile = [Vector(-20, -3, 0), Vector(20, -3, 0)];
    for (k in 0...20) {
      final x = 20 - 2 * k;
      profile.push(Vector(x - 1, 1, 0));
      profile.push(Vector(x - 2, 0, 0));
    }
    final sawSizes = sizes(Part.prism(profile, 0, 10));
    final diagonal = Math.sqrt(2);
    check(sawSizes.count(h -> near(h, diagonal)) >= 30, 'sawtooth tips and roots fade as 1.41 mm steps');
    // A bolt head's hexagon (5 mm sides, 10 mm tall): adjacent sides turn 60 degrees, so nothing is a step, and every edge
    // keeps its own length.
    final hexagon = [for (k in 0...6) Vector(5 * Math.cos(k * Math.PI / 3), 5 * Math.sin(k * Math.PI / 3), 0)];
    final hexSizes = sizes(Part.prism(hexagon, 0, 10));
    check(hexSizes.count(h -> near(h, 2.5)) >= 12 && hexSizes.count(h -> near(h, 5.0)) >= 6
      && !hexSizes.any(h -> !near(h, 2.5) && !near(h, 5.0)),
      'hexagon edges keep their own length, got $hexSizes');
    // A 1 mm plate: its outline keeps the size of its own 20 mm length; only its 1 mm upright corners are small.
    final thin = sizes(Part.box(20, 20, 1));
    check(thin.count(h -> near(h, 10.0)) >= 8 && !thin.any(h -> !near(h, 10.0) && !near(h, 0.5)),
      'a plate keeps its outline at its own length, got $thin');
    // Chamfer edges, 8 mm long, keep their own length, not the 1.41 mm chamfer width.
    final chamferEdges = Selection.from(box.shape, Edge);
    final cham = box.chamfer(chamferEdges, 1.0);
    chamferEdges.close();
    check(sizes(cham).count(h -> near(h, 4.0)) >= 12, 'chamfer edges keep their own length');
    check(!sizes(box).any(h -> !near(h, 5.0)), 'a box keeps its 10 mm edges');
    // A strip with a row of 3 mm holes: each rim is a dot below a couple of pixels, whatever the strip's faces.
    final holes = [for (k in 0...10) Part.cylinderSpan(1.5, -1, 3).translated(Vector(-45 + 10 * k, 0, 0))];
    final strip = Part.box(100, 10, 2).subtractAll(holes);
    final stripSizes = sizes(strip);
    // Its extent is the diagonal of its 3 mm square bounds, a little less where the tessellation misses the extremes.
    check(stripSizes.count(h -> h > 2.0 && h <= 1.5 * Math.sqrt(2) + 1e-6) >= 20,
      'hole rims fade by their own extent');
    check(stripSizes.count(h -> near(h, 50.0)) >= 2, "the strip's long outline keeps its own length");
    // Sizes keep every step's height.
    check(sizes(raised).count(h -> near(h, 0.05)) >= 8, 'step sizes are the step heights');
    println('edge steps: $passed checks passed');
  }
}
