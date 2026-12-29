package materia.toolpath.motion;

import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.setup.WireSweptClearance;

private typedef WirePhaseState = {
  watts:Float,
  remaining:Float,
  epoch:Int,
  index:Int,
  ?dwell:Bool,
  ?outputOnly:Bool
}

/** Conservative authored preflight, followed by checks on actual compiled
    motion. Readiness is established by a wait or explicit settling dwell;
    no temperature sensor or unmeasured warm-up is invented. */
class WireProcessChecks {
  public static function inspect(program:ToolpathProgram, machine:MachineBinding):Map<Int, WireMotionContext> {
    final contexts:Map<Int, WireMotionContext> = Map();
    final binding = machine.wire;
    if (binding == null) return contexts;
    final process = binding.process;
    final frame = ToolpathFrame.of(program);
    var watts = 0.0;
    var remaining = 0.0;
    var epoch = 0;
    for (index in 0...program.ops.length) {
      final op = program.ops[index];
      frame.advance(op);
      switch op {
        case Heat(name, Power(value), wait, source):
          if (process == null && value > 0) {
            throw WireProcessError("WIRE_PROCESS_MISSING", source,
              "Powered cutting needs an explicit wire process envelope");
          }
          final heater = machine.heaters.get(name);
          if (heater == null) throw WireProcessError("WIRE_HEATER", source, "Wire supply has no heater binding");
          try heater.command(Power(value)) catch (error:Exception)
            throw WireProcessError("WIRE_SUPPLY", source, '$error');
          if (process != null) {
            if (value != watts) epoch++;
            if (value == 0 || wait) remaining = 0;
            else if (value != watts) remaining = process.settlingSeconds;
          }
          watts = value;
          if (process != null) {
            contexts.set(index, phase(frame.setup, MoveKind.Cut, source, {
              watts: watts,
              remaining: remaining,
              epoch: epoch,
              index: index,
              outputOnly: true
            }));
          }
        case Heat(_, _, _, source):
          throw WireProcessError("WIRE_HEATER", source, "Wire supplies require watts, not temperature setpoints");
        case Dwell(seconds, source):
          if (process != null && seconds > 0) {
            contexts.set(index, phase(frame.setup, MoveKind.Cut, source, {
              watts: watts,
              remaining: remaining,
              epoch: epoch,
              index: index,
              dwell: true
            }));
          }
          remaining = Math.max(0, remaining - seconds);
        case ProgramStop(source), OptionalStop(source):
          if (process != null) {
            contexts.set(index, phase(frame.setup, MoveKind.Cut, source, {
              watts: watts,
              remaining: remaining,
              epoch: epoch,
              index: index,
              outputOnly: true
            }));
          }
          // Runtime removes open-loop output on hold. Reheat explicitly
          // after an operator stop; stale modal S is not renewed readiness.
          watts = 0;
          remaining = 0;
          epoch++;
        case Move(kind, geometry, _, _, source), MachineMove(kind, geometry, _, _, source):
          final local = frame.setup.wireFrame;
          if (local == null) throw WireProcessError("WIRE_FRAME", source, "Wire motion needs its station frame");
          try binding.validateSet(frame.setup) catch (error:Exception)
            throw WireProcessError("WIRE_INSTALLATION", source, '$error');
          final absolute = switch op {
            case MachineMove(_, _, _, _, _): true;
            case _: false;
          };
          final origin = absolute ? Vec3(0, 0, 0) : frame.setup.workOrigin;
          final world = WireFrame(Vec3(local.origin.x + origin.x, local.origin.y + origin.y,
            local.origin.z + origin.z), local.u, local.v, local.stationA, local.stationB);
          checkLine(geometry, world, binding, source);
          final stock = frame.setup.stock;
          if (process == null) {
            if (stock != null) {
              throw WireProcessError("WIRE_PROCESS_MISSING", source,
                "Stock cutting needs an explicit wire process envelope");
            }
            continue;
          }
          final context = phase(frame.setup, kind, source, {
            watts: watts,
            remaining: remaining,
            epoch: epoch,
            index: index
          });
          final block = context.stock;
          final fixtures = context.fixtures;
          final declared = binding.installedSet(local);
          for (wire in declared.offsets) {
            final shifted = GeometryOffset.translate(geometry, [wire.x, wire.y, 0.0]);
            try {
              final clear = WireSweptClearance.clear(shifted, world, block, process.maxKerf / 2, 1e-6,
                process.maxCells);
              if (!clear && context.rapid()) {
                throw WireProcessError("WIRE_RAPID_STOCK", source,
                  "Rapid wire sweep cannot be certified clear of stock");
              }
              if (!clear && watts <= 0)
                throw WireProcessError("WIRE_HEAT_OFF", source, "Cut inside stock needs wire power");
              for (fixture in fixtures) {
                if (!WireSweptClearance.clear(shifted, world, fixture, process.maxKerf / 2, 1e-6, process.maxCells)) {
                  throw WireProcessError("WIRE_FIXTURE", source,
                    'Wire sweep cannot be certified clear of fixture "${fixture.name}"');
                }
              }
            } catch (error:Exception) {
              if ((error is WireProcessError)) throw error;
              throw WireProcessError("WIRE_CLEARANCE_BUDGET", source, '$error');
            }
          }
          contexts.set(index, context);
        case _:
      }
    }
    return contexts;
  }

  static function phase(setup:Setup, kind:MoveKind, source:Provenance, state:WirePhaseState):WireMotionContext {
    final stock = setup.stock;
    if (stock == null) {
      throw WireProcessError("WIRE_STOCK_MISSING", source,
        "Process preflight needs stock placement in every setup");
    }
    final block = translated(Fixture("stock", stock.minX, stock.maxX, stock.minY, stock.maxY, stock.bottom,
      stock.top), setup.workOrigin);
    final fixtures = [for (fixture in stock.fixtures) translated(fixture, setup.workOrigin)];
    return WireMotionContext(kind, source, block, fixtures, {
      watts: state.watts,
      ready: state.watts > 0 && state.remaining <= 1e-12,
      settlingRemaining: state.remaining,
      heatEpoch: state.epoch,
      authoredOpIndex: state.index,
      dwell: state.dwell ?? false,
      outputOnly: state.outputOnly ?? false
    });
  }

  static function translated(box:Fixture, offset:Vec3):Fixture return Fixture(box.name, box.minX + offset.x,
    box.maxX + offset.x, box.minY + offset.y, box.maxY + offset.y, box.minZ + offset.z, box.maxZ + offset.z);

  static function checkLine(geometry:PathGeometry, frame:WireFrame, binding:WireBinding, source:Provenance):Void {
    final linear = switch geometry {
      case Ruled(Line(_, _), Line(_, _)): true;
      case _: false;
    };
    if (!linear) return;
    final map = binding.kinematics.affineMap();
    if (map == null) throw WireProcessError("WIRE_GEOMETRY", source, "Wire geometry needs its affine tower map");
    final boundLower = binding.lower;
    final boundUpper = binding.upper;
    final length = RuledGeometry.length(geometry);
    final values:Array<Array<Float>> = [];
    for (distance in [0.0, length]) {
      final pair = frame.pointsAt(geometry, distance);
      final points = [pair.a.x, pair.a.y, pair.a.z, pair.b.x, pair.b.y, pair.b.z];
      final q = map.mapCoordinates(points, true);
      final actual = binding.kinematics.stationPoints(q);
      for (i in 0...6) {
        if (Math.abs(actual[i] - points[i]) > 1e-9) {
          throw WireProcessError("WIRE_GEOMETRY", source,
            "Material station planes differ from installed kinematics");
        }
      }
      if (boundLower != null && boundUpper != null) {
        for (i in 0...4) {
          if (q[i] < boundLower[i] - 1e-12 || q[i] > boundUpper[i] + 1e-12)
            throw WireProcessError("WIRE_TRAVEL", source, 'Tower ${binding.axisIds[i]} joint limit exceeded');
        }
      }
      values.push(q);
    }
    final problem = binding.kinematics.linearSpanProblem(values[0], values[1]);
    if (problem != null) throw WireProcessError("WIRE_SPRING", source, problem);
  }
}
