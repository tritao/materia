import cnckit.CncCompileResult;
import cnckit.CncCompiler;
import cnckit.CncController;
import cnckit.hotwire.HotWireFlavour;
import cnckit.hotwire.HotWireSettings;
import spatialkit.Vec3;
import toolpathkit.path.RuledGeometry;
import toolpathkit.path.ToolpathOp;

class HotWireGcodeTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) <= 1e-10,
    '$message: expected $b, got $a');

  static function settings(flavour:HotWireFlavour):HotWireSettings return new HotWireSettings(flavour,
    new Vec3(-1, -0.75, 0.46),
    new Vec3(-1, 0.75, 0.46),
    1000,
    100,
    1);

  static function controller(value:HotWireSettings):CncController return new CncController(HotWire, null, null, value);

  static function compile(source:String,
      value:HotWireSettings):CncCompileResult return CncCompiler.compileDetailed(source,
    controller(value));

  static function good(source:String, value:HotWireSettings):CncCompileResult {
    var result = compile(source, value);
    check(result.diagnostics.length == 0,
      'Unexpected import diagnostics: ${[for (d in result.diagnostics) d.toString()]}');
    return result;
  }

  static function duration(result:CncCompileResult):Float {
    var seconds = 0.0;
    for (op in result.program.ops) switch op {
      case Move(Cut, g, feed, _, _):
        seconds += RuledGeometry.length(g) / feed;
      case Dwell(t, _):
        seconds += t;
      case _:
    }
    return seconds;
  }

  static function rejected(source:String, value:HotWireSettings, fragment:String, line:Int):CncCompileResult {
    var result = compile(source, value), found = false;
    for (d in result.diagnostics) if (d.span.line == line && d.message.indexOf(fragment) >= 0) found = true;
    check(found, 'Missing line $line "$fragment": ${[for (d in result.diagnostics) d.toString()]}');
    return result;
  }

  static function zeros(count:Int):String return [for (_ in 0...count) "0"].join("");

  public static function run():Int {
    checks = 0;
    var linux = settings(LinuxCnc), mach = settings(Mach3);
    near(duration(good("G21 G90 G94\nG1 X10 U20 F600", linux)), 1, "LinuxCNC XY sets G94 time while UV follows");
    near(duration(good("G21 G90 G94\nG1 U20 V15 F600", linux)), 2.5, "LinuxCNC UVW-only fallback");
    near(duration(good("G21 G90 G93\nG1 X10 U20 F30", linux)), 2, "G93 reciprocal minutes");
    near(duration(good("G20 G90 G93\nG1 X1 U2 F30", linux)), 2, "G93 is independent of length units");
    near(duration(good("G21 G90 G94\nG1 X10 Z20 F600", mach)), Math.sqrt(5),
      "Mach3 four configured linear coordinates set G94 distance");
    near(duration(good("G20 G94 G1 X1 F60", linux)), 1, "inch feed units");
    var alias = good("G93 G1 A20 F60\nG1 U40 F60", mach), endpoints:Array<Float> = [];
    for (op in alias.program.ops) switch op {
      case Move(Cut, g, _, _, _):
        var pair = mach.frame.pointsAt(g, RuledGeometry.length(g));
        endpoints.push(pair.b.z);
      case _:
    }
    near(endpoints[0], 0.48, "Mach3 A controls right vertical axis");
    near(endpoints[1], 0.5, "Mach3 U aliases A");
    rejected("G93 G1 A10 U20 F60", mach, "alias", 1);
    rejected("G1 Z10 F600", linux, "axis Z", 1);
    rejected("G93\nG1 X10 F60\nX20", linux, "every feed block", 3);
    rejected("G93 F60\nG1 X10", linux, "every feed block", 2);
    rejected("G93 G1 X10 F60\nG94\nG1 X20", linux, "after a feed-mode change", 3);
    var recovery = rejected("G93\nG91 G1 X10\nG1 X20 F60", linux, "every feed block", 2);
    for (op in recovery.program.ops) switch op {
      case Move(Cut, g, _, _, source):
        check(source.line == 3, "recovered move retains G-code line provenance");
        near(linux.frame.pointsAt(g, RuledGeometry.length(g)).a.x, -0.98,
          "refused incremental block restores absolute mode and position");
      case _:
    }
    linux.setWorkOffset(54, [0.1, 0.2, 0.3, 0.4]);
    linux.setWorkOffset(55, [0.2, 0.3, 0.4, 0.5]);
    var placed = good("G90 G0 X10 Y20 U30 V40\nG55 G0 X10\nG53 G0 X0 Y0 U0 V0", linux);
    var ends:Array<Array<Float>> = [];
    for (op in placed.program.ops) switch op {
      case Move(_, g, _, _, _):
        var pair = linux.frame.pointsAt(g, RuledGeometry.length(g));
        ends.push([pair.a.x, pair.a.z, pair.b.x, pair.b.z]);
      case _:
    }
    near(ends[0][0], -0.89, "left X work offset");
    near(ends[0][3], 0.9, "right vertical work offset");
    near(ends[1][0], -0.79, "G55 changes only commanded coordinates");
    near(ends[1][3], 0.9, "unmentioned tower retains machine position");
    near(ends[2][0], -1, "G53 omits work offsets");
    near(ends[2][3], 0.46, "G53 retains installed guide datum");
    var heat = good("S500\nM3\nS1000\nM5\nG4 P2\nM2", mach), watts:Array<Float> = [];
    for (op in heat.program.ops) switch op {
      case Heat(_, Power(w), wait, _):
        watts.push(w);
        check(!wait, "imported S never invents a temperature sensor");
      case _:
    }
    check(watts.length == 4, "S updates a powered output and end switches it off");
    near(watts[0], 25, "voltage S maps quadratically at nominal hot resistance");
    near(watts[1], 100, "full-scale wire power");
    near(watts[2], 0, "M5 heat off");
    near(duration(heat), 2, "dwell uses configured P units");
    var millis = new HotWireSettings(Mach3, mach.left, mach.right, 1000, 100, 0.001);
    near(duration(good("G4 P500", millis)), 0.5, "Mach3 configured millisecond dwell");
    rejected("M3 S1001", mach, "output range", 1);
    rejected("G4 P-1", mach, "duration", 1);
    rejected("G2 X10 I5 F600", mach, "G2", 1);
    rejected("G64", linux, "G64", 1);
    rejected("M30\nG0 X10", mach, "after M2/M30", 2);
    rejected("G94 G1 X1" + zeros(200) + " F600", mach, "geometry", 1);
    for (flavour in [GrblHal, FluidNc]) {
      var value = settings(flavour);
      near(duration(good("G21 G94 G1 X10 U20 F600", value)), Math.sqrt(5),
        '$flavour G94 uses all four configured linear axes');
      near(duration(good("G21 G94 G1 U20 V15 F600", value)), 2.5, '$flavour secondary-only G94');
      near(duration(good("G20 G94 G1 X1 U2 F60", value)), Math.sqrt(5), '$flavour inch coordinates and feed');
      near(duration(good("G93 G1 X10 U20 F30\nG4 P0", value)), 2,
        '$flavour inverse time and zero-duration planner flush');
      rejected("G93 G1 X10 F30\nU20", value, "every feed block", 2);
      var flushHeat = good("M3 S500\nG4 P0\nM5\nM2", value), on = 0;
      for (op in flushHeat.program.ops) switch op {
        case Heat(_, Power(power), _, _):
          if (power > 0) {
            on++;
            near(power, 25, '$flavour output scale');
          }
        case _:
      }
      check(on == 1, '$flavour explicit flush does not alter wire power');
      near(duration(good("G4 P0.0011", value)), flavour == GrblHal ? 0.05 : 0.001,
        '$flavour firmware dwell resolution');
      near(duration(good("G4 P11.1", value)), 11.1, '$flavour single-precision dwell boundary');
    }
    var tick = new HotWireSettings(GrblHal, mach.left, mach.right, 1000, 100, 1, null, null, Voltage, 1);
    near(duration(good("G4 P0.0011", tick)), 0.002, "grblHAL configured one-millisecond dwell ticks");
    var fluidRejected = false;
    try new HotWireSettings(FluidNc, mach.left, mach.right, 1000, 100, 1,
      ["X", "Y", "Z", "A"]) catch (_:Exception) fluidRejected = true;
    check(fluidRejected, "FluidNC ABC letters cannot silently become linear inch axes");
    near(duration(good("G4 P0.00099999999", settings(FluidNc))), 0.001,
      "FluidNC rounds source P to binary32 before converting to milliseconds");
    var interpreter = new cnckit.hotwire.HotWireInterpreter(mach, [0.0, 0.0, 0.0, 0.0]);
    var blocks = cnckit.parse.CncLexer.parse("G91 G93 G1 X10 F60").blocks;
    interpreter.interpret(blocks);
    var first = interpreter.ops;
    interpreter.interpret(blocks);
    check(interpreter.ops.length == first.length, "reusing interpreter resets all modal state");
    near(duration(new CncCompileResult(new toolpathkit.path.ToolpathProgram(interpreter.ops,
      new toolpathkit.tool.ToolLibrary(), [new toolpathkit.setup.Setup("1", new Vec3(0, 0, 0), null, mach.frame)]),
      [])),
      1,
      "reused interpreter timing");
    println('Hot-wire G-code import tests passed ($checks assertions)');
    return checks;
  }
}
