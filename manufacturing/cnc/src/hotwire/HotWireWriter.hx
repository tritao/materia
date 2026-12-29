package materia.cnc.hotwire;

import materia.cnc.CncController;
import materia.cnc.CncWriter;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.RuledGeometry.StationPoints;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.WireSet;

/**
  Four linear tower coordinates with the controller's feed words. Curves become
  synchronized chords with conservative face/tower bounds. Initial axes
  are explicit: export never invents an approach to a discontinuous path.
 **/
class HotWireWriter {
  public static function write(program:ToolpathProgram,
      controller:CncController, initial:Array<Float>, ?options:HotWirePostSettings):String {
    final rawSettings = controller.hotwire;
    if (rawSettings == null) throw "Hot-wire export needs a program and configured controller";
    final settings:HotWireSettings = rawSettings;
    HotWireSettings.requireAxes(initial);
    final budget = options ?? HotWirePostSettings();
    final frame = ToolpathFrame.of(program);
    final letters = settings.axisLetters();
    final offset = settings.workOffset(54);
    final marlin = settings.marlin;
    final lines = marlin != null ? ["G21", "G90", "M5"] : [
      settings.needsMotionFlush() ? "G21 G90 G93 G54" : "G21 G90 G61 G93 G54",
      "M5"
    ];
    var current = initial.copy();
    var segments = 0;
    var ended = false;
    var blending = "G61";
    // A tolerance permits rounding and does not demand it: a controller that cannot keep to it stops at the corner.
    function pathControl(tolerance:Float):Void {
      if (!Math.isFinite(tolerance) || tolerance < 0) throw "Hot-wire corner tolerance must be finite and nonnegative";
      if (settings.needsMotionFlush()) return;
      final cv = settings.cvTolerance;
      var mode = "G61";
      if (tolerance > 0 && settings.flavour == LinuxCnc) mode = 'G64 P${decimal(tolerance * 1000)}';
      else if (cv != null && cv <= tolerance) mode = "G64";
      if (mode != blending) lines.push(mode);
      blending = mode;
    }
    for (setup in program.setups) {
      final wire = setup.wireFrame;
      if (wire == null || Math.abs(wire.direction.x) > 1e-10 || Math.abs(wire.direction.z) > 1e-10)
        throw "Hot-wire tower export needs material planes parallel to the tower planes";
      final declared = setup.wireSet ?? WireSet.single();
      if (declared.count != settings.wires.count)
        throw "Hot-wire export wire count differs from controller configuration";
      final actual = settings.wires.offsets;
      final wanted = declared.offsets;
      for (i in 0...actual.length) {
        if (wire.vector(wanted[i]).distanceTo(settings.frame.vector(actual[i])) > 1e-9)
          throw "Hot-wire export wire order or offsets differ from controller configuration";
      }
    }
    if (settings.flavour == LinuxCnc && letters.join("") == "XYUV") {
      // AXIS foam preview displays tower planes in its own Z direction.
      lines.push('(AXIS,XY_Z_POS,${decimal(settings.left.y * 1000)})');
      lines.push('(AXIS,UV_Z_POS,${decimal(settings.right.y * 1000)})');
    }
    function dwell(seconds:Float):Void {
      if (!Math.isFinite(seconds) || seconds < 0) throw "Hot-wire dwell needs finite nonnegative seconds";
      final text = decimal(seconds / settings.dwellPSeconds);
      final represented = settings.dwellSeconds(Float.parse(text).unwrapOr(Float.NaN));
      if (Math.abs(represented - seconds) > Math.max(1e-9, budget.relativeTimeTolerance * seconds))
        throw "Hot-wire dwell exceeds decimal time precision";
      lines.push('G4 P$text');
    }
    for (op in program.ops) {
      if (ended) throw "Hot-wire export has operations after program end";
      frame.advance(op);
      switch op {
        case Move(kind, geometry, speed, tolerance, _), MachineMove(kind, geometry, speed, tolerance, _):
          final machine = switch op {
            case MachineMove(_, _, _, _, _):
              true;
            case _:
              false;
          };
          final wireFrame = frame.setup.wireFrame;
          if (wireFrame == null) throw "Hot-wire export needs a wire frame";
          final length = RuledGeometry.length(geometry);
          final start = axes(frame.wirePoints(geometry, 0, machine), settings);
          for (distance in [0.0, length]) {
            final pair = RuledGeometry.pointsAt(geometry, distance);
            if (Math.abs(pair.a.z - wireFrame.stationA) > 1e-12 || Math.abs(pair.b.z - wireFrame.stationB) > 1e-12)
              throw "Hot-wire geometry is outside its declared material station planes";
          }
          for (i in 0...4) {
            if (Math.abs(start[i] - current[i]) > Math.min(1e-8, budget.tolerance / 16))
              throw "Discontinuous hot-wire path: initial/previous tower coordinates do not match its start";
          }
          final rapid = kind == Rapid || kind == Link || kind == Retract;
          if (!rapid && (!(speed > 0) || !Math.isFinite(speed))) throw "Hot-wire feed needs positive finite speed";
          final beginning = frame.wirePoints(geometry, 0, machine);
          final finish = frame.wirePoints(geometry, length, machine);
          final span = beginning.b.y - beginning.a.y;
          if (!(Math.abs(span) > 1e-12)) throw "Hot-wire stations must be apart along the towers";
          for (pair in [beginning, finish]) {
            if (Math.abs(pair.a.y - beginning.a.y) > 1e-10 || Math.abs(pair.b.y - beginning.b.y) > 1e-10)
              throw "Hot-wire material planes must remain fixed";
          }
          var gainA = 1.0;
          var gainB = 1.0;
          for (guide in [settings.left, settings.right]) {
            final t = (guide.y - beginning.a.y) / span;
            gainA = Math.max(gainA, Math.abs(1 - t));
            gainB = Math.max(gainB, Math.abs(t));
          }
          final sides = RuledGeometry.sides(geometry);
          final pieces = Math.max(chords(sides.a, budget.tolerance / (4 * gainA)),
            chords(sides.b, budget.tolerance / (4 * gainB))).toInt();
          if (pieces > budget.maxSegments - segments) throw "Hot-wire chord subdivision exceeds the segment budget";
          final seconds = rapid ? 0.0 : length / speed / pieces;
          var rapidSpeed:Null<Float> = budget.rapidGuideSpeed;
          if (marlin != null && rapid) {
            switch marlin.rapid {
              case FixedFeed(fixed):
                if (rapidSpeed != null && Math.abs(rapidSpeed - fixed) > 1e-12)
                  throw "Post rapid speed differs from fixed Marlin G0_FEEDRATE";
                rapidSpeed = fixed;
              case _:
                if (rapidSpeed == null) throw "Marlin rapid export needs explicit guide speed";
            }
          }
          pathControl(rapid ? 0 : tolerance);
          var previous = current.copy();
          for (i in 1...pieces + 1) {
            final distance = i == pieces ? length : length * (i / pieces);
            final q = axes(frame.wirePoints(geometry, distance, machine), settings);
            var text = rapid ? "G0" : "G1";
            final represented:Array<Float> = [];
            for (axis in 0...4) {
              final value = decimal((q[axis] - offset[axis]) * 1000);
              text += ' ${letters[axis]}$value';
              represented.push(Float.parse(value).unwrapOr(Float.NaN) / 1000 + offset[axis]);
            }
            // Reserve half the requested tolerance for decimal roundoff,
            // including amplification back from towers to material faces.
            var quantization = 0.0;
            for (axis in 0...4) quantization = Math.max(quantization, Math.abs(represented[axis] - q[axis]));
            var materialGain = 1.0;
            for (y in [beginning.a.y, beginning.b.y]) {
              final t = (y - settings.left.y) / (settings.right.y - settings.left.y);
              materialGain = Math.max(materialGain, Math.abs(1 - t) + Math.abs(t));
            }
            if (Math.sqrt(2) * quantization * materialGain > budget.tolerance / 2)
              throw "Hot-wire coordinates exceed decimal geometry precision";
            var moved = false;
            for (axis in 0...4) {
              if (represented[axis] != previous[axis]) moved = true;
            }
            if (!rapid || marlin != null) {
              if (!moved) throw "Hot-wire feed chord collapses at decimal coordinate precision";
              var f = 60 / seconds;
              if (marlin != null) {
                if (rapid) {
                  if (rapidSpeed == null) throw "Marlin rapid needs guide speed";
                  f = rapidSpeed * 60000;
                } else {
                  f = settings.feedDistance(previous, represented) * 60000 / seconds;
                }
              }
              final word = decimal(f);
              final parsed = Float.parse(word).unwrapOr(Float.NaN);
              if (!(parsed > 0) || Math.abs(f - parsed) > budget.relativeTimeTolerance * f)
                throw "Hot-wire inverse feed exceeds decimal time precision";
              text += ' F$word';
            }
            lines.push(text);
            if (settings.needsMotionFlush()) lines.push("G4 P0");
            previous = represented;
          }
          current = axes(finish, settings);
          segments += pieces;
        case Heat(name, Power(watts), wait, _):
          if (name != "wire") throw "Hot-wire post has one configured wire supply";
          final s = settings.sForPower(watts);
          final word = decimal(s);
          if (Math.abs(settings.power(Float.parse(word).unwrapOr(Float.NaN)) - watts) > Math.max(1e-8, 1e-6 * watts))
            throw "Hot-wire S exceeds decimal power precision";
          lines.push(watts == 0 ? "M5" : 'M3 S$word');
          if (wait) {
            final settle = budget.settleSeconds;
            if (settle == null) throw "Hot-wire output wait needs explicit controller settling seconds";
            dwell(settle);
          }
        case Dwell(seconds, _):
          dwell(seconds);
        case ProgramStop(_):
          lines.push("M0");
        case OptionalStop(_):
          if (marlin != null) throw "Marlin M1 is unconditional; optional stops cannot be represented";
          lines.push("M1");
        case SetSetup(_, _):
        case End(_):
          lines.push("M5");
          lines.push(marlin == null ? "M2" : "M400");
          ended = true;
        case _:
          throw "Operation cannot be represented by the hot-wire post";
      }
    }
    if (!ended) {
      lines.push("M5");
      lines.push(marlin == null ? "M2" : "M400");
    }
    return lines.join("\n") + "\n";
  }

  /** The line's intersection with the two guide planes, minus guide datums. */
  public static function axes(pair:StationPoints, settings:HotWireSettings):Array<Float> {
    final span = pair.b.y - pair.a.y;
    if (!Math.isFinite(span) || Math.abs(span) <= 1e-12) throw "Hot-wire line must cross both guide planes";
    final result:Array<Float> = [];
    for (guide in [settings.left, settings.right]) {
      final t = (guide.y - pair.a.y) / span;
      result.push(pair.a.x + t * (pair.b.x - pair.a.x) - guide.x);
      result.push(pair.a.z + t * (pair.b.z - pair.a.z) - guide.z);
    }
    HotWireSettings.requireAxes(result);
    return result;
  }

  static function chords(side:PathGeometry, tolerance:Float):Int return switch side {
    case Line(_, _):
      1;
    case Arc(_, radius, _, sweep):
      final step = Math.min(Math.PI / 2, 4 * Math.asin(Math.sqrt(Math.min(1.0, tolerance / (2 * radius)))));
      final count = Math.ceil(Math.abs(sweep) / step);
      if (!Math.isFinite(count) || count > 2147483646) throw "Hot-wire chord subdivision exceeds its finite budget";
      Math.max(1, count).toInt();
    case _:
      throw "Hot-wire post needs paired planar lines or arcs";
  };

  static function decimal(value:Float):String {
    final text = CncWriter.number(value);
    if (text.contains("e") || text.contains("E")) throw "Hot-wire value exceeds fixed decimal precision";
    return text;
  }
}
