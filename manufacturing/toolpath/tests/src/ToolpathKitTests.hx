import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.ArcFitting;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ProvenanceKind;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.setup.TravelEnvelope;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;

class ToolpathKitTests {
  static function main():Void {
    // This non-quadrant arc makes length * samples / samples exceed length
    // by one floating-point step. The terminal sample is the exact endpoint.
    final endpointArc = PathGeometry.Arc(Vec3(0, 0, 0), 0.0035, 0, -0.8410686705678702);
    materia.toolpath.geometry.GeometryOffset.validateProfile([
      Vec3(1, 1, 0),
      Vec3(2, 1, 0),
      Vec3(2, 2, 0),
      Vec3(1, 2, 0)
    ],
      [endpointArc],
      0,
      false);
    var outsideRejected = false;
    try GeometryTools.pointAt(endpointArc, GeometryTools.length(endpointArc)
      + 1e-10) catch (error:Exception) outsideRejected = '$error'.contains("outside its length");
    if (!outsideRejected) throw "genuinely out-of-range geometry queries remain invalid";
    final line = PathGeometry.Line(Vec3(0, 0, 0), Vec3(3, 4, 0));
    if (GeometryTools.length(line) != 5) throw "line length";
    if (GeometryTools.pointAt(line, 2.5).x != 1.5) throw "line midpoint";
    if (GeometryTools.extremeDistances(line).join(",") != "0,5") throw "a line is extreme at its ends";
    // From 45 to 225 degrees, an arc of radius 2 reaches furthest in Y and then in -X on the way.
    final half = PathGeometry.Arc(Vec3(0, 0, 0), 2, Math.PI / 4, Math.PI);
    final furthest = [for (distance in GeometryTools.extremeDistances(half)) GeometryTools.pointAt(half, distance)];
    if (furthest.length != 4 || !furthest.any(point -> Math.abs(point.y - 2) < 1e-9)
      || !furthest.any(point -> Math.abs(point.x + 2) < 1e-9)) {
      throw "an arc is extreme where it crosses an axis";
    }
    if (Provenance(2, 3, 1).kind != ProvenanceKind.GCode) throw "G-code provenance";
    if (Provenance.cam(4).operationIndex != 4 || Provenance.cam(4).kind != ProvenanceKind.Cam) throw "CAM provenance";
    if (Provenance.cam(4, "face:2").operationId != "cam:4" || Provenance.cam(4,
      "face:2").featureRef != "face:2") {
      throw "CAM feature reference";
    }
    final move = ToolpathOp.Move(MoveKind.Cut, line, 0.01, 0.0001, Provenance.cam(4));
    switch move {
      case Move(Cut, _, feed, tolerance, _):
        if (feed != 0.01 || tolerance != 0.0001) throw "move parameters";
      case _:
        throw "move kind";
    }
    switch ToolpathOp.Spindle(Clockwise, 12000, Provenance.cam(4)) {
      case Spindle(Clockwise, rpm, _) if (rpm == 12000):
      case _:
        throw "spindle state";
    }
    switch ToolpathOp.Coolant(true, false, Provenance.cam(4)) {
      case Coolant(true, false, _):
      case _:
        throw "coolant state";
    }
    final halfArc = ToolpathOp.Move(Cut,
      PathGeometry.Arc(Vec3(0, 0, 0), 1, 0, Math.PI), 0.01, 0, Provenance.cam(5));
    final violations = TravelEnvelope(Vec3(-2, -2, -1),
      Vec3(2, 0.5, 1)).check(ToolpathProgram([halfArc],
      ToolLibrary(),
      [Setup("1", Vec3(0, 0, 0))]));
    if (violations.length != 1
      || violations[0].axis != 1 || violations[0].provenance.operationIndex != 5) {
      throw "arc extreme travel violation";
    }
    final library = ToolLibrary();
    final first = Setup("1", Vec3(0, 0, 0));
    var rejected = false;
    try ToolpathProgram([], library, []) catch (_:Exception) rejected = true;
    if (!rejected) throw "empty setup list accepted";
    rejected = false;
    try ToolpathProgram([], library, [first, first]) catch (_:Exception) rejected = true;
    if (!rejected) throw "duplicate setup accepted";
    rejected = false;
    try ToolpathProgram([ToolpathOp.SetSetup("missing",
      Provenance.cam(6))], library, [first]) catch (_:Exception) rejected = true;
    if (!rejected) throw "unknown setup accepted";
    rejected = false;
    try first.validate([], library) catch (_:Exception) rejected = true;
    if (!rejected) throw "stock validation accepted an unstocked setup";
    final placed = ToolpathProgram([ToolpathOp.Move(Cut,
      PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)), 0.01, 0, Provenance.cam(7))],
      library,
      [Setup("1", Vec3(0.1, 0, 0))]);
    final placedViolations = TravelEnvelope(Vec3(-0.05, -1, -1), Vec3(0.05, 1, 1)).check(placed);
    if (placedViolations.length != 1 || placedViolations[0].axis != 0 || placedViolations[0].provenance.operationIndex
      != 7) {
      throw "travel check must place work geometry and preserve provenance";
    }
    // Travel is checked at the controlled point: G43 lifts it by the active length.
    final measured = ToolLibrary();
    measured.set(Tool(3, 0.04, 0.006));
    final lifted = ToolpathProgram([
      ToolpathOp.ToolChange(3, Provenance.cam(8)),
      ToolpathOp.ToolLengthOffset(3, 0.04, Provenance.cam(8)),
      ToolpathOp.Move(Cut,
        PathGeometry.Line(Vec3(0, 0, 0), Vec3(0, 0, -0.03)),
        0.01,
        0,
        Provenance.cam(8))
    ],
      measured,
      [Setup("1", Vec3(0, 0, 0))]);
    if (TravelEnvelope(Vec3(-1, -1,
      0), Vec3(1, 1, 1)).check(lifted).length != 0) {
      throw "travel check must lift G43 moves to the gauge line";
    }
    final frame = ToolpathFrame.of(lifted);
    for (op in lifted.ops) frame.advance(op);
    if (frame.toMachine()[2] != 0.04
      || frame.tipShift() != 0.0 || frame.toolNumber != 3) {
      throw "frame tracks the tool and its G43 length";
    }
    // A wrong H length moves the real tip, and stock validation sees it.
    final shortH = ToolpathProgram([
      ToolpathOp.ToolChange(3, Provenance.cam(9)),
      ToolpathOp.ToolLengthOffset(3, 0.035, Provenance.cam(9)),
      ToolpathOp.Move(Cut,
        PathGeometry.Line(Vec3(0, 0, 0), Vec3(0, 0, -0.018)),
        0.01,
        0,
        Provenance.cam(9))
    ],
      measured,
      [Setup("1", Vec3(0, 0, 0))]);
    rejected = false;
    try Setup("1", Vec3(0, 0, 0),
      SetupStock({
        minX: -1,
        maxX: 1,
        minY: -1,
        maxY: 1,
        top: 0,
        bottom: -0.02,
        safeZ: 0.01
      })).validate(shortH.ops, measured) catch (_:Exception) rejected = true;
    if (!rejected) throw "validation must cut at the physical tip under a wrong H length";
    // A valid short finishing arc whose last subdivision rounds one ulp beyond its length.
    // Stock/fixture validation must still inspect its exact endpoint without relaxing pointAt's domain.
    final finishingTools = ToolLibrary();
    finishingTools.set(Tool(1, 0.01, 0.0002));
    final finishingArc = PathGeometry.Arc(Vec3(0, 0, -0.001),
      0.0004915744041504617, -1.6057845633756542, 1.6407727999546478);
    Setup("1", Vec3(0, 0, 0), SetupStock({
      minX: -0.01,
      maxX: 0.01,
      minY: -0.01,
      maxY: 0.01,
      top: 0,
      bottom: -0.002,
      safeZ: 0.001
    }))
      .validate([
        ToolpathOp.ToolChange(1, Provenance.cam(10)),
        ToolpathOp.ToolLengthOffset(1, 0.01, Provenance.cam(10)),
        ToolpathOp.Move(Cut, finishingArc, 0.01, 0, Provenance.cam(10))
      ], finishingTools);
    final profile = CutterProfile.bullNose(0.006, 0.001, 0.02).withShank(0.005, 0.01).withHolder(0.02, 0.015);
    final decoded = CutterProfile.decode(profile.encode());
    if ('${decoded.segments}' != '${profile.segments}') throw "cutter profile codec round trip";
    rejected = false;
    try CutterProfile.decode([[0.0, 7.0, 0, 0, 1, 0]]) catch (_:Exception) rejected = true;
    if (!rejected) throw "cutter profile codec rejects unknown zones";
    // Arc fitting: a polygonized circle becomes one arc, a hexagon stays lines,
    // and an S-curve becomes two arcs turning opposite ways.
    function polygon(sides:Int, radius:Float, centerX:Float = 0.0,
        from:Float = 0.0, sweep:Float = 6.283185307179586):Array<Vec3> return [for (k in 0...(sides + 1))
      Vec3(centerX + radius * Math.cos(from + sweep * k / sides),
      radius * Math.sin(from + sweep * k / sides),
      -0.002)];
    function cuts(points:Array<Vec3>,
        span:Provenance):Array<ToolpathOp> return [for (k in 1...points.length) ToolpathOp.Move(Cut,
      PathGeometry.Line(points[k - 1], points[k]),
      0.01,
      0.0,
      span)];
    final span = Provenance.cam(10);
    final circle = ArcFitting.fit(cuts(polygon(64, 0.005), span), 0.00002);
    switch circle {
      case [Move(Cut, Arc(center, radius, _, sweep), _, _, _)]:
        if (Math.abs(radius - 0.005) > 1e-12
          || Math.abs(Math.abs(sweep) - 2 * Math.PI) > 1e-9 || center.distanceTo(Vec3(0,
          0,
          -0.002)) > 1e-12) {
          throw "a polygonized circle fits its own circle";
        }
      case _:
        throw 'a polygonized circle becomes one arc, got $circle';
    }
    if (ArcFitting.fit(cuts(polygon(6, 0.005), span), 0.00002).length != 6) throw "a hexagon is not rounded";
    final s = polygon(32, 0.005, 0.0, Math.PI, -Math.PI);
    final second = polygon(32, 0.005, 0.01, Math.PI, Math.PI);
    final curve = ArcFitting.fit(cuts(s.concat(second.slice(1)), span), 0.00002);
    switch curve {
      case [Move(Cut, Arc(_, _, _, firstSweep), _, _, _), Move(Cut, Arc(_, _, _, nextSweep), _, _, _)]:
        if (!(firstSweep < 0.0 && nextSweep > 0.0)) throw "an S-curve turns one way, then the other";
      case _:
        throw 'an S-curve becomes two arcs, got ${curve.length} operations';
    }
    final coverage = ToolpathCoreCoverage.run() + PrinterOpCoverage.run() + BeadSectionTests.run()
      + RuledPathTests.run()
      + HotWireMaterialTests.run() + WireKerfTests.run() + SceneWireCuttingTests.run()
      + MachiningArtifactTests.run() + PrintingArtifactTests.run();
    println('ToolpathKit tests passed (${24 + coverage} assertions)');
  }
}
