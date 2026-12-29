import materia.cad.modeling.Curve;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cam.CamContour;
import materia.cam.CamJob;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.tool.Tool;

/** CAD fixtures authored locally so CamKit tests have no example-project dependency. */
class CamGeneratedFixtures {
  public static function run(check:(Bool, String) -> Void):Void {
    roundedPlate(check);
    plateWithHole(check);
    concavePlate(check);
    concavePockets(check);
  }

  static function concavePockets(check:(Bool, String) -> Void):Void {
    final l = CamContour([
      materia.spatial.Vec3(0, 0, 0),
      materia.spatial.Vec3(0.03, 0, 0),
      materia.spatial.Vec3(0.03, 0.01, 0),
      materia.spatial.Vec3(0.01, 0.01, 0),
      materia.spatial.Vec3(0.01, 0.03, 0),
      materia.spatial.Vec3(0, 0.03, 0)
    ]);
    final u = CamContour([
      materia.spatial.Vec3(0, 0, 0),
      materia.spatial.Vec3(0.03, 0, 0),
      materia.spatial.Vec3(0.03, 0.03, 0),
      materia.spatial.Vec3(0.02, 0.03, 0),
      materia.spatial.Vec3(0.02, 0.01, 0),
      materia.spatial.Vec3(0.01, 0.01, 0),
      materia.spatial.Vec3(0.01, 0.03, 0),
      materia.spatial.Vec3(0, 0.03, 0)
    ]);
    final tool = Tool(8, 0, 0.002);
    final lProgram = CamJob(0.005, 10000).pocket(l, tool, -0.003, 0.005, 0.001, 0.001).finish();
    final uProgram = CamJob(0.005, 10000).pocket(u, tool, -0.001, 0.005, 0.001).finish();
    final levels = Map<String, Bool>();
    for (op in lProgram.ops) {
      switch op {
        case Move(Plunge, Line(_, end), _, _, _), Move(Ramp, Line(_, end), _, _, _) if (end.z < -1e-9):
          levels.set('${Math.round(end.z * 1000000)}', true);
        case _:
      }
    }
    var levelCount = 0;
    for (_ in levels.keys()) levelCount++;
    check(levelCount == 3, "L pocket clears at three stepped depths");
    checkPocketCoverage(l, lProgram, -0.003, check);
    checkPocketCoverage(u, uProgram, -0.001, check);

    var leftIndex = -1;
    var rightIndex = -1;
    for (index in 0...uProgram.ops.length) {
      switch uProgram.ops[index] {
        case Move(Cut, Line(a, b), _, _, _) if (Math.abs(a.z + 0.001) < 1e-9
          && Math.abs(b.z + 0.001) < 1e-9 && Math.abs(a.y - 0.02) < 1e-9 && Math.abs(b.y - 0.02) < 1e-9):
          if (a.x < 0.01 && b.x < 0.01) leftIndex = index;
          if (a.x > 0.02 && b.x > 0.02) rightIndex = index;
        case _:
      }
    }
    check(leftIndex >= 0 && rightIndex > leftIndex, "U pocket has separate left and right clearing passes");
    var retracted = false;
    for (index in (leftIndex + 1)...rightIndex) {
      switch uProgram.ops[index] {
        case Move(Retract, Line(a, b), _, _, _) if (a.z < 0 && b.z >= 0.005 - 1e-9):
          retracted = true;
        case _:
      }
    }
    check(retracted, "U pocket retracts before crossing its open notch");
    var rejected = false;
    try CamJob(0.005,
      10000).pocket(u, Tool(9, 0, 0.012), -0.001, 0.005, 0.004) catch (_:Exception) rejected = true;
    check(rejected, "U pocket rejects a tool wider than its arms");
    final machine = CamTestRig();
    machine.toolLibrary.set(tool);
    for (program in [lProgram, uProgram]) {
      check(CamTestLowering.lower(program, machine).diagnostics.length == 0, "concave pocket lowers through MotionKit");
      final imported = machine.compileDetailed(machine.export(program, CamTestSetup.standard()));
      check(imported.diagnostics.length == 0 && imported.program.ops.length == program.ops.length,
        "concave pocket G-code preserves operation count");
      for (index in 0...program.ops.length) {
        switch [program.ops[index], imported.program.ops[index]] {
          case [Move(Cut, a, _, _, _), Move(Cut, b, _, _, _)], [Move(_, a, _, _, _), Move(_, b, _, _, _)]:
            for (fraction in [0.0, 0.5, 1.0]) {
              final original = GeometryTools.pointAt(a, GeometryTools.length(a) * fraction);
              final reparsed = GeometryTools.pointAt(b, GeometryTools.length(b) * fraction);
              check(original.distanceTo(reparsed) < 1e-8, "concave pocket G-code preserves toolpath geometry");
            }
          case _:
        }
      }
    }
  }

  static function checkPocketCoverage(contour:CamContour,
      program:materia.toolpath.path.ToolpathProgram,
      depth:Float,
      check:(Bool, String) -> Void):Void {
    for (op in program.ops) {
      switch op {
        case Move(Cut, Line(a, b), _, _, _) if (Math.abs(a.z - depth) < 1e-9 && Math.abs(b.z - depth) < 1e-9):
          for (fraction in [0.0, 0.5, 1.0]) {
            final point = materia.spatial.Vec3(a.x + (b.x - a.x) * fraction,
              a.y + (b.y - a.y) * fraction, depth);
            var clearance = Math.POSITIVE_INFINITY;
            for (i in 0...contour.vertices.length) {
              clearance = Math.min(clearance,
                segmentDistance(point, contour.vertices[i], contour.vertices[(i + 1) % contour.vertices.length]));
            }
            check(inside(point, contour.vertices) && clearance >= 0.001 - 1e-8,
              "concave pocket centreline stays inside with cutter clearance");
          }
        case _:
      }
    }
    for (ix in 0...30) {
      for (iy in 0...30) {
        final point = materia.spatial.Vec3((ix + 0.5) * 0.001, (iy + 0.5) * 0.001, depth);
        if (!inside(point, contour.vertices)) continue;
        var best = Math.POSITIVE_INFINITY;
        for (op in program.ops) {
          if (op is Move(Cut, geometry, _, _, _)) {
            final start = GeometryTools.pointAt(geometry, 0);
            final end = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
            if (Math.abs(start.z - depth) > 1e-9 || Math.abs(end.z - depth) > 1e-9) continue;
            switch geometry {
              case Line(a, b):
                best = Math.min(best, segmentDistance(point, a, b));
              case Arc(_, _, _, _):
                for (sample in 0...65) {
                  final center = GeometryTools.pointAt(geometry, GeometryTools.length(geometry) * sample / 64);
                  best = Math.min(best, point.distanceTo(center));
                }
              case _:
            }
          }
        }
        check(best <= 0.001 + 0.00001, 'concave pocket covers reachable grid point ${point.x},${point.y}: $best');
      }
    }
  }

  static function inside(point:materia.spatial.Vec3, polygon:Array<materia.spatial.Vec3>):Bool {
    var hit = false;
    for (i in 0...polygon.length) {
      final a = polygon[i];
      final b = polygon[(i + 1) % polygon.length];
      if ((a.y > point.y) != (b.y > point.y) && point.x < a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y)) hit = !hit;
    }
    return hit;
  }

  static function concavePlate(check:(Bool, String) -> Void):Void {
    final contour = CamContour([
      materia.spatial.Vec3(0, 0, 0),
      materia.spatial.Vec3(0.03, 0, 0),
      materia.spatial.Vec3(0.03, 0.01, 0),
      materia.spatial.Vec3(0.01, 0.01, 0),
      materia.spatial.Vec3(0.01, 0.03, 0),
      materia.spatial.Vec3(0, 0.03, 0)
    ]);
    final tool = Tool(5, 0, 0.002);
    final program = CamJob(0.005, 10000).profile(contour, tool, -0.002, 0.005, "outside").finish();
    var arcs = 0;
    var cornerMeeting = 0;
    for (op in program.ops) {
      switch op {
        case Move(Cut, geometry, _, _, span) if (span.line == 1):
          if (geometry is Arc(_, _, _, _)) {
            arcs++;
          }
          final start = GeometryTools.pointAt(geometry, 0);
          final end = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
          if (Math.abs(start.z - end.z) > 1e-9) continue;
          for (fraction in [0.0, 0.25, 0.5, 0.75, 1.0]) {
            final point = GeometryTools.pointAt(geometry, GeometryTools.length(geometry) * fraction);
            var clearance = Math.POSITIVE_INFINITY;
            for (i in 0...contour.vertices.length) {
              clearance = Math.min(clearance,
                segmentDistance(point, contour.vertices[i], contour.vertices[(i + 1) % contour.vertices.length]));
            }
            check(clearance >= 0.001 - 1e-8, "concave outside cutter path clears its authored contour");
          }
          if (Math.abs(end.x - 0.011) < 1e-8 && Math.abs(end.y - 0.011) < 1e-8) cornerMeeting++;
        case _:
      }
    }
    check(arcs == 5, "L plate rounds five outside corners and trims the inward corner");
    check(cornerMeeting == 1, "inward corner meets at the two shifted-edge intersection");
    final inside = CamJob(0.005, 10000).profile(contour, tool, -0.002, 0.005, "inside").finish();
    var insideArcs = 0;
    for (op in inside.ops) {
      if (op is Move(Cut, Arc(center, radius, _, sweep), _, _, _)) {
        insideArcs++;
        check(Math.abs(center.x - 0.01) < 1e-9
          && Math.abs(center.y - 0.01) < 1e-9 && Math.abs(radius - 0.001) < 1e-9 && sweep < 0.0,
          "inside L profile rounds its reflex corner into the hole");
      }
    }
    check(insideArcs == 1, "inside L profile has one rounded inward corner");
    final reversedVertices = contour.vertices.copy();
    reversedVertices.reverse();
    final reversed = CamContour(reversedVertices);
    for (side in ["outside", "inside"]) {
      final reversedProgram = CamJob(0.005, 10000).profile(reversed, tool, -0.002, 0.005, side).finish();
      var reversedArcs = 0;
      for (op in reversedProgram.ops) {
        if (op is Move(Cut, Arc(_, _, _, _), _, _, _)) {
          reversedArcs++;
        }
      }
      check(reversedArcs == (side == "outside" ? 5 : 1), "concave offset follows the contour's winding");
    }
    final machine = CamTestRig();
    machine.toolLibrary.set(tool);
    check(CamTestLowering.lower(program, machine).diagnostics.length == 0, "concave profile lowers through MotionKit");
    check(CamTestLowering.lower(inside, machine).diagnostics.length == 0,
      "concave inside profile lowers through MotionKit");
    final imported = machine.compileDetailed(machine.export(program, CamTestSetup.standard()));
    check(imported.diagnostics.length == 0 && imported.program.ops.length == program.ops.length,
      "concave profile G-code recompiles with the same operations");
    for (index in 0...program.ops.length) {
      switch [program.ops[index], imported.program.ops[index]] {
        case [Move(Cut, a, _, _, _), Move(Cut, b, _, _, _)], [Move(_, a, _, _, _), Move(_, b, _, _, _)]:
          for (fraction in [0.0, 0.5, 1.0]) {
            final original = GeometryTools.pointAt(a, GeometryTools.length(a) * fraction);
            final reparsed = GeometryTools.pointAt(b, GeometryTools.length(b) * fraction);
            check(original.distanceTo(reparsed) < 1e-8, "concave G-code preserves the cutter path");
          }
        case _:
      }
    }
    final insideImported = machine.compileDetailed(machine.export(inside, CamTestSetup.standard()));
    check(insideImported.diagnostics.length == 0 && insideImported.program.ops.length == inside.ops.length,
      "concave inside G-code recompiles with the same operations");
    for (index in 0...inside.ops.length) {
      switch [inside.ops[index], insideImported.program.ops[index]] {
        case [Move(Cut, a, _, _, _), Move(Cut, b, _, _, _)], [Move(_, a, _, _, _), Move(_, b, _, _, _)]:
          for (fraction in [0.0, 0.5, 1.0]) {
            final original = GeometryTools.pointAt(a, GeometryTools.length(a) * fraction);
            final reparsed = GeometryTools.pointAt(b, GeometryTools.length(b) * fraction);
            check(original.distanceTo(reparsed) < 1e-8, "concave inside G-code preserves the cutter path");
          }
        case _:
      }
    }
    var rejected = false;
    try CamJob(0.005,
      10000).profile(contour, Tool(6, 0, 0.05), -0.002, 0.005, "outside") catch (_:Exception) rejected = true;
    check(rejected, "oversized cutter is rejected at the narrow concave feature");
    final narrowNotch = CamContour([
      materia.spatial.Vec3(0, 0, 0),
      materia.spatial.Vec3(0.03, 0, 0),
      materia.spatial.Vec3(0.03, 0.03, 0),
      materia.spatial.Vec3(0.02, 0.03, 0),
      materia.spatial.Vec3(0.02, 0.01, 0),
      materia.spatial.Vec3(0.01, 0.01, 0),
      materia.spatial.Vec3(0.01, 0.03, 0),
      materia.spatial.Vec3(0, 0.03, 0)
    ]);
    rejected = false;
    try CamJob(0.005,
      10000).profile(narrowNotch, Tool(7, 0, 0.012), -0.002, 0.005, "outside") catch (_:Exception) rejected = true;
    check(rejected, "outside cutter wider than a U notch is rejected");
  }

  static function segmentDistance(point:materia.spatial.Vec3,
      a:materia.spatial.Vec3,
      b:materia.spatial.Vec3):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final t = Math.max(0.0, Math.min(1.0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy)));
    return Math.sqrt(Math.pow(point.x - a.x - t * dx, 2) + Math.pow(point.y - a.y - t * dy, 2));
  }

  static function roundedPlate(check:(Bool, String) -> Void):Void {
    final r = 5.0;
    final diagonal = r / Math.sqrt(2.0);
    final pieces = [
      Curve.line(Vector(5, 0), Vector(35, 0)),
      Curve.arc(Vector(35, 0), Vector(35 + diagonal, 5 - diagonal), Vector(40, 5)),
      Curve.line(Vector(40, 5), Vector(40, 15)),
      Curve.arc(Vector(40, 15), Vector(35 + diagonal, 15 + diagonal), Vector(35, 20)),
      Curve.line(Vector(35, 20), Vector(5, 20)),
      Curve.arc(Vector(5, 20), Vector(5 - diagonal, 15 + diagonal), Vector(0, 15)),
      Curve.line(Vector(0, 15), Vector(0, 5)),
      Curve.arc(Vector(0, 5), Vector(5 - diagonal, 5 - diagonal), Vector(5, 0))
    ];
    final outline = Curve.wire(pieces);
    final sketch = Sketch.face(outline);
    final face = sketch.shape.faces().at(0);
    final tolerance = 0.00002;
    final contour = CamContour.fromFace(face, "mm", tolerance);
    check(contour.vertices.length > 8, "rounded plate samples CAD arcs");
    for (i in 0...contour.vertices.length) {
      final a = contour.vertices[i];
      final b = contour.vertices[(i + 1) % contour.vertices.length];
      final midpointX = (a.x + b.x) * 0.5;
      final midpointY = (a.y + b.y) * 0.5;
      final cx = if (midpointX < 0.005) 0.005 else if (midpointX > 0.035) 0.035 else midpointX;
      final cy = if (midpointY < 0.005) 0.005 else if (midpointY > 0.015) 0.015 else midpointY;
      final corner = (midpointX < 0.005 || midpointX > 0.035) && (midpointY < 0.005 || midpointY > 0.015);
      if (corner) {
        final distance = Math.sqrt(Math.pow(midpointX - cx, 2) + Math.pow(midpointY - cy, 2));
        check(Math.abs(distance - 0.005) <= tolerance + 1e-8, "sampled rounded corner meets chord tolerance");
      }
    }
    face.close();
    sketch.close();
    outline.close();
    for (piece in pieces) piece.close();
  }

  static function plateWithHole(check:(Bool, String) -> Void):Void {
    final outer = Curve.polyline([Vector(0, 0), Vector(40, 0), Vector(40, 30), Vector(0, 30)], true);
    final hole = Curve.circle(5.0, Plane(Vector(20, 15), Vector.X(), Vector.Z()));
    final smallerHole = Curve.circle(3.0, Plane(Vector(8, 15), Vector.X(), Vector.Z()));
    final sketch = Sketch.face(outer, [hole, smallerHole]);
    final face = sketch.shape.faces().at(0);
    final boundaries = CamContour.fromFaceBoundaries(face, "mm", 0.000001);
    check(boundaries.length == 3, "CAD face exposes outer and both hole contours");
    check(Math.abs(Math.abs(boundaries[0].signedArea) - 0.0012) < 1e-8, "outer face boundary is first");
    check(Math.abs(Math.abs(boundaries[1].signedArea) - Math.PI * 0.005 * 0.005) < 1e-8,
      'inner face boundary follows the authored five-millimetre radius: ${boundaries[1].signedArea}');
    check(Math.abs(Math.abs(boundaries[2].signedArea) - Math.PI * 0.003 * 0.003) < 2e-8,
      'second inner boundary follows the authored three-millimetre radius: ${boundaries[2].signedArea}');
    var rejected = false;
    try CamContour.fromFace(face) catch (_:Exception) rejected = true;
    check(rejected, "single-contour face adapter rejects a face with holes");

    final invalidJob = CamJob(0.005, 10000);
    rejected = false;
    try invalidJob.profileFace(face,
      Tool(4, 0, 0.008), -0.002, 0.005, 0.002,
      {unit: "mm", chordToleranceMetres: 0.000001}) catch (_:Exception) rejected = true;
    check(rejected, "face operation rejects a tool too large for an inner hole");
    rejected = false;
    try invalidJob.finish() catch (_:Exception) rejected = true;
    check(rejected, "rejected face leaves the CAM job without partial cuts");

    final tool = Tool(3, 0, 0.002);
    final program = CamJob(0.005, 10000).profileFace(face, tool, -0.002, 0.005, 0.002,
      {unit: "mm", chordToleranceMetres: 0.000001}).finish();
    var holeFeeds = 0;
    var lastHoleIndex = -1;
    var firstOutsideIndex = program.ops.length;
    for (index in 0...program.ops.length) {
      switch program.ops[index] {
        case Move(Cut, geometry, _, _, span) if (span.line == 1 || span.line == 2):
          final start = GeometryTools.pointAt(geometry, 0);
          final end = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
          if (Math.abs(start.z - end.z) > 1e-9) continue;
          holeFeeds++;
          lastHoleIndex = index;
          final cx = span.line == 1 ? 0.02 : 0.008;
          final expectedRadius = span.line == 1 ? 0.004 : 0.002;
          for (fraction in [0.0, 0.5, 1.0]) {
            final point = GeometryTools.pointAt(geometry, GeometryTools.length(geometry) * fraction);
            final radius = Math.sqrt(Math.pow(point.x - cx, 2) + Math.pow(point.y - 0.015, 2));
            check(Math.abs(radius - expectedRadius) < 0.00002, "hole cutter centre follows the inner offset");
          }
        case Move(Cut, _, _, _, span) if (span.line == 3):
          if (index < firstOutsideIndex) firstOutsideIndex = index;
        case _:
      }
    }
    check(holeFeeds > 16, "both holes get separate inside profiles");
    check(lastHoleIndex < firstOutsideIndex && firstOutsideIndex < program.ops.length,
      "face operation finishes both holes before its outer profile");
    final machine = CamTestRig();
    machine.toolLibrary.set(tool);
    check(CamTestLowering.lower(program, machine).diagnostics.length == 0, "holed plate lowers to MotionKit");
    final imported = machine.compileDetailed(machine.export(program, CamTestSetup.standard()));
    check(imported.diagnostics.length == 0 && imported.program.ops.length == program.ops.length,
      "holed plate G-code round trips through CncKit");
    for (index in 0...program.ops.length) {
      switch [program.ops[index], imported.program.ops[index]] {
        case [Move(Cut, a, _, _, _), Move(Cut, b, _, _, _)], [Move(_, a, _, _, _), Move(_, b, _, _, _)]:
          for (fraction in [0.0, 0.5, 1.0]) {
            final original = GeometryTools.pointAt(a, GeometryTools.length(a) * fraction);
            final reparsed = GeometryTools.pointAt(b, GeometryTools.length(b) * fraction);
            check(original.distanceTo(reparsed) < 1e-8, "holed plate G-code preserves cutter path geometry");
          }
        case _:
      }
    }
    face.close();
    sketch.close();
    outer.close();
    hole.close();
    smallerHole.close();
  }
}
