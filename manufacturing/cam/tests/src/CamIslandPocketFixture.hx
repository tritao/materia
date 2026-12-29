import materia.cad.modeling.Curve;
import materia.cad.modeling.Part;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cam.CamCastingContours;
import materia.cam.CamJob;
import materia.casting.CastingProfiles;
import materia.spatial.Vec3;
import materia.stock.CutMoves;
import materia.stock.Stock;
import materia.stock.StockLattice;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.tool.Tool;

/** Generated plate pocket with a central raised boss. */
class CamIslandPocketFixture {
  public static function run(check:(Bool, String) -> Void):Void {
    final outer = rectangle(0, 0, 40, 30);
    final boss = rectangle(15, 11, 25, 19);
    final sketch = Sketch.face(outer, [boss]);
    final face = sketch.shape.faces().at(0);
    final tool = Tool(10, 0, 0.002);
    final program = CamJob(0.005,
      10000).pocketFace(face, tool, -0.002, 0.005, 0.001, 0.001,
      {unit: "mm", chordToleranceMetres: 0.00005, plungeFeed: 0.001}).finish();
    var hasFaceRef = false;
    for (op in program.ops) {
      if (op is Move(_, _, _, _, provenance)) {
        if (provenance.featureRef == 'face:${face.index}' && provenance.operationId != null) hasFaceRef = true;
      }
    }
    check(hasFaceRef, "face pocket preserves CAD face reference");
    final machine = CamTestRig();
    machine.toolLibrary.set(tool);
    final lowered = CamTestLowering.lower(program, machine);
    check(lowered.program != null && lowered.diagnostics.length == 0, "island pocket lowers through MotionKit");
    var hasPocketSpan = false;
    for (entry in lowered.sourceMap.entries) {
      if (entry.provenance.line == 1) hasPocketSpan = true;
    }
    check(hasPocketSpan, "island pocket keeps its operation source span");

    var left = -1;
    var right = -1;
    var bossFinishing = 0;
    var ramps = 0;
    var plunges = 0;
    for (index in 0...program.ops.length) {
      switch program.ops[index] {
        case Move(kind, Line(a, b), speed, _, _) if ((kind == Plunge || kind == Ramp) && b.z < a.z - 1e-9):
          final xy = Math.sqrt(Math.pow(b.x - a.x, 2) + Math.pow(b.y - a.y, 2));
          if (xy > 1e-9) {
            ramps++;
            check(Math.abs(speed - 0.005) < 1e-10 && (a.z - b.z) / xy <= 0.1 + 1e-9 && outsideBoss(a) && outsideBoss(b),
              "island pocket ramps within the allowed clearing region");
          } else {
            plunges++;
            check(Math.abs(speed - 0.001) < 1e-10, "island pocket vertical entry uses configured plunge feed");
          }
        case Move(Cut, Line(a, b), _, _, _) if (Math.abs(a.z + 0.002) < 1e-9
          && Math.abs(b.z + 0.002) < 1e-9 && Math.abs(a.y - 0.015) < 1e-9 && Math.abs(b.y - 0.015) < 1e-9):
          if (a.x < 0.015 && b.x < 0.015) left = index;
          if (a.x > 0.025 && b.x > 0.025) right = index;
        case Move(Cut, Arc(center, _, _, _), _, _, _) if (Math.abs(center.z + 0.002) < 1e-9
          && center.x >= 0.015 && center.x <= 0.025 && center.y >= 0.011 && center.y <= 0.019):
          bossFinishing++;
        case _:
      }
    }
    check(left >= 0 && right > left, "boss splits the middle clearing row into two passes");
    check(bossFinishing == 4, "island boundary gets four rounded outside finishing corners");
    check(ramps > 0 && plunges > 0, "island pocket uses ramps where possible and slow plunges in short spans");
    var retracted = false;
    for (index in (left + 1)...right) {
      switch program.ops[index] {
        case Move(Retract, Line(a, b), _, _, _) if (a.z < 0 && b.z >= 0.005 - 1e-9):
          retracted = true;
        case _:
      }
    }
    check(retracted, "tool retracts before crossing the raised boss");
    simulate(program, tool, check);
    neutralContours(tool, machine, check);

    final cutterRadius = tool.diameter * 0.5;
    for (op in program.ops) {
      if (op is Move(Cut, geometry, _, _, _)) {
        final start = GeometryTools.pointAt(geometry, 0);
        final end = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
        if (Math.abs(start.z - end.z) > 1e-9) continue;
        for (fraction in [0.0, 0.25, 0.5, 0.75, 1.0]) {
          final point = GeometryTools.pointAt(geometry, GeometryTools.length(geometry) * fraction);
          check(outsideBoss(point) && bossDistance(point) >= cutterRadius - 1e-8,
            "island pocket keeps the full cutter outside the boss");
        }
      }
    }
    for (ix in 0...40) {
      for (iy in 0...30) {
        final point = Vec3((ix + 0.5) * 0.001, (iy + 0.5) * 0.001, -0.002);
        if (!outsideBoss(point)) continue;
        var best = Math.POSITIVE_INFINITY;
        for (op in program.ops) {
          if (op is Move(Cut, geometry, _, _, _)) {
            final start = GeometryTools.pointAt(geometry, 0);
            final end = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
            if (Math.abs(start.z + 0.002) > 1e-9 || Math.abs(end.z + 0.002) > 1e-9) continue;
            switch geometry {
              case Line(a, b):
                best = Math.min(best, segmentDistance(point, a, b));
              case Arc(_, _, _, _):
                for (sample in 0...65) {
                  final position = GeometryTools.pointAt(geometry, GeometryTools.length(geometry) * sample / 64);
                  best = Math.min(best, point.distanceTo(position));
                }
              case _:
            }
          }
        }
        check(best <= cutterRadius + 0.00001, 'island pocket covers the plate grid point ${point.x},${point.y}: $best');
      }
    }

    final imported = machine.compileDetailed(machine.export(program, CamTestSetup.standard()));
    check(imported.diagnostics.length == 0 && imported.program.ops.length == program.ops.length,
      "island pocket G-code recompiles with the same operation count");
    for (index in 0...program.ops.length) {
      switch [program.ops[index], imported.program.ops[index]] {
        case [Move(Cut, a, feedA, _, _), Move(Cut, b, feedB, _, _)]:
          check(Math.abs(feedA - feedB) < 1e-8, "island pocket G-code preserves ramp and plunge feeds");
          for (fraction in [0.0, 0.5, 1.0]) {
            final original = GeometryTools.pointAt(a, GeometryTools.length(a) * fraction);
            final reparsed = GeometryTools.pointAt(b, GeometryTools.length(b) * fraction);
            check(original.distanceTo(reparsed) < 1e-8, "island pocket G-code preserves geometry");
          }
        case [Move(_, a, _, _, _), Move(_, b, _, _, _)]:
          for (fraction in [0.0, 0.5, 1.0]) {
            final original = GeometryTools.pointAt(a, GeometryTools.length(a) * fraction);
            final reparsed = GeometryTools.pointAt(b, GeometryTools.length(b) * fraction);
            check(original.distanceTo(reparsed) < 1e-8, "island pocket G-code preserves geometry");
          }
        case _:
      }
    }
    final secondBoss = rectangle(5, 5, 9, 9);
    final twoBossSketch = Sketch.face(outer, [boss, secondBoss]);
    final twoBossFace = twoBossSketch.shape.faces().at(0);
    final twoBossProgram = CamJob(0.005, 10000).pocketFace(twoBossFace, tool, -0.001, 0.005, 0.001).finish();
    check(CamTestLowering.lower(twoBossProgram, machine).diagnostics.length == 0,
      "face pocket supports two separate islands");
    for (op in twoBossProgram.ops) {
      if (op is Move(Cut, geometry, _, _, _)) {
        final a = GeometryTools.pointAt(geometry, 0);
        final b = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
        if (Math.abs(a.z - b.z) > 1e-9) continue;
        for (fraction in [0.0, 0.5, 1.0]) {
          final point = GeometryTools.pointAt(geometry, GeometryTools.length(geometry) * fraction);
          final x = Math.max(0.005, Math.min(0.009, point.x));
          final y = Math.max(0.005, Math.min(0.009, point.y));
          check(Math.sqrt(Math.pow(point.x - x, 2) + Math.pow(point.y - y, 2)) >= cutterRadius - 1e-8,
            "second island retains cutter-radius clearance");
        }
      }
    }
    twoBossFace.close();
    twoBossSketch.close();
    secondBoss.close();

    final tightBoss = rectangle(1, 11, 10, 19);
    final tightSketch = Sketch.face(outer, [tightBoss]);
    final tightFace = tightSketch.shape.faces().at(0);
    final rejectedJob = CamJob(0.005, 10000);
    var rejected = false;
    try rejectedJob.pocketFace(tightFace,
      Tool(11, 0, 0.004), -0.001, 0.005, 0.001) catch (_:Exception) rejected = true;
    check(rejected, "pocket rejects an island closer than the cutter radius to the wall");
    rejected = false;
    try rejectedJob.finish() catch (_:Exception) rejected = true;
    check(rejected, "rejected island pocket leaves no partial CAM operation");
    tightFace.close();
    tightSketch.close();
    tightBoss.close();
    face.close();
    sketch.close();
    outer.close();
    boss.close();
  }

  static function verticesJson(groups:Array<Array<Vec3>>):String {
    return std.json.Json.print(std.json.JsonValue.List([for (group in groups) std.json.JsonValue.List([
      for (p in group) std.json.JsonValue.Object(std.json.JsonObject.of([
        std.json.JsonField("x", std.json.JsonValue.Number(p.x)),
        std.json.JsonField("y", std.json.JsonValue.Number(p.y)),
        std.json.JsonField("z", std.json.JsonValue.Number(p.z))
      ]))
    ])]));
  }

  static function neutralContours(tool:Tool, machine:CamTestRig, check:(Bool, String) -> Void):Void {
    final outer = CamCastingContours.fromProfile(CastingProfiles.rectangle(0, 0, 40, 30), 0.00005);
    final island = CamCastingContours.fromProfile(CastingProfiles.rectangle(15, 11, 10, 8), 0.00005);
    final before = verticesJson([outer.vertices, island.vertices]);
    final program = CamJob(0.005, 10000).pocketContours(outer,
      [island],
      tool,
      -0.002,
      0.005,
      0.001,
      {stepDown: 0.001, plungeFeed: 0.001, featureRef: "neutral-pocket"}).finish();
    var source = true;
    var moves = 0;
    for (operation in program.ops) {
      if (operation is Move(_, _, _, _, span)) {
        moves++;
        source = source && span.featureRef == "neutral-pocket" && span.operationId != null;
      }
    }
    check(moves > 0 && source, "neutral island clearing retains its source identity on every move");
    check(verticesJson([outer.vertices, island.vertices]) == before,
      "island clearing leaves its caller's neutral contour vertices intact");
    final lowered = CamTestLowering.lower(program, machine);
    check(lowered.program != null && lowered.diagnostics.length == 0,
      "neutral contour clearing lowers through the existing motion pipeline");
    var exactArcs = 0;
    for (operation in program.ops) {
      if (operation is Move(Cut, Arc(_, radius, _, _), _, _, _)) {
        exactArcs++;
        check(Math.abs(radius - tool.diameter / 2) < 1e-10,
          "neutral island finishing retains the exact compensated corner radius");
      }
    }
    check(exactArcs == 8, "both depth levels retain four exact island-corner arcs with arc fitting disabled");
    simulate(program, tool, (ok, message) -> check(ok, "neutral contours: " + message));
    final roundIsland = CamCastingContours.fromProfile(CastingProfiles.circle(20, 15, 6), 0.00005);
    final roundProgram = CamJob(0.005, 10000).pocketContours(outer,
      [roundIsland],
      tool,
      -0.002,
      0.005,
      0.001,
      {stepDown: 0.001, plungeFeed: 0.001, featureRef: "round-island"}).finish();
    simulate(roundProgram, tool, (ok, message) -> check(ok, "round neutral island: " + message), true);
    final plain = CamJob(0.005,
      10000).pocket(outer, tool, -0.001, 0.005, 0.001, 0.001,
      {plungeFeed: 0.001, featureRef: "neutral-plain"}).finish();
    final empty = CamJob(0.005, 10000).pocketContours(outer,
      [],
      tool,
      -0.001,
      0.005,
      0.001,
      {stepDown: 0.001, plungeFeed: 0.001, featureRef: "neutral-plain"}).finish();
    check(machine.export(plain, CamTestSetup.standard()) == machine.export(empty, CamTestSetup.standard()),
      "an empty island list preserves the existing pocket's complete CNC program");
    final raised = CamCastingContours.fromProfile(CastingProfiles.rectangle(15, 11, 10, 8), 0.00005, {z: 0.001});
    final wrongPlane = CamJob(0.005, 10000);
    var message = "";
    try wrongPlane.pocketContours(outer,
      [raised], tool, -0.001, 0.005, 0.001) catch (error:Exception) message = '$error';
    check(message.contains("must share a work plane"), "neutral pocket rejects islands in a different work plane");
    message = "";
    try wrongPlane.finish() catch (error:Exception) message = '$error';
    check(message.contains("CAM job has no operations"), "plane rejection leaves no partial CAM operation");
    final outside = CamCastingContours.fromProfile(CastingProfiles.rectangle(45, 11, 10, 8), 0.00005);
    final invalid = CamJob(0.005, 10000);
    message = "";
    try invalid.pocketContours(outer,
      [outside], tool, -0.001, 0.005, 0.001) catch (error:Exception) message = '$error';
    check(message.contains("crosses its source contour"),
      "neutral pocket rejects an island outside its removal boundary");
    message = "";
    try invalid.finish() catch (error:Exception) message = '$error';
    check(message.contains("CAM job has no operations"), "containment rejection leaves no partial CAM operation");
    message = "";
    try CamJob(0.005,
      10000).pocketContours(outer, null, tool, -0.001, 0.005, 0.001) catch (error:Exception) message = '$error';
    check(message.contains("needs an island contour list"),
      "a missing island list is not silently treated as empty");
  }

  /**
    Cuts the program from a plate with StockKit and compares it with the
    finished part: nothing gouged, no rapid through stock, no shank contact,
    and leftover only in the pocket's four inside corners.
   **/
  static function simulate(program:materia.toolpath.path.ToolpathProgram,
      tool:Tool,
      check:(Bool, String) -> Void,
      roundBoss:Bool = false):Void {
    final solids:Array<Part> = [];
    defer {
      for (solid in solids) solid.close();
    }
    function box(width:Float, depth:Float, height:Float, x:Float, y:Float, z:Float):Part {
      final local = Part.box(width, depth, height, Min, Min, Min);
      final placed = local.translated(Vector(x, y, z));
      solids.push(local);
      solids.push(placed);
      return placed;
    }
    final blank = box(0.05, 0.04, 0.01, -0.005, -0.005, -0.01);
    var boss:Part;
    if (roundBoss) {
      final cylinder = Part.cylinder(0.006, 0.005);
      boss = cylinder.translated(Vector(0.02, 0.015, -0.003));
      solids.push(cylinder);
      solids.push(boss);
    } else {
      boss = box(0.01, 0.008, 0.005, 0.015, 0.011, -0.003);
    }
    final pocket = box(0.04, 0.03, 0.003, 0, 0, -0.002).subtract(boss);
    final part = blank.subtract(pocket);
    final mesh = part.shape.tessellate(1e-6, 0.1);
    solids.push(pocket);
    solids.push(part);
    // Rays off the part's round coordinates.
    final lattice = StockLattice({
      originX: -0.00487,
      originY: -0.00491,
      originZ: -0.00987,
      spacing: 0.00025,
      countX: 200,
      countY: 160,
      countZ: 40
    });
    final target = materia.stock.cad.CadStock.fromMesh(lattice, mesh);
    final stock = Stock.box(lattice, -0.005, -0.005, -0.01, 0.045, 0.035, 0);
    final report = stock.cut(CutMoves.fromProgram(program));
    check(report.rapidContacts().length == 0, "island pocket never rapids through stock");
    check(report.collisions().length == 0, "island pocket keeps the shank out of the stock");
    // Walls gouged sideways show only on the X and Y grids.
    for (along in stock.compareAll(target)) {
      check(along.deepestGouge() < 1e-9,
        'island pocket does not gouge its part along ${along.grid.axis} (deepest ${along.deepestGouge()})');
    }
    final comparison = stock.compare(target);
    check(comparison.thickestLeftover() <= 0.002 + 1e-12, "island pocket leaves nothing thicker than its depth");
    // A round cutter leaves a fillet of its radius in each inside corner of
    // the outer wall, (1 - pi / 4) r^2 each; the boss's corners are outside
    // corners. At 0.25 mm rays each fillet is about three rays.
    final r = tool.diameter / 2;
    final fillets = (4 - Math.PI) * r * r * 0.002;
    check(Math.abs(comparison.leftoverVolume() - fillets) <= 0.25 * fillets,
      'island pocket leftover is the corner fillets: ${comparison.leftoverVolume()} vs $fillets');
    target.dispose();
    stock.dispose();
  }

  static function rectangle(x0:Float, y0:Float, x1:Float, y1:Float):Curve return Curve.polyline([
    Vector(x0, y0),
    Vector(x1, y0),
    Vector(x1, y1),
    Vector(x0, y1)
  ],
    true);

  static function outsideBoss(point:Vec3):Bool return point.x <= 0.015
    || point.x >= 0.025 || point.y <= 0.011 || point.y >= 0.019;

  static function bossDistance(point:Vec3):Float {
    final x = Math.max(0.015, Math.min(0.025, point.x));
    final y = Math.max(0.011, Math.min(0.019, point.y));
    return Math.sqrt(Math.pow(point.x - x, 2) + Math.pow(point.y - y, 2));
  }

  static function segmentDistance(point:Vec3, a:Vec3, b:Vec3):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final t = Math.max(0.0, Math.min(1.0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy)));
    return Math.sqrt(Math.pow(point.x - a.x - t * dx, 2) + Math.pow(point.y - a.y - t * dy, 2));
  }
}
