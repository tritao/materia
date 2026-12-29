import materia.cnc.CncCompileResult;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.hotwire.HotWireFlavour;
import materia.cnc.hotwire.HotWireSettings;
import materia.spatial.Vec3;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;

class HotWireGcodeTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) <= 1e-10,
    '$message: expected $b, got $a');

  static function settings(flavour:HotWireFlavour):HotWireSettings return HotWireSettings(flavour,
    Vec3(-1, -0.75, 0.46),
    Vec3(-1, 0.75, 0.46),
    1000,
    100,
    1);

  static function controller(value:HotWireSettings):CncController return CncController(HotWire, null, null, value);

  static function compile(source:String,
      value:HotWireSettings):CncCompileResult return CncCompiler.compileDetailed(source,
    controller(value));

  static function good(source:String, value:HotWireSettings):CncCompileResult {
    final result = compile(source, value);
    check(result.diagnostics.length == 0,
      'Unexpected import diagnostics: ${[for (d in result.diagnostics) d.toString()]}');
    return result;
  }

  static function duration(result:CncCompileResult):Float {
    var seconds = 0.0;
    for (op in result.program.ops) {
      switch op {
        case Move(Cut, g, feed, _, _):
          seconds += RuledGeometry.length(g) / feed;
        case Dwell(t, _):
          seconds += t;
        case _:
      }
    }
    return seconds;
  }

  static function rejected(source:String, value:HotWireSettings, fragment:String, line:Int):CncCompileResult {
    final result = compile(source, value);
    var found = false;
    for (d in result.diagnostics) {
      if (d.span.line == line && d.message.contains(fragment)) found = true;
    }
    check(found, 'Missing line $line "$fragment": ${[for (d in result.diagnostics) d.toString()]}');
    return result;
  }

  static function zeros(count:Int):String return [for (_ in 0...count) "0"].join("");

  public static function run():Int {
    checks = 0;
    final linux = settings(LinuxCnc);
    final mach = settings(Mach3);
    near(duration(good("G21 G90 G94\nG1 X10 U20 F600", linux)), 1, "LinuxCNC XY sets G94 time while UV follows");
    near(duration(good("G21 G90 G94\nG1 U20 V15 F600", linux)), 2.5, "LinuxCNC UVW-only fallback");
    near(duration(good("G21 G90 G93\nG1 X10 U20 F30", linux)), 2, "G93 reciprocal minutes");
    near(duration(good("G20 G90 G93\nG1 X1 U2 F30", linux)), 2, "G93 is independent of length units");
    near(duration(good("G21 G90 G94\nG1 X10 Z20 F600", mach)), Math.sqrt(5),
      "Mach3 four configured linear coordinates set G94 distance");
    near(duration(good("G20 G94 G1 X1 F60", linux)), 1, "inch feed units");
    final alias = good("G93 G1 A20 F60\nG1 U40 F60", mach);
    final endpoints:Array<Float> = [];
    for (op in alias.program.ops) {
      if (op is Move(Cut, g, _, _, _)) {
        final pair = mach.frame.pointsAt(g, RuledGeometry.length(g));
        endpoints.push(pair.b.z);
      }
    }
    near(endpoints[0], 0.48, "Mach3 A controls right vertical axis");
    near(endpoints[1], 0.5, "Mach3 U aliases A");
    rejected("G93 G1 A10 U20 F60", mach, "alias", 1);
    rejected("G1 Z10 F600", linux, "axis Z", 1);
    rejected("G93\nG1 X10 F60\nX20", linux, "every feed block", 3);
    rejected("G93 F60\nG1 X10", linux, "every feed block", 2);
    rejected("G93 G1 X10 F60\nG94\nG1 X20", linux, "after a feed-mode change", 3);
    final recovery = rejected("G93\nG91 G1 X10\nG1 X20 F60", linux, "every feed block", 2);
    for (op in recovery.program.ops) {
      if (op is Move(Cut, g, _, _, source)) {
        check(source.line == 3, "recovered move retains G-code line provenance");
        near(linux.frame.pointsAt(g, RuledGeometry.length(g)).a.x, -0.98,
          "refused incremental block restores absolute mode and position");
      }
    }
    linux.setWorkOffset(54, [0.1, 0.2, 0.3, 0.4]);
    linux.setWorkOffset(55, [0.2, 0.3, 0.4, 0.5]);
    final placed = good("G90 G0 X10 Y20 U30 V40\nG55 G0 X10\nG53 G0 X0 Y0 U0 V0", linux);
    final ends:Array<Array<Float>> = [];
    for (op in placed.program.ops) {
      if (op is Move(_, g, _, _, _)) {
        final pair = linux.frame.pointsAt(g, RuledGeometry.length(g));
        ends.push([pair.a.x, pair.a.z, pair.b.x, pair.b.z]);
      }
    }
    near(ends[0][0], -0.89, "left X work offset");
    near(ends[0][3], 0.9, "right vertical work offset");
    near(ends[1][0], -0.79, "G55 changes only commanded coordinates");
    near(ends[1][3], 0.9, "unmentioned tower retains machine position");
    near(ends[2][0], -1, "G53 omits work offsets");
    near(ends[2][3], 0.46, "G53 retains installed guide datum");
    final heat = good("S500\nM3\nS1000\nM5\nG4 P2\nM2", mach);
    final watts:Array<Float> = [];
    for (op in heat.program.ops) {
      if (op is Heat(_, Power(w), wait, _)) {
        watts.push(w);
        check(!wait, "imported S never invents a temperature sensor");
      }
    }
    check(watts.length == 4, "S updates a powered output and end switches it off");
    near(watts[0], 25, "voltage S maps quadratically at nominal hot resistance");
    near(watts[1], 100, "full-scale wire power");
    near(watts[2], 0, "M5 heat off");
    near(duration(heat), 2, "dwell uses configured P units");
    final millis = HotWireSettings(Mach3, mach.left, mach.right, 1000, 100, 0.001);
    near(duration(good("G4 P500", millis)), 0.5, "Mach3 configured millisecond dwell");
    rejected("M3 S1001", mach, "output range", 1);
    rejected("G4 P-1", mach, "duration", 1);
    rejected("G2 X10 I5 F600", mach, "G2", 1);
    rejected("G64", linux, "G64", 1);
    rejected("G64 P0", linux, "positive", 1);
    rejected("G64", mach, "CV distance tolerance", 1);
    function blends(program:ToolpathProgram):Array<Float> {
      final found:Array<Float> = [];
      for (op in program.ops) {
        if (op is Move(_, _, _, blend, _)) found.push(blend);
      }
      return found;
    }
    final rounded = blends(good("G21 G90 G64 P0.05 G93 G1 X10 U10 F60\nX20 U20 F60\nG0 X30 U30\nG61 G1 X40 U40 F60",
      linux)
      .program);
    check(rounded.length == 4, "G64 keeps every move");
    near(rounded[0], 0.00005, "LinuxCNC G64 P is a corner tolerance");
    near(rounded[1], 0.00005, "G64 is modal");
    near(rounded[2], 0, "rapids stop exactly");
    near(rounded[3], 0, "G61 restores exact stops");
    near(blends(good("G20 G90 G64 P0.002 G93 G1 X1 U1 F60", linux).program)[0], 0.0000508,
      "G64 P uses the block's units");
    final constant = HotWireSettings(Mach3, mach.left, mach.right, 1000, 100, 1, {cvTolerance: 0.0001});
    near(blends(good("G21 G90 G64 G93 G1 X10 Z10 F60", constant).program)[0], 0.0001,
      "Mach3 G64 has its configured CV distance tolerance");
    rejected("G64 P0.05", constant, "Only LinuxCNC", 1);
    rejected("M30\nG0 X10", mach, "after M2/M30", 2);
    rejected("G94 G1 X1" + zeros(200) + " F600", mach, "geometry", 1);
    for (flavour in [GrblHal, FluidNc]) {
      final value = settings(flavour);
      near(duration(good("G21 G94 G1 X10 U20 F600", value)), Math.sqrt(5),
        '$flavour G94 uses all four configured linear axes');
      near(duration(good("G21 G94 G1 U20 V15 F600", value)), 2.5, '$flavour secondary-only G94');
      near(duration(good("G20 G94 G1 X1 U2 F60", value)), Math.sqrt(5), '$flavour inch coordinates and feed');
      near(duration(good("G93 G1 X10 U20 F30\nG4 P0", value)), 2,
        '$flavour inverse time and zero-duration planner flush');
      rejected("G93 G1 X10 F30\nU20", value, "every feed block", 2);
      final flushHeat = good("M3 S500\nG4 P0\nM5\nM2", value);
      var on = 0;
      for (op in flushHeat.program.ops) {
        if (op is Heat(_, Power(power), _, _)) {
          if (power > 0) {
            on++;
            near(power, 25, '$flavour output scale');
          }
        }
      }
      check(on == 1, '$flavour explicit flush does not alter wire power');
      near(duration(good("G4 P0.0011", value)), flavour == GrblHal ? 0.05 : 0.001,
        '$flavour firmware dwell resolution');
      near(duration(good("G4 P11.1", value)), 11.1, '$flavour single-precision dwell boundary');
    }
    final tick = HotWireSettings(GrblHal, mach.left, mach.right, 1000, 100, 1,
      {powerScale: Voltage, grblDwellMillis: 1});
    near(duration(good("G4 P0.0011", tick)), 0.002, "grblHAL configured one-millisecond dwell ticks");
    var fluidRejected = false;
    try HotWireSettings(FluidNc, mach.left, mach.right, 1000, 100, 1,
      {letters: ["X", "Y", "Z", "A"]}) catch (_:Exception) fluidRejected = true;
    check(fluidRejected, "FluidNC ABC letters cannot silently become linear inch axes");
    near(duration(good("G4 P0.00099999999", settings(FluidNc))), 0.001,
      "FluidNC rounds source P to binary32 before converting to milliseconds");
    final interpreter = materia.cnc.hotwire.HotWireInterpreter(mach, [0.0, 0.0, 0.0, 0.0]);
    final blocks = materia.cnc.parse.CncLexer.parse("G91 G93 G1 X10 F60").blocks;
    interpreter.interpret(blocks);
    final first = interpreter.ops;
    interpreter.interpret(blocks);
    check(interpreter.ops.length == first.length, "reusing interpreter resets all modal state");
    near(duration(CncCompileResult(ToolpathProgram(interpreter.ops,
      materia.toolpath.tool.ToolLibrary(), [materia.toolpath.setup.Setup("1", Vec3(0, 0, 0), null, mach.frame)]),
      [])),
      1,
      "reused interpreter timing");
    println('Hot-wire G-code import tests passed ($checks assertions)');
    return checks;
  }
}
