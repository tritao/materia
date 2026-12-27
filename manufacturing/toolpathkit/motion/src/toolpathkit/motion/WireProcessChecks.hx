package toolpathkit.motion;

import spatialkit.Vec3;
import toolpathkit.geometry.GeometryOffset;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.path.RuledGeometry;
import toolpathkit.path.ToolpathFrame;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.Setup;
import toolpathkit.setup.WireFrame;
import toolpathkit.setup.WireSweptClearance;

/** Conservative authored preflight, followed by checks on actual compiled
    motion. Readiness is established by a wait or explicit settling dwell;
    no temperature sensor or unmeasured warm-up is invented. */
class WireProcessChecks {
  public static function inspect(program:ToolpathProgram, machine:MachineBinding):Map<Int, WireMotionContext> {
    var contexts:Map<Int, WireMotionContext> = new Map(), binding = machine.wire;
    if (binding == null) return contexts;
    var process = binding.process, frame = ToolpathFrame.of(program), watts = 0.0, remaining = 0.0, epoch = 0;
    for (index in 0...program.ops.length) {
      var op = program.ops[index];
      frame.advance(op);
      switch op {
        case Heat(name, Power(value), wait, source):
          if (process == null && value > 0) {
            throw new WireProcessError("WIRE_PROCESS_MISSING", source,
              "Powered cutting needs an explicit wire process envelope");
          }
          var heater = machine.heaters.get(name);
          if (heater == null) throw new WireProcessError("WIRE_HEATER", source, "Wire supply has no heater binding");
          try heater.command(Power(value)) catch (error:Exception)
            throw new WireProcessError("WIRE_SUPPLY", source, '$error');
          if (process != null) {
            if (value != watts) epoch++;
            if (value == 0 || wait) remaining = 0;
            else if (value != watts) remaining = process.settlingSeconds;
          }
          watts = value;
          if (process != null)
            contexts.set(index, phase(frame.setup, MoveKind.Cut, source, watts, remaining, epoch, index, false, true));
        case Heat(_, _, _, source):
          throw new WireProcessError("WIRE_HEATER", source, "Wire supplies require watts, not temperature setpoints");
        case Dwell(seconds, source):
          if (process != null && seconds > 0)
            contexts.set(index, phase(frame.setup, MoveKind.Cut, source, watts, remaining, epoch, index, true));
          remaining = Math.max(0, remaining - seconds);
        case ProgramStop(source), OptionalStop(source):
          if (process != null)
            contexts.set(index, phase(frame.setup, MoveKind.Cut, source, watts, remaining, epoch, index, false, true));
          // Runtime removes open-loop output on hold. Reheat explicitly
          // after an operator stop; stale modal S is not renewed readiness.
          watts = 0;
          remaining = 0;
          epoch++;
        case Move(kind, geometry, _, _, source), MachineMove(kind, geometry, _, _, source):
          var local = frame.setup.wireFrame;
          if (local == null) throw new WireProcessError("WIRE_FRAME", source, "Wire motion needs its station frame");
          try binding.validateSet(frame.setup) catch (error:Exception)
            throw new WireProcessError("WIRE_INSTALLATION", source, '$error');
          var absolute = switch op {
            case MachineMove(_, _, _, _, _): true;
            case _: false;
          };
          var origin = absolute ? new Vec3(0, 0, 0) : frame.setup.workOrigin;
          var world = new WireFrame(new Vec3(local.origin.x + origin.x, local.origin.y + origin.y,
            local.origin.z + origin.z), local.u, local.v, local.stationA, local.stationB);
          checkLine(geometry, world, binding, source);
          var stock = frame.setup.stock;
          if (process == null) {
            if (stock != null) {
              throw new WireProcessError("WIRE_PROCESS_MISSING", source,
                "Stock cutting needs an explicit wire process envelope");
            }
            continue;
          }
          var context = phase(frame.setup, kind, source, watts, remaining, epoch, index);
          var block = context.stock, fixtures = context.fixtures, declared = binding.installedSet(local);
          for (wire in declared.offsets) {
            var shifted = GeometryOffset.translate(geometry, [wire.x, wire.y, 0.0]);
            try {
              var clear = WireSweptClearance.clear(shifted, world, block, process.maxKerf / 2, 1e-6, process.maxCells);
              if (!clear && context.rapid()) {
                throw new WireProcessError("WIRE_RAPID_STOCK", source,
                  "Rapid wire sweep cannot be certified clear of stock");
              }
              if (!clear && watts <= 0)
                throw new WireProcessError("WIRE_HEAT_OFF", source, "Cut inside stock needs wire power");
              for (fixture in fixtures) {
                if (!WireSweptClearance.clear(shifted, world, fixture, process.maxKerf / 2, 1e-6, process.maxCells)) {
                  throw new WireProcessError("WIRE_FIXTURE", source,
                    'Wire sweep cannot be certified clear of fixture "${fixture.name}"');
                }
              }
            } catch (error:Exception) {
              if ((error is WireProcessError)) throw error;
              throw new WireProcessError("WIRE_CLEARANCE_BUDGET", source, '$error');
            }
          }
          contexts.set(index, context);
        case _:
      }
    }
    return contexts;
  }

  static function phase(setup:Setup, kind:MoveKind, source:Provenance, watts:Float, remaining:Float, epoch:Int,
      index:Int, dwell:Bool = false, outputOnly:Bool = false):WireMotionContext {
    var stock = setup.stock;
    if (stock == null) {
      throw new WireProcessError("WIRE_STOCK_MISSING", source,
        "Process preflight needs stock placement in every setup");
    }
    var block = translated(new Fixture("stock", stock.minX, stock.maxX, stock.minY, stock.maxY, stock.bottom,
      stock.top), setup.workOrigin);
    var fixtures = [for (fixture in stock.fixtures) translated(fixture, setup.workOrigin)];
    return new WireMotionContext(kind, source, block, fixtures, watts, watts > 0 && remaining <= 1e-12, remaining,
      epoch, index, dwell, outputOnly);
  }

  static function translated(box:Fixture, offset:Vec3):Fixture return new Fixture(box.name, box.minX + offset.x,
    box.maxX + offset.x, box.minY + offset.y, box.maxY + offset.y, box.minZ + offset.z, box.maxZ + offset.z);

  static function checkLine(geometry:PathGeometry, frame:WireFrame, binding:WireBinding, source:Provenance):Void {
    var linear = switch geometry {
      case Ruled(Line(_, _), Line(_, _)): true;
      case _: false;
    };
    if (!linear) return;
    var map = binding.kinematics.affineMap();
    if (map == null) throw new WireProcessError("WIRE_GEOMETRY", source, "Wire geometry needs its affine tower map");
    var boundLower = binding.lower, boundUpper = binding.upper;
    var length = RuledGeometry.length(geometry), values:Array<Array<Float>> = [];
    for (distance in [0.0, length]) {
      var pair = frame.pointsAt(geometry, distance);
      var points = [pair.a.x, pair.a.y, pair.a.z, pair.b.x, pair.b.y, pair.b.z];
      var q = map.mapCoordinates(points, true), actual = binding.kinematics.stationPoints(q);
      for (i in 0...6) {
        if (Math.abs(actual[i] - points[i]) > 1e-9) {
          throw new WireProcessError("WIRE_GEOMETRY", source,
            "Material station planes differ from installed kinematics");
        }
      }
      if (boundLower != null && boundUpper != null) {
        for (i in 0...4) {
          if (q[i] < boundLower[i] - 1e-12 || q[i] > boundUpper[i] + 1e-12)
            throw new WireProcessError("WIRE_TRAVEL", source, 'Tower ${binding.axisIds[i]} joint limit exceeded');
        }
      }
      values.push(q);
    }
    var problem = binding.kinematics.linearSpanProblem(values[0], values[1]);
    if (problem != null) throw new WireProcessError("WIRE_SPRING", source, problem);
  }
}
