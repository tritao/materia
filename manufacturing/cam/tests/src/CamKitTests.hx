import materia.cam.CamContour;

import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cam.CamJob;
import materia.cam.CamSheetProfiles;
import materia.cam.MillingForces;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;
import std.test.Shards;

class CamKitTests {
  @:threadScoped("assertion count of this test run")
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(actual:Float, expected:Float, message:String,
      tolerance:Float = 1e-8):Void check(Math.abs(actual - expected) <= tolerance,
    '$message: expected $expected, got $actual');

  static function runFoam():Void {
    assertions += FoamKerfFieldTests.run();
    assertions += FoamKerfTraceTests.run();
    assertions += FoamVariableCompensationTests.run();
    assertions += FoamBoundaryDistanceTests.run();
    assertions += FoamOffsetTests.run();
    assertions += FoamCompensationTests.run();
    assertions += RuledLeadClearanceTests.run();
    assertions += WireSweptClearanceTests.run();
    assertions += FoamJobTests.run();
    assertions += FoamMultiWireTests.run();
    assertions += RuledProfilesTests.run();
    assertions += RuledCurvesTests.run();
    assertions += RulednessTests.run();
    assertions += RuledSolidTests.run();
    assertions += HotWireTestPartsTests.run();
  }

  public static function main():Void {
    final only = std.process.Environment.variable("CAM_ONLY");
    if (only == null || only == "materials") {
      assertions += ProcessMaterialCatalogTests.run();
      if (only == "materials") {
        println('Process material catalog tests passed ($assertions assertions)');
        return;
      }
    }
    if (only == "kerf") {
      FoamKerfFieldTests.run();
      FoamKerfTraceTests.run();
      FoamVariableCompensationTests.run();
      FoamBoundaryDistanceTests.run();
      return;
    }
    if (only == "multiwire") {
      FoamMultiWireTests.run();
      return;
    }
    if (only == "hotwire") {
      runFoam();
      println('Hot-wire CAM tests passed ($assertions assertions)');
      return;
    }
    if (only == "island-pocket") {
      CamIslandPocketFixture.run(check);
      println('Island pocket tests passed ($assertions assertions)');
      return;
    }
    if (only == "casting-contours") {
      println('Casting contour tests passed (${CamCastingContourTests.run()} assertions)');
      return;
    }
    if (only == "job-compiler") {
      println('CAM job compiler tests passed (${CamJobCompilerTests.run()} assertions)');
      return;
    }
    if (only == "3d") {
      println('CAM 3D milling tests passed (${Cam3dMillingTests.run()} assertions)');
      return;
    }
    if (only == "turning") {
      println('CAM turning tests passed (${CamTurningTests.run()} assertions)');
      return;
    }
    if (only == "additive") {
      println('Additive slicer tests passed (${AdditiveSlicerTests.run()} assertions)');
      return;
    }
    final everything = Shards.run([
      {name: "CamKitCore", run: runCore},
      {name: "FoamCamTests", run: runFoam},
      {
        name: "CamJobCompilerTests",
        run: () -> println('CAM job compiler tests passed (${CamJobCompilerTests.run()} assertions)')
      },
      {
        name: "Cam3dMillingTests",
        run: () -> println('CAM 3D milling tests passed (${Cam3dMillingTests.run()} assertions)')
      },
      {
        name: "CamTurningTests",
        run: () -> println('CAM turning tests passed (${CamTurningTests.run()} assertions)')
      },
      {name: "HobbingCamTests", run: HobbingCamTests.main},
      {
        name: "SheetNestingChecks",
        run: () -> SheetNestingChecks.run(std.process.Environment.variable("SHEET_NESTING_OUTPUT"))
      },
      {name: "SheetOperationsChecks", run: SheetOperationsChecks.main},
      {
        name: "SheetBlankChecks",
        run: () -> println('Sheet blank checks passed (${SheetBlankChecks.run()} assertions)')
      },
      {
        name: "SheetLegacyChecks",
        run: () -> println('Legacy panel CAM checks passed (${CamToolingPanelTests.run()} assertions)')
      }
    ]);
    if (everything) println('CamKit tests passed ($assertions assertions)');
  }

  static function runCore():Void {
    CamToolingPanelTests.run();
    assertions += CamCastingContourTests.run();
    // One tooth of a two-flute 6 mm mill at 8000 rpm and 1200 mm/min removes a 0.075 mm chip; 2 mm deep
    // in a material of 800 N/mm² that takes 120 N.
    final twoFlute = Tool(1, 0.03, 0.006, null, null, null, {flutes: 2});
    near(MillingForces.peakToothForce(800, twoFlute, 0.02, 8000, 0.002), 120, "milling tooth force is kc · ap · fz");
    final unknownFlutes = Tool(2, 0.03, 0.006);
    var refused = false;
    try MillingForces.peakToothForce(800, unknownFlutes, 0.02, 8000, 0.002) catch (_:Exception) refused = true;
    check(refused, "milling force refuses a tool of unknown flute count");
    // A tended machine's program ends parked at its load position: straight up in machine coordinates, then across.
    final parkTool = Tool(3, 0.0, 0.002);
    final parked = CamJob(0.005, 12000.0).drill([Vec3(0.01, 0.02, 0.0)], parkTool, -0.003, 0.001, 0.002)
      .endAt(Vec3(0.3, 0.1, 0.25)).finish(Setup("1", Vec3(0.1, 0.05, 0.02)));
    final machineMoves:Array<Array<Vec3>> = [];
    for (op in parked.ops) {
      if (op is ToolpathOp.MachineMove(_, Line(from, to), _, _, _)) {
        machineMoves.push([from, to]);
      }
    }
    check(machineMoves.length == 2, "an ended CAM job parks with two machine moves");
    near(machineMoves[0][0].x, 0.11, "the park starts above the last hole in machine X");
    near(machineMoves[0][0].z, 0.025, "the park starts at safe Z plus the work origin");
    near(machineMoves[0][1].x, 0.11, "the park first rises straight up");
    near(machineMoves[0][1].z, 0.25, "the park rises to the load height");
    near(machineMoves[1][1].x, 0.3, "the park ends at the load position");
    check(switch parked.ops[parked.ops.length - 1] {
      case ToolpathOp.End(_): true;
      case _: false;
    }, "the program still ends after parking");
    var low = false;
    try CamJob(0.005, 12000.0).drill([Vec3(0.01, 0.02, 0.0)], parkTool, -0.003, 0.001, 0.002)
      .endAt(Vec3(0.0, 0.0, 0.0)).finish() catch (_:Exception) low = true;
    check(low, "a CAM end position below the last retract is refused");
    final placement:materia.sheet.SheetPartPlacement = {
      id: "gantry-bracket",
      requirementId: "bracket",
      x: 10.0,
      y: 10.0,
      width: 20.0,
      height: 10.0,
      rotation: 0,
      regionId: "sheet-a"
    };
    final contour = CamSheetProfiles.placement(placement, "mm");
    final sheetPlan:materia.sheet.SheetCutPlan = {
      schemaVersion: 1,
      id: "gantry-sheet",
      revision: 1,
      stockSpecId: "aluminium",
      stockSpecRevision: 1,
      stockSpecFingerprint: "fixture",
      lengthUnit: "mm",
      kerf: 2.0,
      edgeMargin: 0.0,
      requirements: [],
      placements: [placement],
      cuts: [],
      retainedRegionIds: []
    };
    near(CamSheetProfiles.fromPlan(sheetPlan, "gantry-bracket").signedArea,
      contour.signedArea,
      "manufacturingkit sheet plan feeds CAM directly");
    near(contour.vertices[0].x, 0.01, "sheet placement X becomes metres");
    near(contour.signedArea, 0.0002, "sheet rectangle area");
    final sketch = ConstrainedSketch();
    final coordinates = [[10.0, 10.0], [30.0, 10.0], [30.0, 20.0], [10.0, 20.0]];
    for (index in 0...4) {
      sketch.addPoint(SketchPoint('p$index', coordinates[index][0], coordinates[index][1]));
      sketch.addConstraint(SketchConstraint.fixed('fixed$index', 'p$index'));
      sketch.addEntity(SketchEntity.line('edge$index', 'p$index', 'p${(index + 1) % 4}'));
    }
    final fromSketch = CamContour.fromSketch(sketch, sketch.solve());
    near(fromSketch.signedArea, contour.signedArea, "solved cadkit sketch becomes a CAM contour");
    final cadFace = Sketch.polygon([Vector(10, 10), Vector(30, 10), Vector(30, 20), Vector(10, 20)]);
    final face = cadFace.shape.faces().at(0);
    final fromFace = CamContour.fromFace(face);
    near(Math.abs(fromFace.signedArea), Math.abs(contour.signedArea), "cadkit face edges become a CAM contour");
    face.close();
    cadFace.close();

    final tool = Tool(2, 0.0, 0.002);
    final job = CamJob(0.005, 12000.0);
    job.profile(contour, tool, -0.002, 0.01);
    job.pocket(contour, tool, -0.001, 0.01, 0.001);
    job.drill([Vec3(0.015, 0.015, 0.0), Vec3(0.025, 0.015, 0.0)], tool, -0.003, 0.001, 0.005);
    final program = job.finish();
    final moveKinds = Map<String, Bool>();
    for (op in program.ops) {
      if (op is ToolpathOp.Move(kind, _, _, _, _)) {
        moveKinds.set('$kind', true);
      }
    }
    for (kind in ["Cut", "Plunge", "Ramp", "Link", "Retract"]) check(moveKinds.exists(kind), 'CAM emits $kind moves');
    check(program.ops.length > 30, "profile, pocket rings, and drills create ordered CNC geometry");
    var outsideArcs = 0;
    for (op in program.ops) {
      if (op is ToolpathOp.Move(Cut, PathGeometry.Arc(_, radius, _, sweep), _, _, span)) {
        if (span.line == 1) {
          outsideArcs++;
          near(radius, 0.001, "outside profile joins by cutter radius");
          near(sweep, Math.PI * 0.5, "outside profile corner sweep");
        }
      }
    }
    check(outsideArcs == 4, "rectangular outside profile has one round join per corner");
    final stepped = CamJob(0.005, 12000.0).profile(contour, tool, -0.005, 0.01, "outside", 0.002).finish();
    final levels:Array<Float> = [];
    for (op in stepped.ops) {
      if (op is ToolpathOp.Move(Cut, PathGeometry.Arc(center, _, _, _), _, _, _)) {
        if (levels.length == 0 || Math.abs(center.z - levels[levels.length - 1]) > 1e-9) levels.push(center.z);
      }
    }
    check(levels.length == 3, "5 mm profile uses three depth levels");
    near(levels[0], -0.002, "first profile depth");
    near(levels[1], -0.004, "second profile depth");
    near(levels[2], -0.005, "final profile depth");
    for (x in 11...30) {
      for (y in 11...20) {
        final sample = Vec3(x * 0.001, y * 0.001, -0.001);
        var best = Math.POSITIVE_INFINITY;
        for (op in program.ops) {
          if (op is ToolpathOp.Move(Cut, PathGeometry.Line(a, b), _, _, span)) {
            if (span.line == 2 && Math.abs(a.z + 0.001) < 1e-9 && Math.abs(b.z + 0.001) < 1e-9) {
              best = Math.min(best,
                distanceToLine(sample, a, b));
            }
          }
        }
        check(best <= tool.diameter * 0.5 + 1e-8, 'pocket clears grid point $x,$y within cutter radius');
      }
    }
    final concave = CamContour([
      Vec3(0, 0, 0),
      Vec3(0.02, 0, 0),
      Vec3(0.02, 0.01, 0),
      Vec3(0.01, 0.005, 0),
      Vec3(0, 0.01, 0)
    ]);
    check(CamJob(0.005, 12000.0).pocket(concave, tool, -0.001, 0.01, 0.001).finish().ops.length > 0,
      "concave pocket clearing generates cutter passes");
    final machine = CamTestRig();
    machine.toolLibrary.set(tool);
    final lowered = CamTestLowering.lower(program, machine);
    check(lowered.diagnostics.length == 0 && lowered.program != null,
      "CAM IR lowers directly to executable MotionKit paths");
    final tight = CamTestRig();
    tight.setTravelEnvelope([0.0, 0.0, -0.01], [0.02, 0.02, 0.01]);
    var travelMessage = "";
    try CamTestLowering.lower(program, tight) catch (error:Exception) travelMessage = '$error';
    check(travelMessage.contains("X travel") && travelMessage.contains("cam:1"),
      "direct CAM lowering checks machine travel with operation source span");
    var hasProfileSpan = false;
    var hasPocketSpan = false;
    var hasDrillSpan = false;
    for (entry in lowered.sourceMap.entries) {
      if (entry.provenance.line == 1) hasProfileSpan = true;
      if (entry.provenance.line == 2) hasPocketSpan = true;
      if (entry.provenance.line == 3) hasDrillSpan = true;
    }
    check(hasProfileSpan && hasPocketSpan && hasDrillSpan, "CAM source map identifies each authored operation");
    // A fitted open arc must retain the authored endpoint even when samples only
    // approximately lie on a circle. Otherwise the next arc's relative I/J is wrong.
    final samples = [for (index in 0...13) Vec3(0.04 + 0.002 * Math.cos(index * Math.PI / 24),
      0.02 + 0.002 * Math.sin(index * Math.PI / 24),
      -0.001)];
    samples[12] = Vec3(samples[12].x + 0.000005, samples[12].y, samples[12].z);
    final sampleSpan = Provenance.cam(99);
    final sampled:Array<ToolpathOp> = [for (index in 1...samples.length) ToolpathOp.Move(Cut,
      PathGeometry.Line(samples[index - 1], samples[index]),
      0.01,
      0.0,
      sampleSpan)];
    final fitted = materia.toolpath.path.ArcFitting.fit(sampled, 0.00002);
    check(fitted.length == 1, "an approximate open circle still fits one arc");
    switch fitted[0] {
      case Move(_, geometry, _, _, _):
        near(GeometryTools.pointAt(geometry, 0).distanceTo(samples[0]), 0, "fitted arc retains its start", 1e-12);
        near(GeometryTools.pointAt(geometry, GeometryTools.length(geometry)).distanceTo(samples[12]),
          0,
          "fitted arc retains its end",
          1e-12);
      case _:
        throw "expected a fitted cutting move";
    }
    final gcode = machine.export(program, CamTestSetup.standard());
    final parsed = machine.compileDetailed(gcode);
    check(parsed.diagnostics.length == 0, 'CAM G-code recompiles: ${parsed.diagnostics}');
    check(parsed.program.ops.length == program.ops.length, "CAM round trip keeps the operation count");
    for (index in 0...program.ops.length) equalOp(program.ops[index], parsed.program.ops[index], index);
    final cadProgram = CamJob(0.005, 12000.0).profile(fromFace, tool, -0.002, 0.01).finish();
    final cadCode = machine.export(cadProgram, CamTestSetup.standard());
    final cadBack = machine.compileDetailed(cadCode);
    check(cadBack.diagnostics.length == 0, 'CAD-to-CAM round trip recompiles: ${cadBack.diagnostics}');
    check(cadBack.program.ops.length == cadProgram.ops.length, "CAD-to-CAM round trip keeps operation count");
    for (index in 0...cadProgram.ops.length) equalOp(cadProgram.ops[index], cadBack.program.ops[index], index);
    check(gcode.contains("T2 M6")
      && gcode.contains("S12000 M3") && gcode.contains("M5") && gcode.contains("M2"),
      "LinuxCNC export includes tool, spindle, and program commands");
    final switchMachine = CamTestRig();
    switchMachine.controller.setWorkOffset(54, 0.1, 0.0, 0.0);
    switchMachine.controller.setWorkOffset(55, 0.2, 0.0, 0.0);
    final source = Provenance.cam(99);
    final switchedProgram = ToolpathProgram([
      ToolpathOp.SetSetup("1", source),
      ToolpathOp.Move(Rapid,
        PathGeometry.Line(Vec3(0.0, 0.0, 0.01), Vec3(0.01, 0.0, 0.01)),
        0.0,
        0.0,
        source),
      ToolpathOp.SetSetup("2", source),
      ToolpathOp.Move(Rapid,
        PathGeometry.Line(Vec3(-0.09, 0.0, 0.01), Vec3(0.01, 0.0, 0.01)),
        0.0,
        0.0,
        source),
      ToolpathOp.End(source)
    ],
      ToolLibrary(),
      [Setup("1", Vec3(0.1, 0, 0)), Setup("2", Vec3(0.2, 0, 0))]);
    final switchCode = switchMachine.export(switchedProgram,
      Setup("1", Vec3(0.1, 0, 0), SetupStock({
        minX: -0.2, maxX: 0.2, minY: -0.1, maxY: 0.1, top: 0.0, bottom: -0.01, safeZ: 0.005
      })));
    check(switchCode.contains("G54") && switchCode.contains("G55"), "setup switches write G54 and G55");
    final switchedBack = switchMachine.compileDetailed(switchCode);
    check(switchedBack.diagnostics.length == 0, 'G54/G55 round trip recompiles: ${switchedBack.diagnostics}');
    final setupIds:Array<String> = [];
    var lastWorkX = 0.0;
    for (op in switchedBack.program.ops) {
      switch op {
        case ToolpathOp.SetSetup(id, _):
          setupIds.push(id);
        case ToolpathOp.Move(_, PathGeometry.Line(_, end), _, _, _):
          lastWorkX = end.x;
        case _:
      }
    }
    check(setupIds.join(",") == "1,2", "G54/G55 round trip keeps setup IDs");
    near(lastWorkX, 0.01, "G55 round trip keeps the work endpoint");
    CamGeneratedFixtures.run(check);
    CamIslandPocketFixture.run(check);
    CamPocketEntryFixture.run(check);
    CamSafeTravelFixture.run(check);
    CamMeasuredToolFixture.run(check);
    CamArcFixture.run(check);
    CamSetupFixture.run(check);
    CamIndexedFixture.run(check);
    CamSurfaceFixture.run(check);
    assertions += AdditiveSlicerTests.run();
  }

  static function equalOp(left:ToolpathOp, right:ToolpathOp, index:Int):Void {
    switch [left, right] {
      case [ToolpathOp.Move(kindA, a, speedA, blendA, _), ToolpathOp.Move(kindB, b, speedB, blendB, _)]:
        final travelA = kindA == Rapid || kindA == Link || kindA == Retract;
        final travelB = kindB == Rapid || kindB == Link || kindB == Retract;
        check(travelA == travelB, 'move class $index');
        equalGeometry(a, b, index);
        if (!travelA) {
          near(speedA, speedB, 'feed $index', 1e-8);
          near(blendA, blendB, 'blend $index');
        }
      case [ToolpathOp.ToolChange(a, _), ToolpathOp.ToolChange(b, _)]:
        check(a == b, 'tool change $index');
      case [ToolpathOp.Spindle(channelA, valueA, _), ToolpathOp.Spindle(channelB, valueB, _)]:
        check(channelA == channelB, 'spindle channel $index');
        near(valueA, valueB, 'spindle value $index');
      case [ToolpathOp.End(_), ToolpathOp.End(_)]:
        check(true, 'end $index');
      case _:
        throw 'CAM round trip changed operation $index';
    }
  }

  static function equalGeometry(a:PathGeometry, b:PathGeometry, index:Int):Void {
    near(GeometryTools.length(a), GeometryTools.length(b), 'geometry length $index', 1e-8);
    for (fraction in [0.0, 0.25, 0.5, 0.75, 1.0]) {
      final first = GeometryTools.pointAt(a, GeometryTools.length(a) * fraction);
      final second = GeometryTools.pointAt(b, GeometryTools.length(b) * fraction);
      near(first.distanceTo(second), 0.0, 'geometry sample $index/$fraction', 1e-8);
    }
  }

  static function distanceToLine(point:Vec3, a:Vec3, b:Vec3):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final denominator = dx * dx + dy * dy;
    final fraction = denominator == 0.0 ? 0.0 : Math.max(0.0,
      Math.min(1.0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / denominator));
    return point.distanceTo(Vec3(a.x + fraction * dx, a.y + fraction * dy, point.z));
  }
}
