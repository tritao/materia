import materia.cnc.CncCompileResult;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.hotwire.HotWirePostSettings;
import materia.cnc.hotwire.HotWireSettings;
import materia.cnc.hotwire.HotWireWriter;
import materia.cnc.hotwire.MarlinFoamSettings;
import materia.cnc.hotwire.MarlinRapidMode;
import materia.spatial.Vec3;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;

class MarlinFoamTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) <= 1e-9,
    '$message: expected $b, got $a');

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function settings(mode:MarlinRapidMode):HotWireSettings return HotWireSettings(MarlinFoam,
    p(0, -0.75, 0),
    p(0, 0.75, 0),
    1000,
    100,
    0.001, {
      powerScale: Voltage,
      grblDwellMillis: 50,
      marlin: MarlinFoamSettings(0.01, 500, mode)
    });

  static function controller(value:HotWireSettings):CncController return CncController(HotWire, null, null, value);

  static function read(source:String, value:HotWireSettings):CncCompileResult {
    final result = CncCompiler.compileDetailed(source, controller(value));
    check(result.diagnostics.length == 0,
      'Unexpected Marlin diagnostics: ${[for (d in result.diagnostics) d.toString()]}');
    return result;
  }

  static function duration(result:CncCompileResult):Float {
    var seconds = 0.0;
    for (op in result.program.ops) {
      switch op {
        case Move(_, g, feed, _, _):
          seconds += RuledGeometry.length(g) / feed;
        case Dwell(t, _):
          seconds += t;
        case _:
      }
    }
    return seconds;
  }

  static function reject(source:String, value:HotWireSettings, fragment:String, line:Int = 1):Void {
    final result = CncCompiler.compileDetailed(source, controller(value));
    var found = false;
    for (error in result.diagnostics) {
      if (error.span.line == line && error.message.contains(fragment)) found = true;
    }
    check(found, 'Missing "$fragment" at line $line: ${[for (e in result.diagnostics) e.toString()]}');
  }

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  static function zeros(count:Int):String return [for (_ in 0...count) "0"].join("");

  public static function run():Int {
    checks = 0;
    final shared = settings(SharedFeed);
    near(duration(read("G1 X10 U20 F600", shared)), 2, "foam feed measures the faster tower");
    near(duration(read("G1 U20 V15 F600", shared)), 2.5, "secondary-only foam feed");
    near(duration(read("G20\nG1 X1 U2 F60", shared)), 2, "foam inch feed uses the faster pair");
    near(duration(read("G0 X10 F600\nG1 X20", shared)), 2, "default G0 shares ordinary modal F");
    near(duration(read("G0 X10", shared)), 1, "initial firmware feed is explicit");
    final fixed = settings(FixedFeed(0.02));
    final separate = settings(SeparateFeed(0.02));
    near(duration(read("G0 X10 F300\nG1 X20", fixed)), 2.5,
      "fixed G0 ignores its F for travel but updates later G1 feed");
    near(duration(read("G1 X10 F600\nG0 X20 F300\nG1 X30\nG0 X40", separate)), 6,
      "variable G0 retains a separate modal feed");
    near(duration(read("G4 P1500.9", shared)), 1.5, "Marlin P parses integer milliseconds");
    near(duration(read("G4 P100 S0.2509", shared)), 0.25, "Marlin S seconds overrides P and truncates to milliseconds");
    near(duration(read("G4 S0.00099999999", shared)), 0.001, "Marlin S uses firmware float rounding");
    near(duration(read("G4\nM400", shared)), 0, "empty dwell and M400 drain queues without elapsed dwell time");
    final heat = read("M3 S1000\nM3\nM5", shared);
    final watts:Array<Float> = [];
    for (op in heat.program.ops) {
      if (op is Heat(_, Power(w), _, _)) {
        watts.push(w);
      }
    }
    near(watts[0], 100, "explicit spindle power");
    near(watts[1], 25, "M3 without S uses firmware startup power, not preceding S");
    near(watts[2], 0, "M5 heat off");
    final stops = read("M0\nM1", shared);
    var count = 0;
    for (op in stops.program.ops) {
      if (op is ProgramStop(_)) {
        count++;
      }
    }
    check(count == 2, "Marlin M0 and M1 both pause unconditionally");
    for (code in ["G93", "G94", "G61", "G54", "G53", "M2", "M30"]) reject(code, shared, "Unsupported Marlin");
    reject("G21 G91", shared, "one command");
    reject("X10 F600", shared, "explicit G0/G1");
    reject("S500", shared, "explicit G0/G1");
    reject("G1 X10 S500", shared, "parameter S");
    reject("G4 P-1", shared, "nonnegative");
    reject("G4 S-1", shared, "timer range");
    reject("M3 S1001", shared, "output range");
    final rollback = CncCompiler.compileDetailed("G0 X20 F600\nG91 F300\nG1 X10", controller(shared));
    check(rollback.diagnostics.length == 1, "invalid command parameters produce one diagnostic");
    for (op in rollback.program.ops) {
      if (op is Move(_, g, _, _, source)) {
        if (source.line == 3) {
          near(shared.frame.pointsAt(g, RuledGeometry.length(g)).a.x, 0.01,
            "refused line leaves modal state unchanged");
        }
      }
    }
    final failedMove = CncCompiler.compileDetailed("G0 X20 F600\nG91\nG1 X1" + zeros(200) + " F300\nG1 X10",
      controller(shared));
    check(failedMove.diagnostics.length == 1 && failedMove.diagnostics[0].span.line == 3,
      "invalid geometry retains source line");
    for (op in failedMove.program.ops) {
      if (op is Move(_, g, feed, _, source)) {
        if (source.line == 4) {
          near(shared.frame.pointsAt(g, RuledGeometry.length(g)).a.x, 0.03,
            "refused motion restores previous tower position");
          near(feed, 0.01, "refused motion restores previous modal F");
        }
      }
    }
    final program = ToolpathProgram([
      Move(Rapid, shared.geometry([0.0, 0.0, 0.0, 0.0], [0.01, 0.0, 0.02, 0.0]), 0, 0, Provenance.cam(1)),
      End(Provenance.cam(2))
    ],
      materia.toolpath.tool.ToolLibrary(),
      [materia.toolpath.setup.Setup("1", p(0, 0, 0), null, shared.frame)]);
    refuses(() -> {
      HotWireWriter.write(program, controller(shared), [0.0, 0.0, 0.0, 0.0]);
    }, "explicit guide speed");
    for (mode in [SharedFeed, FixedFeed(0.02), SeparateFeed(0.02)]) {
      final value = settings(mode);
      final text = HotWireWriter.write(program,
        controller(value),
        [0.0, 0.0, 0.0, 0.0],
        HotWirePostSettings(1e-5, 100000, null, 1e-6, 0.02));
      check(!text.contains("G93") && !text.contains("G54") && !text.contains("G61") && !text.contains("M2")
        && !text.contains("M30"),
        "Marlin header/end never use another firmware's commands");
      near(duration(read(text, value)), 1, "posted explicit G0 rate matches the declared firmware mode");
    }
    refuses(() -> {
      shared.setWorkOffset(54, [0.0, 0.0, 0.0, 0.0]);
    }, "native coordinates");
    final optional = ToolpathProgram([OptionalStop(Provenance.cam(3))], program.tools, program.setups);
    refuses(() -> {
      HotWireWriter.write(optional, controller(shared), [0.0, 0.0, 0.0, 0.0]);
    }, "unconditional");
    println('Marlin foam tests passed ($checks assertions)');
    return checks;
  }
}
