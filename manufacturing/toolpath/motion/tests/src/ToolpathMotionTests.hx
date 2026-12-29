import materia.motion.path.CornerBlender;
import materia.motion.path.GeometricPath;
import materia.motion.path.PathPoint;
import materia.motion.program.MotionOp;
import materia.motion.testing.MotionKitTestSupport;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.motion.ToolpathMotionBinding;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.TravelEnvelope;
import materia.toolpath.tool.ToolLibrary;
import std.Int64;
class ToolpathMotionTests {
  static function acceptsBinding(binding:Null<ToolpathMotionBinding>):Void {}
  static function pathProgram(ops:Array<ToolpathOp>):ToolpathProgram return ToolpathProgram(ops,
    ToolLibrary(),
    [Setup("1", Vec3(0, 0, 0))]);

  /**
    A printer's travels run at their feed and round their corners; moves of different speeds join in one rounded path
    whose corner arc goes at the slower of the two; the corners it still stops at are counted by reason.
   **/
  static function printerLowering(origin:Provenance):Void {
    function line(from:Array<Float>,
        to:Array<Float>, kind:MoveKind, speed:Float, tolerance:Float):ToolpathOp return ToolpathOp.Move(kind,
      PathGeometry.Line(Vec3(from[0], from[1], 0), Vec3(to[0], to[1], 0)),
      speed,
      tolerance,
      origin);
    function primitives(result:materia.toolpath
      .motion.ToolpathLoweringResult):Array<materia.motion.path.PosePrimitive> {
      final found:Array<materia.motion.path.PosePrimitive> = [];
      final lowered = result.program;
      if (lowered == null) throw "nothing lowered";
      for (op in lowered.ops) {
        if (op is MotionOp.FollowPath(path, _, _, _)) {
          for (primitive in path.primitives) found.push(primitive);
        }
      }
      return found;
    }
    final printer = MachineBinding("work", "x", "y", "z", 0.25, materia.toolpath.motion.ToolpathChannels(""));
    printer.setRapidsAtFeed(true);
    // A cut at 40 mm/s, a corner of 90 degrees, a travel at 150 mm/s: one path of line, arc, line.
    final rounded = ToolpathMotion.lower(pathProgram([
      line([0, 0], [0.02, 0], Cut, 0.04, 0.0001),
      line([0.02, 0], [0.02, 0.02], Rapid, 0.15, 0.0001)
    ]),
      printer);
    final pieces = primitives(rounded);
    if (pieces.length != 3) throw 'a corner between moves of two speeds is rounded, got ${pieces.length} pieces';
    if (Math.abs(pieces[0].speedLimit() - 0.04) > 1e-12
      || Math.abs(pieces[2].speedLimit() - 0.15) > 1e-12) {
      throw "each move keeps its own speed";
    }
    if (Math.abs(pieces[1].speedLimit() - 0.04) > 1e-12) throw "the corner arc goes at the slower of the two moves";
    for (_ in rounded.stops) throw "a rounded corner is not a stop";
    // Without the flag a travel is a rapid: the machine's rapid speed, and an exact stop.
    final mill = ToolpathMotion.lower(pathProgram([
      line([0, 0], [0.02, 0], Cut, 0.04, 0.0001),
      line([0.02, 0], [0.02, 0.02], Rapid, 0.15, 0.0001)
    ]),
      MachineBinding("work", "x", "y", "z", 0.25, materia.toolpath.motion.ToolpathChannels("")));
    final millPieces = primitives(mill);
    if (millPieces.length != 2
      || Math.abs(millPieces[1].speedLimit() - 0.25) > 1e-12 || mill.stops.get("no blend tolerance")
      != 1) {
      throw "a rapid keeps the machine's rapid speed and stops at its corner";
    }
    // A turn of 160 degrees is above the blend limit; a zero tolerance blends nothing.
    final turn = 160.0 * Math.PI / 180.0;
    final sharp = ToolpathMotion.lower(pathProgram([
      line([0, 0], [0.02, 0], Cut, 0.04, 0.0001),
      line([0.02, 0], [0.02 + 0.02 * Math.cos(turn), 0.02 * Math.sin(turn)], Cut, 0.04, 0.0001),
      line([0.02 + 0.02 * Math.cos(turn), 0.02 * Math.sin(turn)], [0.0, 0.05], Cut, 0.04, 0.0)
    ]),
      printer);
    if (sharp.stops.get("turn angle exceeds blend limit") != 1 || sharp.stops.get("no blend tolerance")
      != 1) {
      throw 'stops are counted by reason without the angle in it, got ${[for (reason in sharp.stops.keys()) reason + " " + sharp.stops.get(reason)]}';
    }
  }

  /**
    A printer binding lowers the printing operations: beads drive the extruder along their path (what is laid is what
    is fed, a corner included), the melt rate caps a bead's speed, a retraction is an extruder-only move, a heater
    that is waited for is a barrier, and a heater or fan that is not is an event on the path.
   **/
  static function extruderLowering(origin:Provenance):Void {
    final machine = MachineBinding("work", "x", "y", "z", 0.25, materia.toolpath.motion.ToolpathChannels(""));
    machine.setRapidsAtFeed(true);
    final printer = materia.toolpath.motion.PrinterBinding("e", 0.00175, 0.00365, 1.0e-8);
    printer.bind(3);
    machine.setPrinter(printer);
    final area = 8.0e-8;
    function line(from:Array<Float>, to:Array<Float>, kind:MoveKind,
        speed:Float):ToolpathOp return ToolpathOp.Move(kind,
      PathGeometry.Line(Vec3(from[0], from[1], 0), Vec3(to[0], to[1], 0)),
      speed,
      0.0001,
      origin);
    final result = ToolpathMotion.lower(pathProgram([
      ToolpathOp.Heat("bed", materia.toolpath.path.HeatSetpoint.Temperature(60.0), true, origin),
      ToolpathOp.Heat("hotend", materia.toolpath.path.HeatSetpoint.Temperature(200.0), false, origin),
      ToolpathOp.Fan("part", 0.5, origin),
      ToolpathOp.Deposit(area, 4.5e-4, 2.0e-4, origin),
      line([0, 0], [0.02, 0], Cut, 0.2),
      line([0.02, 0], [0.02, 0.02], Cut, 0.2),
      ToolpathOp.DepositOff(origin),
      line([0.02, 0.02], [0.0, 0.02], Rapid, 0.15),
      ToolpathOp.FilamentMove(-0.001, 0.03, origin)
    ]),
      machine);
    final motion = result.program;
    if (motion == null) throw "a print lowers to a program";
    final kinds:Array<String> = [];
    var drive:Null<materia.motion.path.DistanceDrive> = null;
    var capped = 0.0;
    final eventChannels:Array<String> = [];
    for (op in motion.ops) {
      switch op {
        case SetOutput(channel, _):
          kinds.push("set " + channel);
        case WaitInput(channel, _, _):
          kinds.push("wait " + channel);
        case MoveJ(JointOffset(joint, delta), options, _):
          kinds.push("offset");
          if (joint != 3 || Math.abs(delta - (-0.001 / 0.00365)) > 1e-9
            || Math.abs(options.maxVelocity - 0.03 / 0.00365)
            > 1e-9) {
            throw "a retraction turns the extruder by the filament over the gear radius, at the speed asked";
          }
        case FollowPath(path, _, _, events):
          kinds.push("path");
          drive = path.drive;
          for (primitive in path.primitives) {
            if (primitive.speedLimit() < 0.14) capped = primitive.speedLimit();
          }
          for (event in events) eventChannels.push(event.channel);
        case _:
      }
    }
    if (kinds.join(",") != "set heater.bed.target,wait heater.bed.at_temperature,path,offset" && kinds.join(",")
      != "set heater.bed.target,wait heater.bed.at_temperature,path,set heater.hotend.target,offset") {
      throw 'the print lowers to a barrier for the bed, a path and a retraction, got ${kinds.join(",")}';
    }
    if (drive == null || drive.joint != 3) throw "the beads drive the extruder joint";
    // 0.04 m of bead; the 90 degree corner is rounded and the arc feeds what the trimmed ends would have.
    final expected = 0.04 * area / printer.filamentArea() / 0.00365;
    if (Math.abs(drive.total() - expected)
      > 1e-9 * expected) {
      throw 'the extruder is fed what the beads lay: ${drive.total()} against $expected';
    }
    if (Math.abs(capped - 1.0e-8 / area)
      > 1e-12) {
      throw 'the melt rate caps a bead at ${1.0e-8 / area} m/s, got $capped';
    }
    // Each is required: the fan is an event on the path, and the hotend's target is one too or is set before it.
    if (!eventChannels.contains("fan.part")) throw 'a fan is an event on the path, got $eventChannels';
    if (!eventChannels.contains("heater.hotend.target") && !kinds.contains("set heater.hotend.target"))
      throw 'a heater not waited for is set, not waited for, got ${kinds.join(",")} and $eventChannels';
    // Without a printer binding the printing operations are refused.
    var refused = false;
    try ToolpathMotion.lower(pathProgram([
      ToolpathOp.Heat("bed", materia.toolpath.path.HeatSetpoint.Temperature(60.0), true, origin)
    ]),
      MachineBinding("work", "x", "y", "z", 0.25, materia.toolpath.motion.ToolpathChannels(""))) catch (_:Exception)
      refused = true;
    if (!refused) throw "a mill has no heaters";
  }

  static function main():Void {
    PressureAdvanceLimitsTests.main();
    MergeBudgetTests.main();
    SpindleDriveTests.run();
    if (std.process.Environment.variable("TOOLPATH_MERGE_BUDGET_ONLY") == "1") {
      PathMergeBudgetChecks.run(PathMergeBudgetChecks.fixture());
      return;
    }
    if (std.process.Environment.variable("TOOLPATH_WIRE_PROCESS_ONLY") == "1") {
      WireProcessTests.run();
      return;
    }
    if (std.process.Environment.variable("TOOLPATH_WIRE_TRAJECTORY_ONLY") == "1") {
      WireTrajectoryTests.run();
      return;
    }
    if (std.process.Environment.variable("TOOLPATH_WIRE_BINDING_ONLY") == "1") {
      WireBindingTests().run();
      return;
    }
    if (std.process.Environment.variable("TOOLPATH_VIRTUAL_CNC_ONLY") == "1") {
      ToolpathProcessTests().testVirtualCncProgram();
      println('Virtual CNC tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    final wireChecks = WirePathTests.run();
    WireTrajectoryTests.run();
    WireProcessTests.run();
    println('Wire path planning tests passed ($wireChecks assertions)');
    if (std.process.Environment.variable("TOOLPATH_WIRE_ONLY") == "1") return;
    WireBindingTests().run();
    RapidClearanceTests.main();
    acceptsBinding(null);
    final origin = Provenance.cam(7, "face:2");
    final machine = MachineBinding("work", "x", "y", "z", 0.2, materia.toolpath.motion.ToolpathChannels(""));
    final wireProgram = ToolpathProgram([
      ToolpathOp.Move(Cut,
        Ruled(Line(Vec3(0, 0, 0), Vec3(1, 0, 0)), Line(Vec3(0, 0, 1), Vec3(0.5, 0, 1))),
        0.01,
        0,
        origin)
    ],
      ToolLibrary(),
      [
        Setup("wire",
          Vec3(0, 0, 0),
          null,
          materia.toolpath.setup.WireFrame(Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 1, 0), 0, 1))
      ]);
    var wireError = "";
    try ToolpathMotion.lower(wireProgram, machine) catch (error:Exception) wireError = '$error';
    if (!wireError.contains("cam:7") || !wireError.contains("wire motion binding"))
      throw 'Point motion must refuse paired stations with provenance: $wireError';
    final result = ToolpathMotion.lower(pathProgram([
      ToolpathOp.Spindle(Clockwise, 12000, origin),
      ToolpathOp.Move(Cut, PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)), 0.01, 0, origin),
      ToolpathOp.Coolant(false, false, origin),
      ToolpathOp.End(origin)
    ]),
      machine);
    if (result.program == null || result.diagnostics.length != 0) throw "lowering failed";
    var pathIndex = -1;
    for (index in 0...result.program.ops.length) {
      if (result.program.ops[index] is MotionOp.FollowPath(_, _, _, _)) {
        pathIndex = index;
      }
    }
    if (pathIndex < 0 || result.sourceMap.provenanceAt(pathIndex,
      0.005) != origin || result.sourceMap.entriesFor(origin).length < 3) {
      throw "path provenance lost";
    }
    machine.setTravel(TravelEnvelope(Vec3(-0.01, -0.01, -0.01), Vec3(0.005, 0.01, 0.01)));
    var rejected = false;
    try ToolpathMotion.lower(pathProgram([ToolpathOp.Move(Cut,
      PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)), 0.01, 0, origin)]),
      machine) catch (error:Exception) {
      rejected = '$error'.contains("X travel");
    }
    if (!rejected) throw "machine travel was not checked";
    machine.setTravel(null);
    // Printing waits for a printer binding; its markers take no motion.
    final markers = ToolpathMotion.lower(pathProgram([
      ToolpathOp.Layer(0, 0.0002, origin),
      ToolpathOp.Feature(Perimeter, origin),
      ToolpathOp.PrintObject("a", true, origin),
      ToolpathOp.Move(Cut, PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)), 0.01, 0, origin)
    ]),
      machine);
    if (markers.program == null || markers.diagnostics.length != 0) throw "printing markers must not change lowering";
    for (printing in [
      ToolpathOp.Deposit(8e-8, 4.5e-4, 2e-4, origin),
      ToolpathOp.DepositOff(origin),
      ToolpathOp.FilamentMove(-0.001, 0.03, origin),
      ToolpathOp.Heat("hotend", materia.toolpath.path.HeatSetpoint.Temperature(210), true, origin),
      ToolpathOp.Fan("part", 1.0, origin)
    ]) {
      rejected = false;
      try ToolpathMotion.lower(pathProgram([printing]),
        machine) catch (error:Exception) rejected = '$error'.contains("need a printer binding");
      if (!rejected) throw "printing operations must be refused until a printer binding lowers them";
    }
    final probeOps = [ToolpathOp.Move(Cut,
      PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)),
      0.01,
      0.0,
      origin)];
    function endX(workOrigin:Vec3):Float {
      final placed = ToolpathProgram(probeOps, ToolLibrary(), [Setup("1", workOrigin)]);
      final lowered = ToolpathMotion.lower(placed, machine);
      final motion:materia.motion.program.MotionProgram = lowered.program ?? throw Exception("Missing motion");
      if (motion == null) throw "probed setup produced no motion";
      for (op in motion.ops) {
        if (op is MotionOp.FollowPath(path, _, _, _)) {
          return path.poseAt(path.length()).x;
        }
      }
      throw "probed setup produced no path";
    }
    if (Math.abs(endX(Vec3(0.003, 0, 0)) - endX(Vec3(0,
      0, 0)) - 0.003) > 1e-9) {
      throw "probed origin must move the lowered path by the probe difference";
    }
    final robotBinding = PathMergeBudgetChecks.fixture();
    final blueprint = robotBinding.blueprint;
    PathMergeBudgetChecks.run(robotBinding);
    final compiled = robotBinding.compile(pathProgram([ToolpathOp.Move(Cut,
      PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)),
      0.01,
      0,
      Provenance.cam(8))]),
      [for (_ in blueprint.model.joints) 0.0],
      Int64.ofInt(1));
    if (compiled.blocks.length == 0) throw "robot binding produced no plans";
    compiled.dispose();
    // A rapid down that carries straight on as a slower plunge is one motion; the exact
    // corner after it is where the machine stops.
    final entryOps = [
      ToolpathOp.Move(Rapid,
        PathGeometry.Line(Vec3(0, 0, 0.012), Vec3(0, 0, 0.006)),
        0.0,
        0.0,
        Provenance.cam(9)),
      ToolpathOp.Move(Cut,
        PathGeometry.Line(Vec3(0, 0, 0.006), Vec3(0, 0, 0.002)),
        0.002,
        0.0,
        Provenance.cam(10)),
      ToolpathOp.Move(Cut,
        PathGeometry.Line(Vec3(0, 0, 0.002), Vec3(0.01, 0, 0.002)),
        0.01,
        0.0,
        Provenance.cam(11))
    ];
    final entry = ToolpathMotion.lower(pathProgram(entryOps), robotBinding.machine).program;
    if (entry == null || entry.ops.length != 1) throw "moves without a barrier must lower to one path";
    switch entry.ops[0] {
      case MotionOp.FollowPath(path, _, feed, _):
        final speeds = [for (primitive in path.primitives) primitive.speedLimit()];
        if (speeds.join(",") != "0.08,0.002,0.01"
          || feed != 0.08) {
          throw 'each move keeps its own speed, got $speeds under $feed';
        }
      case _:
        throw "entry path missing";
    }
    final entryStart = [for (_ in blueprint.model.joints) 0.0];
    final zAxis = blueprint.axes[2];
    for (slot in 0...zAxis.jointIds.length) {
      entryStart[[for (joint in blueprint.model.joints) joint.id]
        .indexOf(zAxis.jointIds[slot])] = zAxis.jointScales[slot] * 0.012;
    }
    final entryPlans = robotBinding.compile(pathProgram(entryOps), entryStart, Int64.ofInt(1));
    var planCount = 0;
    for (block in entryPlans.blocks) planCount += block.plans.length;
    entryPlans.dispose();
    if (planCount != 2) throw 'the plunge must follow the rapid without stopping, got $planCount plans';
    final corners = CornerBlender.blendPerCorner(GeometricPath.lines([
      PathPoint(0.0, 0.0),
      PathPoint(0.01, 0.0),
      PathPoint(0.01, 0.01),
      PathPoint(0.02, 0.01)
    ]),
      [0.0001, 0.0005],
      Math.PI * 5.0 / 6.0);
    if (corners.path.primitives.length != 5) throw "both per-corner tolerances must blend";
    final first = corners.path.primitives[1];
    final second = corners.path.primitives[3];
    if (Math.abs(first.curvatureAt(first.length() * 0.5)) <= Math.abs(second.curvatureAt(second.length()
      * 0.5))) {
      throw "smaller corner tolerance must create a tighter G2 blend";
    }
    for (tolerance in [0.0, 0.0001]) {
      final tangentResult = ToolpathMotion.lower(pathProgram([
        ToolpathOp.Move(Cut, PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.05, 0, 0)), 0.01, tolerance, origin),
        ToolpathOp.Move(Cut,
          PathGeometry.Arc(Vec3(0.05, 0.02, 0), 0.02, -Math.PI * 0.5, Math.PI * 0.5),
          0.01,
          tolerance,
          origin)
      ]),
        MachineBinding("work", "x", "y", "z", 0.2, materia.toolpath.motion.ToolpathChannels("")));
      final tangentProgram = tangentResult.program;
      if (tangentProgram == null || tangentProgram.ops.length != 1) throw "Tangent contour must remain one authored op";
      switch tangentProgram.ops[0] {
        case FollowPath(path, _, _, _):
          final expectedSections = tolerance == 0.0 ? 2 : 1;
          if (materia.motion.robot.ProgramCompiler.timingSections(path).length
            != expectedSections) {
            throw "A tangent curvature step must stop unless a G2 transition fits";
          }
        case _:
          throw "Tangent contour did not lower to a path";
      }
    }
    final eventResult = ToolpathMotion.lower(pathProgram([
      ToolpathOp.Move(Cut, PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)), 0.01, 0.0002, origin),
      ToolpathOp.Coolant(true, false, origin),
      ToolpathOp.Move(Cut, PathGeometry.Line(Vec3(0.01, 0, 0), Vec3(0.01, 0.01, 0)), 0.01, 0.0004, origin)
    ]),
      MachineBinding("work", "x", "y", "z", 0.2, materia.toolpath.motion.ToolpathChannels("")));
    final eventProgram:materia.motion.program.MotionProgram = eventResult.program
      ?? throw Exception("Missing event program");
    if (eventProgram == null || eventProgram.ops.length != 1) throw "coolant added a motion stop";
    switch eventProgram.ops[0] {
      case MotionOp.FollowPath(_, _, _, events):
        if (events.length != 2 || events[0].channel != "coolant.mist"
          || events[0].distance <= 0.0) {
          throw "coolant must be a position-tied path event";
        }
      case _:
        throw "blended path missing";
    }
    for (scope in ["first", "second"]) {
      final channels = materia.toolpath.motion.ToolpathChannels(scope);
      final lowered = ToolpathMotion.lower(pathProgram([ToolpathOp.Spindle(Clockwise, 3000, origin)]),
        MachineBinding("work", "x", "y", "z", 0.2, channels));
      final program = lowered.program;
      if (program == null || program.ops.length != 3) throw "Scoped spindle did not lower";
      switch program.ops[0] {
        case SetOutput(channel, _) if (channel == scope + "/spindle.direction"):
        case _:
          throw "Spindle direction escaped its machine scope";
      }
      switch program.ops[1] {
        case SetOutput(channel, _) if (channel == scope + "/spindle.speed"):
        case _:
          throw "Spindle speed escaped its machine scope";
      }
      switch program.ops[2] {
        case WaitInput(channel, _, _) if (channel == scope + "/spindle.at_speed"):
        case _:
          throw "Spindle readiness escaped its machine scope";
      }
    }
    printerLowering(origin);
    extruderLowering(origin);
    final lowering = materia.toolpath.motion.ToolpathLowering(MachineBinding("work",
      "x",
      "y",
      "z",
      0.25,
      materia.toolpath.motion.ToolpathChannels("")));
    switch lowering.tryLower([
      ToolpathOp.Move(Cut, PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)), 0.05, 0.0, origin)
    ]) {
      case Ok(res):
        if (res.program == null) throw "expected lowered program";
      case Err(err):
        throw 'unexpected tryLower error: $err';
    }
    switch lowering.tryLower([
      ToolpathOp.MachineMove(Cut, PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)), 0.05, 0.0, origin)
    ]) {
      case Err(UnprojectedMachineMove(_)):
      case other:
        throw 'expected UnprojectedMachineMove, got $other';
    }
    switch lowering.tryLower([
      ToolpathOp.Move(Cut,
        PathGeometry.Ruled(PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)),
        PathGeometry.Line(Vec3(0, 0, 0.01), Vec3(0.01, 0, 0.01))),
        0.05,
        0.0,
        origin)
    ]) {
      case Err(MissingWireBinding(_)):
      case other:
        throw 'expected MissingWireBinding, got $other';
    }
    println("ToolpathKit Motion tests passed (26 assertions)");
    println('Toolpath accuracy tests passed (${ToolpathAccuracyTests.run()} assertions)');
    MachiningRunTests.run();
    ToolpathScenarioTests.main();
  }
}
