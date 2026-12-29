import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.hotwire.HotWireFlavour;
import materia.cnc.hotwire.HotWirePostSettings;
import materia.cnc.hotwire.HotWireSettings;
import materia.cnc.hotwire.HotWireWriter;
import materia.cnc.hotwire.MarlinFoamSettings;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.RuledGeometry.StationPoints;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.tool.ToolLibrary;

class HotWirePostTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(a:Float, b:Float, tolerance:Float, message:String):Void check(Math.abs(a - b) <= tolerance,
    '$message: expected $b, got $a');

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  public static function run():Int {
    checks = 0;
    final local = WireFrame(p(0.02, 0, 0.04), p(1, 0, 0), p(0, 0, -1), -0.1, 0.1);
    final setup = Setup("part", p(0.1, 0, 0.2), null, local);
    final source = Provenance.cam(0, "paired arcs");
    final curves:Array<PathGeometry> = [
      Ruled(Line(p(0.01, -0.3, -0.1), p(0.03, -0.3, -0.1)), Line(p(0.02, -0.32, 0.1), p(0.04, -0.32, 0.1))),
      Ruled(Arc(p(0.03, -0.28, -0.1), 0.02, -Math.PI / 2, Math.PI / 2),
        Arc(p(0.04, -0.29, 0.1), 0.03, -Math.PI / 2, Math.PI))
    ];
    final ops:Array<ToolpathOp> = [Heat("wire", Power(25), true, source), Dwell(2, source)];
    for (curve in curves) ops.push(Move(Cut, curve, 0.01, 0, source));
    ops.push(Heat("wire", Power(0), false, source));
    ops.push(ProgramStop(source));
    ops.push(End(source));
    final program = ToolpathProgram(ops, ToolLibrary(), [setup]);
    final start = [1.0975, 0.015, 1.1725, 0.165];
    final options = HotWirePostSettings(0.00001, 100000, 0.1);
    for (flavour in [Mach3, LinuxCnc, GrblHal, FluidNc, MarlinFoam]) {
      final settings = HotWireSettings(flavour,
        p(-1, -0.75, 0.46),
        p(-1, 0.75, 0.46),
        1000,
        100,
        flavour == MarlinFoam ? 0.001 : 1, {
          powerScale: Voltage,
          grblDwellMillis: 50,
          marlin: flavour == MarlinFoam ? MarlinFoamSettings(0.01, 500) : null
        });
      if (flavour != MarlinFoam) settings.setWorkOffset(54, [0.1, 0.2, 0.3, 0.4]);
      final controller = CncController(HotWire, null, null, settings);
      final text = HotWireWriter.write(program, controller, start, options);
      final result = CncCompiler.compileHotWire(text, controller, start);
      check(result.diagnostics.length == 0,
        'Posted $flavour imports without diagnostics: ${[for (d in result.diagnostics) d.toString()]}');
      check((flavour == MarlinFoam || text.contains("G93")) && !text.contains("G2 ") && !text.contains("G3 "),
        "paired arcs use bounded synchronized chords");
      if (flavour == LinuxCnc) {
        check(text.contains("(AXIS,XY_Z_POS,-750)")
          && text.contains("(AXIS,UV_Z_POS,750)"),
          "LinuxCNC preview receives actual tower plane separation");
      }
      else if (flavour == Mach3) {
        check(text.contains(" Z") && text.contains(" A"),
          "Mach3 uses the configured linear ZA right tower");
      }
      if (settings.needsMotionFlush()) {
        final lines = text.split("\n");
        var moves = 0;
        check(!text.contains("G61"), "compatibility G61 is not used as an exact-stop guarantee");
        for (i in 0...lines.length) {
          if (lines[i].startsWith("G0 ") || lines[i].startsWith("G1 ")) {
            moves++;
            check(i + 1 < lines.length && lines[i + 1] == "G4 P0",
              "every motion drains the firmware planner before another block can blend");
          }
        }
        check(moves > 0, "flush test covers exported motion");
      }
      var elapsed = 0.0;
      var dwells = 0.0;
      var heat = -1.0;
      var stops = 0;
      var count = 0;
      final frame = ToolpathFrame.of(program);
      final nominal = [for (curve in curves) RuledGeometry.length(curve) / 0.01];
      for (op in result.program.ops) {
        switch op {
          case Heat(_, Power(watts), _, _):
            heat = watts;
          case Dwell(seconds, _):
            dwells += seconds;
          case ProgramStop(_):
            stops++;
            near(heat, 0, 1e-8, "removal stop stays unpowered");
          case Move(Cut, geometry, speed, _, _):
            near(heat, 25, 1e-8, "every exported cut retains wire power");
            final length = RuledGeometry.length(geometry);
            final duration = length / speed;
            for (sample in 0...9) {
              final f = sample / 8;
              final t = elapsed + duration * f;
              final index = t < nominal[0] ? 0 : 1;
              final distance = Math.max(0,
                Math.min(RuledGeometry.length(curves[index]), (t - (index == 0 ? 0 : nominal[0])) * 0.01));
              final expected = frame.wirePoints(curves[index], distance);
              final actual = settings.frame.pointsAt(geometry, sample == 8 ? length : length * f);
              for (y in [expected.a.y, expected.b.y, settings.left.y, settings.right.y]) {
                function at(pair:StationPoints):Vec3 {
                  final share = (y - pair.a.y) / (pair.b.y - pair.a.y);
                  return p(pair.a.x + share * (pair.b.x - pair.a.x), y, pair.a.z + share * (pair.b.z - pair.a.z));
                }
                final wanted = at(expected);
                final found = at(actual);
                check(wanted.distanceTo(found) <= options.tolerance,
                  '$flavour posted chord stays inside tolerance at face/tower plane $y');
              }
            }
            elapsed += duration;
            count++;
          case _:
        }
      }
      check(count > 20, "curved path is subdivided");
      check(stops == 1, "indexed removal stop survives posting");
      near(elapsed, nominal[0] + nominal[1], 1e-6, "G93 preserves original station-arc commanded duration");
      near(dwells, 2.1, 1e-9, "controller settling and explicit wire preheat remain separate dwells");
      refuses(() -> {
        HotWireWriter.write(program, controller, start);
      }, "settling seconds");
      refuses(() -> {
        HotWireWriter.write(program, controller, [0.0, 0.0, 0.0, 0.0], options);
      }, "Discontinuous");
      refuses(() -> {
        HotWireWriter.write(program, controller, start, HotWirePostSettings(1e-8, 2, 0.1));
      },
        "segment budget");
      final from = [1.0, 0.2, 1.0, 0.2];
      final to = [1.1, 0.25, 1.2, 0.3];
      final geometry = settings.geometry(from, to);
      final machineProgram = ToolpathProgram([MachineMove(Cut, geometry, 0.01, 0, source), End(source)],
        ToolLibrary(),
        [Setup("machine", p(100, 200, 300), null, settings.frame)]);
      final machineCode = HotWireWriter.write(machineProgram, controller, from);
      final importedMachine = CncCompiler.compileHotWire(machineCode, controller, from);
      check(importedMachine.diagnostics.length == 0, "posted machine move imports cleanly");
      for (op in importedMachine.program.ops) {
        if (op is Move(Cut, g, _, _, _)) {
          final pair = settings.frame.pointsAt(g, RuledGeometry.length(g));
          near(pair.a.x, settings.left.x + to[0], 1e-9, "machine move omits work X origin");
          near(pair.b.z, settings.right.z + to[3], 1e-9, "machine move omits work Z origin");
        }
      }
      final slow = ToolpathProgram([Move(Cut, geometry, 1e-12, 0, source)],
        ToolLibrary(),
        [Setup("slow", p(0, 0, 0), null, settings.frame)]);
      refuses(() -> {
        HotWireWriter.write(slow, controller, from);
      }, "time precision");
      if (settings.needsMotionFlush()) {
        final shortDwell = ToolpathProgram([Dwell(0.0011, source)],
          ToolLibrary(),
          [Setup("tick", p(0, 0, 0), null, settings.frame)]);
        refuses(() -> {
          HotWireWriter.write(shortDwell, controller, from);
        }, "time precision");
      }
    }
    cornerModes();
    println('Hot-wire G-code post tests passed ($checks assertions)');
    return checks;
  }

  /** A move's corner tolerance reaches the controllers that can keep to it, and comes back on import. */
  static function cornerModes():Void {
    final source = Provenance.cam(0, "facets");
    function post(flavour:HotWireFlavour, ?cvTolerance:Float):Array<Float> {
      final settings = HotWireSettings(flavour, p(-1, -0.75, 0.46), p(-1, 0.75, 0.46), 1000, 100, 1,
        {cvTolerance: cvTolerance});
      final at = [[0.0, 0, 0, 0], [0.1, 0, 0.1, 0], [0.2, 0.01, 0.2, 0.01], [0.3, 0.03, 0.3, 0.03]];
      function line(i:Int, tolerance:Float):ToolpathOp
        return MachineMove(Cut, settings.geometry(at[i], at[i + 1]), 0.01, tolerance, source);
      final program = ToolpathProgram([line(0, 0.00005), line(1, 0.00005), line(2, 0), End(source)],
        ToolLibrary(), [Setup("machine", p(0, 0, 0), null, settings.frame)]);
      final controller = CncController(HotWire, null, null, settings);
      final imported = CncCompiler.compileHotWire(HotWireWriter.write(program, controller, at[0]), controller, at[0]);
      check(imported.diagnostics.length == 0, '$flavour corner modes import cleanly');
      final found:Array<Float> = [];
      for (op in imported.program.ops) {
        if (op is Move(Cut, _, _, tolerance, _)) found.push(tolerance);
      }
      return found;
    }
    function expect(actual:Array<Float>, wanted:Array<Float>, message:String):Void {
      check(actual.length == wanted.length, message);
      for (i in 0...wanted.length) near(actual[i], wanted[i], 1e-12, message);
    }
    expect(post(LinuxCnc), [0.00005, 0.00005, 0], "LinuxCNC is told each tolerance");
    expect(post(Mach3, 0.00004), [0.00004, 0.00004, 0], "Mach3 rounds by its configured distance");
    expect(post(Mach3, 0.0001), [0.0, 0, 0], "a Mach3 set up too coarse stops instead");
    expect(post(Mach3), [0.0, 0, 0], "a Mach3 without constant velocity stops");
    expect(post(GrblHal), [0.0, 0, 0], "a controller without a bounded corner error stops");
    refuses(() -> HotWireSettings(LinuxCnc, p(-1, -0.75, 0.46), p(-1, 0.75, 0.46), 1000, 100, 1,
      {cvTolerance: 0.0001}), "Only Mach3");
  }
}
