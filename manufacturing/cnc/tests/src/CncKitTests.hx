import CncTestCompiler.CncTestCompileResult;
import materia.cnc.CncDiagnostic.CncSeverity;
import materia.cnc.CncDialect;
import materia.cnc.CncPost;
import materia.cnc.CncPost.CncPostDialect;
import materia.cnc.CncWriter;
import materia.motion.path.ArcSegment;
import materia.motion.path.CircularSegment;
import materia.motion.path.PosePrimitive;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import materia.toolpath.geometry.ArcPlane;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.tool.Tool;

class CncKitTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(actual:Float, expected:Float, message:String,
      tolerance:Float = 1e-9):Void check(Math.abs(actual - expected) <= tolerance,
    '$message: expected $expected, got $actual');
  /** Every lowered path primitive, in program order: moves between barriers share one path. */
  static function primitives(program:MotionProgram):Array<PosePrimitive> {
    final result:Array<PosePrimitive> = [];
    for (op in program.ops) {
      if (op is MotionOp.FollowPath(path, _, _, _)) {
        for (primitive in path.primitives) result.push(primitive);
      }
    }
    return result;
  }
  static function endOf(primitive:PosePrimitive):Transform3 return primitive.waypointAt(primitive.length()).pose;
  static function rejects(machine:CncTestRig, source:String, expected:String):Void {
    var error = "";
    try CncTestCompiler(machine).compile(source) catch (caught:Exception) error = '$caught';
    check(error.contains(expected), 'expected "$expected" in "$error"');
  }
  static function hasError(result:CncTestCompileResult, line:Int, fragment:String):Bool {
    for (diagnostic in result.diagnostics) {
      if (diagnostic.severity == Error
        && diagnostic.span.line == line && diagnostic.message.contains(fragment)) {
        return true;
      }
    }
    return false;
  }

  static function rotaryProgram(joint:String):ToolpathProgram {
    final at = Provenance.cam(0);
    return ToolpathProgram([ToolpathOp.PositionJoint(joint, Math.PI / 2, at), ToolpathOp.End(at)],
      materia.toolpath.tool.ToolLibrary(), [Setup("1", Vec3(0.0, 0.0, 0.0))]);
  }

  static function rotaryAxisWords():Void {
    final controller = materia.cnc.CncController();
    for (axis in ["A", "B", "C"]) {
      check(CncWriter.write(rotaryProgram(axis), controller).contains('G0 ${axis}90\n'), '$axis indexes as $axis');
    }
    controller.setRotaryAxis("trunnion/C");
    check(CncWriter.write(rotaryProgram("trunnion/C"), controller).contains("G0 C90\n"), "a bound C joint");
    controller.setRotaryAxis("table");
    check(CncWriter.write(rotaryProgram("table"), controller).contains("G0 A90\n"), "an unnamed bound joint is A");
    var error = "";
    try CncWriter.write(rotaryProgram("V"), controller) catch (caught:Exception) error = '$caught';
    check(error.contains('unknown rotary axis "V"'), 'unknown axis is named: $error');
  }

  static function postDialects():Void {
    final program = rotaryProgram("B");
    check(CncPost.write(program, LinuxCnc).contains("G0 B90"), "LinuxCNC post");
    final grbl = CncPost.write(program, Grbl);
    check(grbl.contains("G0 B90") && !grbl.contains("G64"), "GRBL post");
    final fanuc = CncPost.write(program, Fanuc, null, 7, "test sheet");
    check(fanuc.startsWith("%\nO0007 (TEST SHEET)\n") && fanuc.contains("G0 B90") && fanuc.endsWith("M30\n%\n"),
      "Fanuc post");
    final at = Provenance.cam(0);
    final turning = ToolpathProgram([ToolpathOp.Move(materia.toolpath.path.MoveKind.Rapid,
      PathGeometry.Line(Vec3(0.02, 0.0, 0.0), Vec3(0.01, 0.0, 0.001)), 0.0, 0.0, at)],
      materia.toolpath.tool.ToolLibrary(), [Setup("1", Vec3(0.0, 0.0, 0.0))]);
    check(CncPost.write(turning, Lathe(true)).contains("G7\n")
      && CncPost.write(turning, Lathe(true)).contains("G0 X20 Z1"), "lathe post in diameter mode");
    check(CncPost.write(turning, Lathe(false)).contains("G0 X10 Z1"), "lathe post in radius mode");
    check(switch CncPost.parseDialect(null) {
      case Ok(LinuxCnc): true;
      default: false;
    }, "the default dialect");
    check(switch CncPost.parseDialect("LinuxCNC", true) {
      case Ok(Lathe(true)): true;
      default: false;
    }, "a turning program takes the lathe post");
    check(switch CncPost.parseDialect("fanuc") {
      case Ok(Fanuc): true;
      default: false;
    }, "Fanuc milling dialect parses");
    check(CncPost.parseDialect("grbl", true).isErr() && CncPost.parseDialect("fanuc", true).isErr()
      && CncPost.parseDialect("bogus").isErr(), "refused dialects");
  }

  /** 3+1 indexing: A positions the configured rotary joint on its own, modal in G90/G91, and round-trips. */
  static function rotaryIndexing():Void {
    final controller = materia.cnc.CncController();
    controller.setRotaryAxis("fourthAxis/A");
    final source = "G21 G90 G54 G0 X10\nG0 A90\nG0 X20\nG91 G0 A-45\nG90\nM2";
    final compiled = materia.cnc.CncCompiler.compileDetailed(source, controller);
    check(compiled.diagnostics.length == 0, "A indexes compile without diagnostics");
    final angles:Array<Float> = [];
    for (op in compiled.program.ops) {
      if (op is ToolpathOp.PositionJoint("fourthAxis/A", position, _)) {
        angles.push(position);
      }
    }
    check(angles.length == 2, "two A indexes become two joint positions");
    near(angles[0], Math.PI / 2, "G90 A90 is a quarter turn");
    near(angles[1], Math.PI / 4, "G91 A-45 is relative to the last index");
    final written = CncWriter.write(compiled.program, controller);
    check(written.contains("G0 A90") && written.contains("G0 A45"),
      "A indexes write back as absolute G0 A words");
    final again = materia.cnc.CncCompiler.compileDetailed(written, controller);
    check(again.diagnostics.length == 0 && again.program.ops.length == compiled.program.ops.length,
      "written indexes compile back");
    for (bad in [
      {source: "G0 A90\nM2", controller: materia.cnc.CncController(), why: "without a rotary axis"},
      {source: "G0 X10 A90\nM2", controller: controller, why: "with X in the block"},
      {source: "G0 X0 Y0 Z5\nG81 X0 Y0 Z-1 R1 F100\nA90\nM2", controller: controller, why: "inside a drilling cycle"}
    ]) {
      check(materia.cnc.CncCompiler.compileDetailed(bad.source, bad.controller).diagnostics.length > 0,
        'A is refused ${bad.why}');
    }
    final interp = materia.cnc.interp.CncInterpreter(materia.cnc.CncController(), Vec3(0, 0, 0));
    final okBlocks = materia.cnc.parse.CncLexer.parse("G21 G90 G0 X10\nM2").blocks;
    switch interp.tryInterpret(okBlocks) {
      case Ok(ops): check(ops.length > 0, "tryInterpret returns ops on valid blocks");
      case Err(errs): throw 'unexpected tryInterpret error: $errs';
    }
    final badBlocks = materia.cnc.parse.CncLexer.parse("G93 X10\nM2").blocks;
    switch interp.tryInterpret(badBlocks) {
      case Err(errs): check(errs.length > 0 && errs[0].severity == CncSeverity.Error,
        "tryInterpret returns error diagnostics");
      case Ok(_): throw "expected Err from tryInterpret on G93";
    }
  }

  /** A, B and C bound together index in G55, and survive a write and recompile. */
  static function rotaryRoundTrip():Void {
    final controller = materia.cnc.CncController();
    for (axis in ["A", "B", "C"]) controller.setRotaryAxis(axis);
    controller.setWorkOffset(55, 0.1, 0.0, 0.0);
    final compiled = materia.cnc.CncCompiler.compileDetailed("G21 G90 G55\nG0 B90\nG0 C-45\nG0 A90 B45\nG91 G0 C15\nM2",
      controller);
    check(compiled.diagnostics.length == 0, 'A, B and C compile: ${compiled.diagnostics}');
    final written = CncWriter.write(compiled.program, controller);
    check(written.contains("G55\n") && written.contains("G0 B90\n") && written.contains("G0 C-45\n"),
      "B and C write back under G55");
    final again = materia.cnc.CncCompiler.compileDetailed(written, controller);
    check(again.diagnostics.length == 0, 'written B and C compile back: ${again.diagnostics}');
    for (program in [compiled.program, again.program]) {
      final joints:Array<String> = [];
      final angles:Array<Float> = [];
      for (op in program.ops) {
        if (op is ToolpathOp.PositionJoint(joint, position, _)) {
          joints.push(joint);
          angles.push(position);
        }
      }
      check(joints.join(",") == "B,C,A,B,C", 'indexed joints in order: $joints');
      for (i => degrees in [90.0, -45.0, 90.0, 45.0, -30.0]) near(angles[i], degrees * Math.PI / 180, 'index $i');
    }
    for (bad in ["G0 B90", "G0 X1 C5", "G28 B0", "G0 X0 Y0 Z5\nG81 X0 Y0 Z-1 R1 F100 C90"]) {
      final refusing = bad == "G0 B90" ? materia.cnc.CncController() : controller;
      check(materia.cnc.CncCompiler.compileDetailed('$bad\nM2', refusing).diagnostics.length > 0, 'refused: $bad');
    }
  }

  public static function main():Void {
    RobotInterfaceTests.run();
    if (CncStartAdmissionTests.main() != 0) throw "CNC start admission tests failed";
    rotaryIndexing();
    rotaryAxisWords();
    rotaryRoundTrip();
    postDialects();
    final machine = CncTestRig("work", "x", "y", "z", 0.2);
    machine.controller.setWorkOffset(54, 0.1, 0.2, 0.0);
    machine.controller.setToolLength(2, 0.012);
    final source = "G21 G90 G54 G17\nS12000 M3\nG0 X0 Y0 Z10\nF600 G1 Z0\n"
      + "G1 X20\nG1 Y20\nG2 X0 Y20 I-10 J0\nG1 Y0\nM5 M9\nM2\n";
    final program = CncTestCompiler(machine).compile(source);
    check(program.ops.length == 4 && primitives(program).length == 6,
      "pocket emits the spindle start and one path of its six moves");
    check(switch program.ops[0] {
      case MotionOp.SetOutput("spindle.direction", _):
        true;
      case _:
        false;
    }, "spindle starts before first motion");
    final rapidEnd = endOf(primitives(program)[0]);
    near(rapidEnd.x, 0.1, "G54 applies X offset");
    near(rapidEnd.z, 0.01, "G0 Z mm converts to metres");
    final switchingMachine = CncTestRig("work", "x", "y", "z", 0.2);
    switchingMachine.controller.setWorkOffset(54, 0.1, 0.0, 0.0);
    switchingMachine.controller.setWorkOffset(55, 0.2, 0.0, 0.0);
    final switched = switchingMachine.compileDetailed("G21 G90 G54 G0 X10\nG55 G0 X10\nM2");
    check(switched.diagnostics.length == 0, "G54/G55 compile without errors");
    near(switched.program.setups[0].workOrigin.x, 0.1, "G54 setup position comes from the controller");
    near(switched.program.setups[1].workOrigin.x, 0.2, "G55 setup position comes from the controller");
    check(switch switched.program.ops[0] {
      case ToolpathOp.SetSetup("1", _):
        true;
      case _:
        false;
    }, "G54 selects setup one");
    check(switch switched.program.ops[2] {
      case ToolpathOp.SetSetup("2", _):
        true;
      case _:
        false;
    }, "G55 selects setup two");
    final switchedWork = switch switched.program.ops[3] {
      case ToolpathOp.Move(Rapid, PathGeometry.Line(_, end), _, _, _):
        end;
      case _:
        throw "G55 work move missing";
    };
    near(switchedWork.x, 0.01, "G55 move stays in work coordinates");
    final switchedMotion = CncTestCompiler(switchingMachine).compile("G21 G90 G54 G0 X10\nG55 G0 X10\nM2");
    var switchedMachineX = 0.0;
    for (op in switchedMotion.ops) {
      if (op is MotionOp.FollowPath(path, _, _, _)) {
        switchedMachineX = path.poseAt(path.length()).x;
      }
    }
    near(switchedMachineX, 0.21, "G55 adapter applies its setup offset");
    var arcs = 0;
    for (primitive in primitives(program)) {
      if (primitive.length() > 0.025) arcs++;
    }
    check(arcs >= 1, "pocket includes an arc path");

    final incremental = CncTestCompiler(machine).compile("G20 G91\nG0 X1\nF60 G1 Y1\nG3 X-1 Y-1 I-1 J0\nM2");
    final incrementalMoves = primitives(incremental);
    near(endOf(incrementalMoves[0]).x, 0.0254, "inch incremental rapid converts to metres");
    near(incrementalMoves[1].speedLimit(), 0.0254, "inch feed converts from units/minute to m/s");
    final modal = CncTestCompiler(machine).compile("G21 G90 G55\nF600 G1 X10\nY10\nG91 X5\nM2");
    final modalEnd = switch modal.ops[modal.ops.length - 1] {
      case MotionOp.FollowPath(path, _, _, _):
        path.poseAt(path.length());
      case _:
        throw "modal program must end in feed motion";
    };
    near(modalEnd.x, 0.015, "G1 and G91 remain modal across lines");
    near(modalEnd.y, 0.01, "Y coordinate uses persisted G1 mode");
    final blend = CncTestCompiler(machine).compile("G21 G90 G64 P1 F600\nG1 X10\nG1 Y10\nG61\nG1 X20\nM2");
    final blended = switch blend.ops[0] {
      case MotionOp.FollowPath(path, _, _, _):
        path;
      case _:
        throw "G64 must emit a path";
    };
    check(blended.authoredGeometry != null, "G64 retains authored geometry for task-space validation");
    near(blended.blendTolerance, 0.001, "G64 P converts to metres");
    final exactLine = blended.primitives[blended.primitives.length - 1];
    check(blend.ops.length == 1 && Math.abs(exactLine.length() - 0.01) < 1e-9,
      "G61 leaves its corner sharp, where the plan stops");
    final inchBlend = CncTestCompiler(machine).compile("G64 P0.1 G20 F60 G1 X1\nG1 Y1\nM2");
    final inchPath = switch inchBlend.ops[0] {
      case MotionOp.FollowPath(path, _, _, _):
        path;
      case _:
        throw "inch G64 must emit a path";
    };
    near(inchPath.blendTolerance, 0.00254, "G64 P uses the block unit mode regardless of word order");

    final tool = CncTestCompiler(machine).compile("G21 G90 G43 H2\nG0 Z10\nT3 M6\nM0\nM2");
    final toolPath = switch tool.ops[0] {
      case MotionOp.FollowPath(path, _, _, _):
        path;
      case _:
        throw "tool-offset rapid is not a path";
    };
    near(toolPath.poseAt(toolPath.length()).z, 0.022, "G43 H applies stored tool length");
    check(switch tool.ops[1] {
      case MotionOp.WaitInput("cnc.tool_change.3", _, _):
        true;
      case _:
        false;
    }, "M6 is a tool-change barrier");
    rejects(machine, "G2 X1 R2", "line 1 column 7");
    rejects(machine, "G41", "line 1 column 1");
    rejects(machine, "G64 P1 G61\nG1 X1 F100", "multiple path-control");
    rejects(machine, "G43 H9", "line 1 column 5");
    final ordered = CncTestCompiler(machine).compile("T1 M6 M3 G0 Z5\nM2");
    check(switch ordered.ops[0] {
      case MotionOp.WaitInput("cnc.tool_change.1", _, null):
        true;
      case _:
        false;
    }, "M6 precedes spindle and has no timeout");
    check(switch ordered.ops[1] {
      case MotionOp.SetOutput("spindle.direction", _):
        true;
      case _:
        false;
    }, "M3 follows tool change");
    check(switch ordered.ops[3] {
      case MotionOp.WaitInput("spindle.at_speed", _, _):
        true;
      case _:
        false;
    }, "spindle start waits for speed feedback");
    check(switch ordered.ops[4] {
      case MotionOp.FollowPath(_, _, _, _):
        true;
      case _:
        false;
    }, "motion follows spindle start");
    final stopped = CncTestCompiler(machine).compile("M3 M8\nM5 M9 G0 X1\nM2");
    check(switch stopped.ops[3] {
      case MotionOp.FollowPath(_, _, _, events):
        events.any(event -> event.channel == "spindle.speed" && event.distance == 0.0);
      case _:
        false;
    }, "M5 spindle stop is tied to path start");
    check(switch stopped.ops[3] {
      case MotionOp.FollowPath(_, _, _, events):
        events.any(event -> event.channel == "coolant.mist" && event.distance == 0.0);
      case _:
        false;
    }, "M9 coolant change is tied to path start");
    check(stopped.ops.length == 4 && switch stopped.ops[3] {
      case MotionOp.FollowPath(_, _, _, _):
        true;
      case _:
        false;
    }, "spindle and coolant changes add no stop before motion");
    final partialCompiler = CncTestCompiler(machine);
    final partial = partialCompiler.compile("G21 G90 G64 P1 F600 G1 X10\nG1 Y10\nG1 Y0\nG1 X20\nM2");
    check(partialCompiler.warnings.length > 0, "unblendable corner warns");
    check(partialCompiler.warnings[0].contains("G-code line 3"), "blend warning names the corner line");
    check(partial.ops.length == 1, "fallback keeps the combined path");
    final strictMachine = CncTestRig("work", "x", "y", "z", 0.2, {
      positionTolerance: 0.0005,
      orientationTolerance: 0.02,
      dialect: CncDialect.LinuxCnc,
      maxBlendTurnAngleRadians: 0.5
    });
    final strictCompiler = CncTestCompiler(strictMachine);
    strictCompiler.compile("G21 G64 P1 F600 G1 X10\nG1 Y10\nM2");
    check(strictCompiler.warnings.length == 1, "machine blend corner limit controls exact stops");
    final circle = CncTestCompiler(machine).compile("G21 G90 F600 G0 X10 Y0\nG2 X10 Y0 I-10 J0\nM2");
    final circleMoves = primitives(circle);
    check(circleMoves.length == 2, "full circle missing");
    near(circleMoves[1].length(), 2 * Math.PI * 0.01, "G2 full circle circumference", 1e-7);
    final arcMachine = CncTestRig("work", "x", "y", "z", 0.2);
    final cw = CncTestCompiler(arcMachine).compile("G21 G91 F600 G2 X10 I5 J0\nM2");
    final ccw = CncTestCompiler(arcMachine).compile("G21 G91 F600 G3 X10 I5 J0\nM2");
    final cwPath = switch cw.ops[0] {
      case MotionOp.FollowPath(path, _, _, _):
        path;
      case _:
        throw "CW arc missing";
    };
    final ccwPath = switch ccw.ops[0] {
      case MotionOp.FollowPath(path, _, _, _):
        path;
      case _:
        throw "CCW arc missing";
    };
    final cwPrimitive = cast(cwPath.primitives[0], materia.motion.path.PoseGeometry);
    final ccwPrimitive = cast(ccwPath.primitives[0], materia.motion.path.PoseGeometry);
    final cwArc = cast(cwPrimitive.geometry, ArcSegment);
    final ccwArc = cast(ccwPrimitive.geometry, ArcSegment);
    check(cwArc.sweepAngle < 0.0 && ccwArc.sweepAngle > 0.0, "CW and CCW sweeps have opposite signs");
    near(cwArc.center.x, 0.005, "G91 I centre is relative to start");
    near(ccwArc.center.x, 0.005, "G91 CCW centre is relative to start");
    rejects(machine, "G21 G90 F600 G0 X10\nG2 X0 Y10 I-10 J0", "arc endpoint is not on its centre circle");
    final relativeTool = CncTestCompiler(machine).compile("G21 G91 G43 H2 G0 Z10\nG49 G0 Z10\nM2");
    final finalRelative = switch relativeTool.ops[relativeTool.ops.length - 1] {
      case MotionOp.FollowPath(path, _, _, _):
        path.poseAt(path.length());
      case _:
        throw "relative G49 motion missing";
    };
    near(finalRelative.z, 0.02, "G43/G49 do not shift relative moves");
    final lengthOps = CncTestCompiler(machine).compileDetailed("G21 G90 G43 H2\nG0 Z10\nG49\nM2").ops;
    final offsets = [for (op in lengthOps) switch op {
      case ToolLengthOffset(number, length, span):
        '$number:$length:${span.line}';
      case _:
        null;
    }].filter(entry -> entry != null);
    check(offsets.length == 2 && offsets[0] == '2:${machine.controller.toolLength(2)}:1' && offsets[1] == "0:0:3",
      "G43 and G49 record the tool length they apply");
    final lowercase = CncTestCompiler(machine).compile("g21 g90 (comment) f600 g1 x1 ; tail\nm30");
    check(lowercase.ops.length == 1, "lowercase and comments parse");
    rejects(machine, "M30\nG0 X1", "code after M2/M30");
    final detailed = CncTestCompiler(arcMachine)
      .compileDetailed("G21 G90 G64 P1 F600 G1 X10\nG1 Y10\nG1 Xoops\nG2 X0 Y0 I0 J0\n" + "G1 X20\nM2\nG1 X30");
    check(detailed.diagnostics.length == 3, "lexer, interpreter, and program-end errors are all reported");
    check(detailed.diagnostics[0].span.line == 3
      && detailed.diagnostics[1].span.line == 4 && detailed.diagnostics[2].span.line == 7,
      "diagnostics retain source order after line recovery");
    check(detailed.diagnostics[0].severity == CncSeverity.Error && detailed.diagnostics[0].code == "CNC_LEX",
      "diagnostics carry severity and stable code");
    check(detailed.program != null && detailed.ops.length >= 4,
      "valid lines still produce preview and executable program");
    final feedGeometry = switch detailed.ops[0] {
      case ToolpathOp.Move(Cut, geometry, _, _, span):
        check(span.line == 1, "IR feed keeps its source span");
        geometry;
      case _:
        throw "first preview operation must be feed";
    };
    near(GeometryTools.length(feedGeometry), 0.01, "IR preview geometry uses metres");
    final previewEnd = GeometryTools.pointAt(feedGeometry, GeometryTools.length(feedGeometry));
    near(previewEnd.x, 0.01, "preview endpoint needs no MotionKit lowering");
    final recoveredGeometry = switch detailed.ops[2] {
      case ToolpathOp.Move(Cut, geometry, _, _, _):
        geometry;
      case _:
        throw "recovered move missing";
    };
    near(GeometryTools.pointAt(recoveredGeometry, 0.0).y,
      0.01,
      "failed arc leaves the modal position at the previous valid line");
    final firstMap = detailed.sourceMap.provenanceAt(0, 0.002);
    final secondMap = detailed.sourceMap.provenanceAt(0, 0.014);
    check(firstMap != null && firstMap.line == 1 && secondMap != null && secondMap.line == 2,
      "distance along a blended MotionOp maps to the authored lines");
    check(detailed.sourceMap.provenanceAt(0, 1.0) == null, "source map rejects distance outside the path");
    final empty = CncTestCompiler(arcMachine).compileDetailed("(nothing)\n");
    check(empty.program == null && empty.diagnostics.length == 1 && empty.diagnostics[0].code == "CNC_EMPTY",
      "empty source has a structured diagnostic");
    final rollback = CncTestCompiler(arcMachine).compileDetailed("G21 G90 F600 G1 X10\nF1 G2 X20 I0 J0\nG1 X20");
    check(rollback.diagnostics.length == 1 && rollback.ops.length == 2,
      "failed block is skipped without discarding later motion");
    final recoveredFeed = switch rollback.ops[1] {
      case ToolpathOp.Move(Cut, _, speed, _, _):
        speed;
      case _:
        throw "feed after error missing";
    };
    near(recoveredFeed, 0.01, "failed block does not commit its feed change");
    final fixtureMachine = CncTestRig("work", "x", "y", "z", 0.2);
    fixtureMachine.controller.setToolLength(1, 0.0);
    fixtureMachine.controller.setToolLength(11, 0.0);
    fixture("freecad-pocket.ngc", fixtureMachine);
    fixture("fusion-drill.ngc", fixtureMachine);
    final compatibility = CncTestCompiler(fixtureMachine).compileDetailed("%\nN10 O100\n/ G0 X1\nG40 G94\nM30\n%");
    check(compatibility.diagnostics.length == 1 && compatibility.diagnostics[0].code == "CNC_BLOCK_DELETE_IGNORED",
      "program delimiters, line numbers, and block delete parse");
    rejects(fixtureMachine, "G93 M2", "G93 inverse-time");
    rejects(fixtureMachine, "G95 M2", "G95 units-per-revolution");
    rejects(fixtureMachine, "G92 X1 M2", "G92 persistent offsets");
    rejects(fixtureMachine, "G21 F600 G2 X10 R4", "radius cannot reach");
    final radiusArc = CncTestCompiler(fixtureMachine).compileDetailed("G21 F600 G2 X10 R6\nM2");
    check(radiusArc.diagnostics.length == 0 && radiusArc.ops.length == 2, "reachable R arc compiles");
    final majorArc = CncTestCompiler(fixtureMachine).compileDetailed("G21 F600 G2 X10 R-6\nM2");
    final minorLength = switch radiusArc.ops[0] {
      case ToolpathOp.Move(Cut, geometry, _, _, _):
        GeometryTools.length(geometry);
      case _:
        throw "minor R arc missing";
    };
    final majorLength = switch majorArc.ops[0] {
      case ToolpathOp.Move(Cut, geometry, _, _, _):
        GeometryTools.length(geometry);
      case _:
        throw "major R arc missing";
    };
    check(majorLength > minorLength && majorLength > Math.PI * 0.006, "negative R selects the major arc");
    fixtureMachine.controller.setHomePosition(28, 0.1, 0.2, 0.3);
    final home = CncTestCompiler(fixtureMachine).compileDetailed("G21 G90 G0 X10 Y10 Z10\nG28 X0\nM2");
    final homeLast = switch home.ops[home.ops.length - 2] {
      case ToolpathOp.MachineMove(Rapid, geometry, _, _, _):
        GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
      case _:
        throw "G28 home motion missing";
    };
    near(homeLast.x, 0.1, "G28 uses stored machine X");
    near(homeLast.y, 0.01, "G28 leaves unspecified Y axis alone");
    final xyHelix = CncTestCompiler(fixtureMachine).compileDetailed("G21 G90 F600 G2 X5 Y5 Z10 I5 J0\nM2");
    check(xyHelix.diagnostics.length == 0, "G17 helix compiles");
    final xyGeometry = switch xyHelix.ops[0] {
      case ToolpathOp.Move(Cut, PathGeometry.Circular(_, _, _, _, ArcPlane.XY, rise), _, _, _):
        near(rise, 0.01, "G17 helix rises on Z");
        switch xyHelix.ops[0] {
          case ToolpathOp.Move(Cut, geometry, _, _, _):
            geometry;
          case _:
            throw "G17 helix missing";
        };
      case _:
        throw "G17 helix needs circular IR";
    };
    final xyEnd = GeometryTools.pointAt(xyGeometry, GeometryTools.length(xyGeometry));
    near(xyEnd.x, 0.005, "G17 helix preview X");
    near(xyEnd.y, 0.005, "G17 helix preview Y");
    near(xyEnd.z, 0.01, "G17 helix preview Z");
    final xyProgram:MotionProgram = xyHelix.program ?? throw Exception("Missing xy program");
    final xyPath = switch xyProgram.ops[0] {
      case MotionOp.FollowPath(path, _, _, _):
        path;
      case _:
        throw "G17 helix path missing";
    };
    final xyPrimitive = cast(xyPath.primitives[0], materia.motion.path.PoseGeometry);
    final xyCircular = cast(xyPrimitive.geometry, CircularSegment);
    near(xyCircular.length(), GeometryTools.length(xyGeometry), "G17 helix lowering keeps 3D length");
    final helixSpan = xyHelix.sourceMap.provenanceAt(0, xyCircular.length() * 0.5);
    check(helixSpan != null && helixSpan.line == 1, "helical path maps to its G-code line");
    final xzCw = CncTestCompiler(fixtureMachine).compileDetailed("G21 G90 G18 F600 G2 X5 Z5 I5 K0\nM2");
    final xzCcw = CncTestCompiler(fixtureMachine).compileDetailed("G21 G90 G18 F600 G3 X5 Z5 I5 K0\nM2");
    final xzCwSweep = switch xzCw.ops[0] {
      case ToolpathOp.Move(Cut, PathGeometry.Circular(_, _, _, sweep, ArcPlane.XZ, _), _, _, _):
        sweep;
      case _:
        throw "G18 CW arc missing";
    };
    final xzCcwSweep = switch xzCcw.ops[0] {
      case ToolpathOp.Move(Cut, PathGeometry.Circular(_, _, _, sweep, ArcPlane.XZ, _), _, _, _):
        sweep;
      case _:
        throw "G18 CCW arc missing";
    };
    check(xzCwSweep > Math.PI && xzCcwSweep < 0.0 && Math.abs(xzCcwSweep) < Math.PI,
      "G18 direction uses LinuxCNC positive-Y viewpoint");
    final xzHelix = CncTestCompiler(fixtureMachine).compileDetailed("G21 G91 G18 F600 G3 X5 Y10 Z5 I5 K0\nM2");
    final xzGeometry = switch xzHelix.ops[0] {
      case ToolpathOp.Move(Cut, g, _, _, _):
        g;
      case _:
        throw "G18 relative helix missing";
    };
    final xzEnd = GeometryTools.pointAt(xzGeometry, GeometryTools.length(xzGeometry));
    near(xzEnd.x, 0.005, "G18 helix preview X");
    near(xzEnd.y, 0.01, "G18 helix rises on Y");
    near(xzEnd.z, 0.005, "G18 helix preview Z");
    final yzHelix = CncTestCompiler(fixtureMachine).compileDetailed("G21 G90 G19 F600 G2 X10 Y5 Z5 J5 K0\nM2");
    final yzGeometry = switch yzHelix.ops[0] {
      case ToolpathOp.Move(Cut, PathGeometry.Circular(_, _, _, sweep, ArcPlane.YZ, rise), _, _, _):
        check(sweep < 0.0, "G19 CW uses positive-X viewpoint");
        near(rise, 0.01, "G19 helix rises on X");
        switch yzHelix.ops[0] {
          case ToolpathOp.Move(Cut, g, _, _, _):
            g;
          case _:
            throw "G19 helix missing";
        };
      case _:
        throw "G19 helix needs circular IR";
    };
    final yzEnd = GeometryTools.pointAt(yzGeometry, GeometryTools.length(yzGeometry));
    near(yzEnd.x, 0.01, "G19 helix preview X");
    near(yzEnd.y, 0.005, "G19 helix preview Y");
    near(yzEnd.z, 0.005, "G19 helix preview Z");
    final xzRadius = CncTestCompiler(fixtureMachine).compileDetailed("G21 G18 F600 G3 X5 Y10 Z5 R5\nM2");
    check(xzRadius.diagnostics.length == 0 && xzRadius.ops.length == 2, "G18 helical R arc compiles");
    rejects(fixtureMachine, "G18 F600 G2 X5 Z5 J1 I5", "G18 arc centre uses I/K");
    rejects(fixtureMachine, "G19 F600 G2 Y5 Z5 I1 J5", "G19 arc centre uses J/K");
    rejects(fixtureMachine, "G17 F600 G2 X5 Y5 K1 I5", "G17 arc centre uses I/J");
    rejects(fixtureMachine, "G18 F600 G2 X10 Z10 I5 K0", "arc endpoint is not on its centre circle");
    final cycles =
      CncTestCompiler(fixtureMachine).compileDetailed("G21 G90 G0 Z10\nF600 G99 G81 X10 Z-5 R2\nX20\nG80\n"
      + "G98 G82 X30 Z-4 R2 P0.2\nG80\nG83 X40 Z-4 R2 Q2\n" + "G80\nG73 X50 Z-4 R2 Q2\nG80\nM2");
    check(cycles.diagnostics.length == 0, "four drilling cycles compile");
    var feeds = 0;
    var retracts = 0;
    var dwells = 0;
    var cycleLine = 0;
    for (op in cycles.ops) {
      switch op {
        case ToolpathOp.Move(Plunge, _, _, _, span):
          feeds++;
          if (span.line == 2) cycleLine++;
        case ToolpathOp.Move(Retract, _, _, _, _):
          retracts++;
        case ToolpathOp.Dwell(_, _):
          dwells++;
        case _:
      }
    }
    check(feeds == 9 && dwells == 1, "G81/G82/G83/G73 expand into feeds and dwell");
    check(retracts >= 4, "drilling cycles mark upward retracts");
    check(cycleLine == 2, "repeated G81 hole uses initiating source span");
    rejects(fixtureMachine, "G21 F600 G83 X0 Z-5 R2 M2", "requires positive Q");
    rejects(fixtureMachine, "G21 F600 G82 X0 Z-5 R2 M2", "requires positive P");
    rejects(fixtureMachine, "G21 G91 G53 G0 X1 M2", "G53 requires G90");
    final activeCycleG53 = CncTestCompiler(machine).compileDetailed("G21 G90 F600 G81 X0 Y0 Z-1 R2\nG53 X0\nG80\nM2");
    check(hasError(activeCycleG53, 2, "G53 requires G80"), "G53 in an active cycle reports its own line");
    var secondLineOps = 0;
    for (op in activeCycleG53.ops) {
      if (op is ToolpathOp.Move(_, _, _, _, span)) {
        if (span.line == 2) secondLineOps++;
      }
    }
    check(secondLineOps == 0, "rejected G53 does not drill another hole");
    rejects(fixtureMachine, "G80 G0 X1\nM2", "multiple motion G codes");
    final endOutputs = CncTestCompiler(fixtureMachine).compileDetailed("S1000 M3 M7 M8\nM30");
    final endOps = endOutputs.ops;
    check(endOps.length >= 3 && switch endOps[endOps.length - 3] {
      case ToolpathOp.Spindle(Off, speed, span) if (speed == 0.0):
        span.line == 2;
      case _:
        false;
    }, "M30 stops spindle speed on the end line");
    check(switch endOps[endOps.length - 3] {
      case ToolpathOp.Spindle(Off, _, _):
        true;
      case _:
        false;
    }, "M30 stops spindle direction");
    check(switch endOps[endOps.length - 2] {
      case ToolpathOp.Coolant(false, _, _):
        true;
      case _:
        false;
    }, "M30 turns off mist coolant");
    check(switch endOps[endOps.length - 2] {
      case ToolpathOp.Coolant(_, false, _):
        true;
      case _:
        false;
    }, "M30 turns off flood coolant before End");
    final m2Outputs = CncTestCompiler(fixtureMachine).compileDetailed("S1000 M3 M8\nM2");
    check(switch m2Outputs.ops[m2Outputs.ops.length - 2] {
      case ToolpathOp.Coolant(_, false, _):
        true;
      case _:
        false;
    }, "M2 also turns off active coolant");
    final compensatedMachine = CncTestRig("work", "x", "y", "z", 0.2);
    compensatedMachine.toolLibrary.set(Tool(2, 0.012, 0.002));
    final compUnsupported = CncTestCompiler(compensatedMachine)
      .compileDetailed("G21 G90 F600 T2 M6\nG0 X0 Y0\nG41 D2 G1 X5\nG1 Y5\n" + "G28\nG81 X5 Y5 Z-1 R2\nG40 G1 X10\nM2");
    check(hasError(compUnsupported, 5, "G28/G30 require G40"), "G28 under cutter compensation reports its own line");
    check(hasError(compUnsupported, 6, "drilling cycles require G40"),
      "drilling cycle under cutter compensation reports its own line");
    near(compensatedMachine.controller.toolLength(2), 0.012, "tool table supplies G43 length");
    near(compensatedMachine.toolLibrary.tool(2).diameter, 0.002, "tool table stores cutter diameter");
    compensatedMachine.controller.setToolLength(2, 0.013);
    near(compensatedMachine.toolLibrary.tool(2).diameter, 0.002, "legacy tool-length setter preserves cutter diameter");
    final inside = CncTestCompiler(compensatedMachine)
      .compileDetailed(std.fs.Files.readText("fixtures/comp-inside.ngc").unwrap());
    check(inside.diagnostics.length == 0, "inside cutter fixture compiles");
    final insideFirst = switch inside.ops[1] {
      case ToolpathOp.Move(Cut, g, _, _, _):
        GeometryTools.pointAt(g, GeometryTools.length(g));
      case _:
        throw "inside first contour missing";
    };
    near(insideFirst.x, 0.019, "inside corner trims first line X");
    near(insideFirst.y, 0.001, "inside corner trims first line Y");
    final insideSecond = switch inside.ops[2] {
      case ToolpathOp.Move(Cut, g, _, _, _):
        GeometryTools.pointAt(g, 0.0);
      case _:
        throw "inside second contour missing";
    };
    near(insideSecond.x, insideFirst.x, "inside corner remains connected X");
    near(insideSecond.y, insideFirst.y, "inside corner remains connected Y");
    final outside = CncTestCompiler(compensatedMachine)
      .compileDetailed(std.fs.Files.readText("fixtures/comp-outside.ngc").unwrap());
    check(outside.diagnostics.length == 0 && outside.ops.length == 6, "outside corner adds a round cutter-radius join");
    final outsideJoin = switch outside.ops[2] {
      case ToolpathOp.Move(Cut, PathGeometry.Arc(_, radius, _, sweep), _, _, _):
        near(sweep, -Math.PI * 0.5, "outside join follows corner turn");
        radius;
      case _:
        throw "outside corner join missing";
    };
    near(outsideJoin, 0.001, "outside join uses cutter radius");
    final rightComp =
      CncTestCompiler(compensatedMachine).compileDetailed("G21 F600 G42 D2 G1 X10\nG1 X20\nG40 G1 X30\nM2");
    final rightStart = switch rightComp.ops[1] {
      case ToolpathOp.Move(Cut, g, _, _, _):
        GeometryTools.pointAt(g, 0.0);
      case _:
        throw "G42 contour missing";
    };
    near(rightStart.y, -0.001, "G42 offsets to the right");
    final loadedComp =
      CncTestCompiler(compensatedMachine).compileDetailed("G21 F600 T2 M6\nG41 G1 X10\nG1 X20\nG40 G1 X30\nM2");
    check(loadedComp.diagnostics.length == 0, "G41 uses the declared loaded tool without D");
    final withControls = CncTestCompiler(compensatedMachine)
      .compileDetailed("G21 F600 G41 D2 G1 X10\nM8\nG1 X20\nG40\nM9\nG1 X30\nM2");
    check(withControls.diagnostics.length == 0 && withControls.ops.length == 6,
      "coolant operations remain ordered around compensated motion");
    final arcComp =
      CncTestCompiler(compensatedMachine).compileDetailed(std.fs.Files.readText("fixtures/comp-arc.ngc").unwrap());
    check(arcComp.diagnostics.length == 0, "arc compensation fixture compiles");
    final arcRadius = switch arcComp.ops[1] {
      case ToolpathOp.Move(Cut, PathGeometry.Arc(_, radius, _, _), _, _, _):
        radius;
      case _:
        throw "compensated arc missing";
    };
    near(arcRadius, 0.009, "G41 offsets CCW arc inward");
    final mixedComp =
      CncTestCompiler(compensatedMachine)
      .compileDetailed(std.fs.Files.readText("fixtures/comp-line-arc.ngc").unwrap());
    check(mixedComp.diagnostics.length == 0, "inside line-to-arc corner offsets without gouging");
    final mixedLineEnd = switch mixedComp.ops[1] {
      case ToolpathOp.Move(Cut, g, _, _, _):
        GeometryTools.pointAt(g, GeometryTools.length(g));
      case _:
        throw "mixed compensated line missing";
    };
    final mixedArcStart = switch mixedComp.ops[2] {
      case ToolpathOp.Move(Cut, g, _, _, _):
        GeometryTools.pointAt(g, 0.0);
      case _:
        throw "mixed compensated arc missing";
    };
    near(mixedLineEnd.distanceTo(mixedArcStart), 0.0, "inside line and arc meet after trimming", 1e-8);
    rejects(compensatedMachine, "G21 F600 G41 D2 G1 X10\nG1 X10.5\nG1 Y10\nG40 G1 Y20\nM2", "gouge at inside corner");
    final xzComp = CncTestCompiler(compensatedMachine)
      .compileDetailed("G21 G18 F600 G41 D2 G1 X10 Z0\nG3 X15 Z5 I5 K0\n" + "G40 G1 X15 Z20\nM2");
    final xzCompRadius = switch xzComp.ops[1] {
      case ToolpathOp.Move(Cut, PathGeometry.Circular(_, radius, _, _, ArcPlane.XZ, _), _, _, _):
        radius;
      case _:
        throw "G18 compensated arc missing";
    };
    near(xzCompRadius, 0.004, "G18 G41 follows positive-Y side convention");
    rejects(compensatedMachine, "G19 G41 D2", "unsupported in G19 YZ plane");
    rejects(compensatedMachine,
      "G21 F600 G41 D2 G1 X0.5\nG1 X10\nG40 G1 X20\nM2",
      "lead-in is shorter than tool radius");
    rejects(compensatedMachine,
      "G21 F600 G41 D2 G1 X10\nG3 X20 Y10 I0 J10\nG40 G1 X21 Y10\nM2",
      "lead-out is shorter than tool diameter");
    compensatedMachine.toolLibrary.set(Tool(3, 0.0, 0.022));
    rejects(compensatedMachine, "G21 F600 G41 D3 G1 X30\nG3 X40 Y10 I0 J10\nG40 G1 X40 Y40\nM2", "gouges arc radius");
    final travelMachine = CncTestRig("work", "x", "y", "z", 0.2);
    travelMachine.setTravelEnvelope([0.0, 0.0, 0.0], [0.02, 0.02, 0.02]);
    final travelResult = CncTestCompiler(travelMachine).compileDetailed("G21 G0 X25\nG0 X10\nM2");
    check(travelResult.diagnostics.length >= 1
      && travelResult.diagnostics[0].code == "CNC_TRAVEL" && travelResult.diagnostics[0].span.line == 1,
      "travel error identifies the G-code line");
    rejects(travelMachine, "G21 F600 G3 X10 Y0 I5 J0", "Y travel");
    writerRoundTrip();
    assertions += PrinterGcodeTests.run();
    assertions += HotWireGcodeTests.run();
    assertions += HotWirePostTests.run();
    assertions += MarlinFoamTests.run();
    println('CncKit tests passed ($assertions assertions)');
  }

  static function writerRoundTrip():Void {
    final machine = CncTestRig("work", "x", "y", "z", 0.2, {initialPosition: [0.0, 0.0, 0.01]});
    machine.controller.setWorkOffset(54, 0.1, 0.0, 0.0);
    machine.controller.setWorkOffset(55, 0.2, 0.0, 0.0);
    machine.toolLibrary.set(Tool(1, 0.0, 0.002));
    final p = Provenance.cam(10);
    final authored = [
      ToolpathOp.SetSetup("1", p),
      ToolpathOp.ToolChange(1, p),
      ToolpathOp.Spindle(Clockwise, 12000, p),
      ToolpathOp.Coolant(true, false, p),
      ToolpathOp.Move(Rapid, PathGeometry.Line(Vec3(-0.1, 0.0, 0.01), Vec3(0.01, 0.0, 0.01)), 0.0, 0.0, p),
      ToolpathOp.Move(Cut,
        PathGeometry.Line(Vec3(0.01, 0.0, 0.01), Vec3(0.02, 0.0, 0.01)), 0.01, 0.0002, p),
      ToolpathOp.Move(Cut,
        PathGeometry.Arc(Vec3(0.02, 0.005, 0.01), 0.005, -Math.PI / 2, Math.PI / 2),
        0.01,
        0.0002,
        p),
      ToolpathOp.Move(Cut,
        PathGeometry.Line(Vec3(0.025, 0.005, 0.01), Vec3(0.03, 0.005, 0.01)),
        0.01,
        0.0,
        p),
      ToolpathOp.SetSetup("2", p),
      ToolpathOp.Move(Rapid,
        PathGeometry.Line(Vec3(-0.07, 0.005, 0.01), Vec3(0.01, 0.005, 0.01)),
        0.0,
        0.0,
        p),
      ToolpathOp.Coolant(false, false, p),
      ToolpathOp.Spindle(Off, 0.0, p),
      ToolpathOp.End(p)
    ];
    final setup = Setup("1", Vec3(0.1, 0, 0), SetupStock({
      minX: -0.2, maxX: 0.2, minY: -0.1, maxY: 0.1, top: 0.0, bottom: -0.01, safeZ: 0.005
    }));
    final secondSetup = Setup("2", Vec3(0.2, 0, 0));
    final gcode = CncWriter.write(ToolpathProgram(authored, machine.toolLibrary, [setup, secondSetup]),
      machine.controller);
    check(gcode.contains("G54")
      && gcode.contains("G55") && gcode.contains("G64 P0.2") && gcode.split("G61").length == 3,
      "writer maps setups and per-move tolerance to LinuxCNC");
    final back = machine.compileDetailed(gcode);
    check(back.diagnostics.length == 0, 'hand-built toolpath recompiles: ${back.diagnostics}');
    check(back.program.ops.length == authored.length, "hand-built round trip keeps operation count");
    for (index in 0...authored.length) {
      switch [authored[index], back.program.ops[index]] {
        case [ToolpathOp.SetSetup(a, _), ToolpathOp.SetSetup(b, _)]:
          check(a == b, 'setup $index');
        case [ToolpathOp.Move(_, a, feedA, toleranceA, _), ToolpathOp.Move(_, b, feedB, toleranceB, _)]:
          final lengthA = GeometryTools.length(a);
          final lengthB = GeometryTools.length(b);
          near(lengthA, lengthB, 'path length $index', 1e-8);
          final endA = GeometryTools.pointAt(a, lengthA);
          final endB = GeometryTools.pointAt(b, lengthB);
          near(endA.x, endB.x, 'path X $index', 1e-8);
          near(endA.y, endB.y, 'path Y $index', 1e-8);
          near(endA.z, endB.z, 'path Z $index', 1e-8);
          near(feedA, feedB, 'path feed $index', 1e-8);
          near(toleranceA, toleranceB, 'path tolerance $index', 1e-9);
        case [ToolpathOp.ToolChange(a, _), ToolpathOp.ToolChange(b, _)]:
          check(a == b, 'tool $index');
        case [ToolpathOp.Spindle(a, rpmA, _), ToolpathOp.Spindle(b, rpmB, _)]:
          check(a == b, 'spindle direction $index');
          near(rpmA, rpmB, 'spindle speed $index');
        case [ToolpathOp.Coolant(mistA, floodA, _), ToolpathOp.Coolant(mistB, floodB, _)]:
          check(mistA == mistB && floodA == floodB, 'coolant $index');
        case [ToolpathOp.End(_), ToolpathOp.End(_)]:
          check(true, "end");
        case _:
          check(false, 'operation $index round trip');
      }
    }
    // Programmed points survive G43: the writer emits them unchanged and the
    // compiler removes the length again, while the machine still sees it.
    machine.toolLibrary.set(Tool(2, 0.03, 0.006));
    final measured = machine.compileDetailed("G21 G90 G54 T2 M6 G43 H2\nG0 X5 Y5 Z10\nF300 G1 Z-2\nG49 G0 Z60\nM2");
    check(measured.diagnostics.length == 0, 'G43 program compiles: ${measured.diagnostics}');
    final programmedZ:Array<Float> = [];
    for (op in measured.program.ops) {
      if (op is ToolpathOp.Move(_, Line(_, end), _, _, _)) {
        programmedZ.push(end.z);
      }
    }
    check(programmedZ.length == 3, "G43 program keeps three moves");
    near(programmedZ[0], 0.01, "G43 moves hold the programmed tip Z", 1e-12);
    near(programmedZ[1], -0.002, "G43 feed holds the programmed tip Z", 1e-12);
    near(programmedZ[2], 0.06, "G49 moves hold the programmed gauge Z", 1e-12);
    final rewritten = CncWriter.write(measured.program, machine.controller);
    check(rewritten.contains("Z-2") && rewritten.contains("Z10"),
      'writer emits programmed Z under G43: $rewritten');
    final reread = machine.compileDetailed(rewritten);
    final rereadZ:Array<Float> = [];
    for (op in reread.program.ops) {
      if (op is ToolpathOp.Move(_, Line(_, end), _, _, _)) {
        rereadZ.push(end.z);
      }
    }
    check(rereadZ.length == 3, "G43 round trip keeps three moves");
    for (index in 0...3) near(rereadZ[index], programmedZ[index], 'G43 round trip Z $index', 1e-12);
    var rejected = false;
    try CncWriter.write(ToolpathProgram([ToolpathOp.SetSetup("fixture-only", p)],
      machine.toolLibrary,
      [Setup("fixture-only", Vec3(0, 0, 0))]),
      machine.controller) catch (error:Exception) rejected = '$error'.contains("cannot map setup");
    check(rejected, "writer rejects setups without a controller mapping");
    rejected = false;
    try CncWriter.write(ToolpathProgram([ToolpathOp.MachineMove(Cut,
      PathGeometry.Arc(Vec3(0.02, 0.005, 0.01), 0.005, -Math.PI / 2, Math.PI / 2),
      0.01,
      0.0,
      p)],
      machine.toolLibrary,
      [setup]),
      machine.controller) catch (error:Exception) rejected = '$error'.contains("line for machine move");
    check(rejected, "writer rejects machine arcs it cannot express");
    rejected = false;
    try CncWriter.write(ToolpathProgram([ToolpathOp.ToolLengthOffset(1, 0.001, p)], machine.toolLibrary, [setup]),
      machine.controller) catch (error:Exception) rejected = '$error'.contains("disagrees");
    check(rejected, "writer rejects a mismatched H tool length");
    // LinuxCNC has no extruder, heater or fan: any printing operation is refused with its line.
    final printing:Array<ToolpathOp> = [
      ToolpathOp.Heat("hotend", materia.toolpath.path.HeatSetpoint.Temperature(210), true, p),
      ToolpathOp.Deposit(8e-8, 4.5e-4, 2e-4, p),
      ToolpathOp.FilamentMove(-0.001, 0.03, p),
      ToolpathOp.Fan("part", 1.0, p),
      ToolpathOp.Layer(0, 2e-4, p),
      ToolpathOp.Feature(materia.toolpath.path.PrintFeature.Infill, p),
      ToolpathOp.PrintObject("a", true, p),
      ToolpathOp.DepositOff(p)
    ];
    for (op in printing) {
      var message = "";
      try CncWriter.write(ToolpathProgram([op],
        machine.toolLibrary, [setup]), machine.controller) catch (error:Exception) message = '$error';
      check(message.contains("no extruder, heater or fan") && message.contains("line " + p.line),
        "writer refuses a printing operation: " + message);
    }
  }

  static function fixture(name:String, machine:CncTestRig):Void {
    final result = CncTestCompiler(machine).compileDetailed(std.fs.Files.readText('fixtures/$name').unwrap());
    check(result.diagnostics.length == 0, '$name diagnostics: ${result.diagnostics}');
    final program:MotionProgram = result.program ?? throw Exception("Missing program");
    var motions = 0;
    var length = 0.0;
    final low = [1e9, 1e9, 1e9];
    final high = [-1e9, -1e9, -1e9];
    for (op in result.ops) {
      final geometry = switch op {
        case ToolpathOp.Move(_, g, _, _, _), ToolpathOp.MachineMove(_, g, _, _, _):
          g;
        case _:
          null;
      };
      if (geometry == null) continue;
      motions++;
      final distance = GeometryTools.length(geometry);
      length += distance;
      for (point in [GeometryTools.pointAt(geometry, 0.0), GeometryTools.pointAt(geometry, distance)]) {
        final coords = [point.x, point.y, point.z];
        for (axis in 0...3) {
          low[axis] = Math.min(low[axis], coords[axis]);
          high[axis] = Math.max(high[axis], coords[axis]);
        }
      }
    }
    final expectedMotions = name == "freecad-pocket.ngc" ? 9 : 13;
    final expectedLength = name == "freecad-pocket.ngc" ? 0.078 : 0.31149203622419913;
    final expectedLow = name == "freecad-pocket.ngc" ? [-0.01, 0.0, -0.004] : [0.0, 0.0, -0.01];
    final expectedHigh = name == "freecad-pocket.ngc" ? [0.01, 0.0, 0.0] : [0.09648, 0.068423, 0.01];
    check(motions == expectedMotions, '$name golden motion count');
    near(length, expectedLength, '$name golden total length');
    for (axis in 0...3) {
      near(low[axis], expectedLow[axis], '$name lower bound $axis');
      near(high[axis], expectedHigh[axis], '$name upper bound $axis');
    }
    final loweredMoves = primitives(program);
    var primitiveIndex = 0;
    for (op in result.ops) {
      final geometry = switch op {
        case ToolpathOp.Move(_, g, _, _, _), ToolpathOp.MachineMove(_, g, _, _, _):
          g;
        case _:
          null;
      };
      if (geometry == null) continue;
      check(primitiveIndex < loweredMoves.length, '$name lowered move missing');
      final primitive = loweredMoves[primitiveIndex++];
      final distance = GeometryTools.length(geometry);
      near(primitive.length(), distance, '$name lowered move length', 1e-8);
      for (fraction in [0.0, 0.5, 1.0]) {
        final authored = GeometryTools.pointAt(geometry, distance * fraction);
        final lowered = primitive.waypointAt(primitive.length() * fraction).pose;
        check(Math.abs(authored.x - lowered.x) < 1e-8
          && Math.abs(authored.y - lowered.y) < 1e-8 && Math.abs(authored.z - lowered.z) < 1e-8,
          '$name lowered path stays on authored geometry');
      }
    }
  }
}
