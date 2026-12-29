package materia.toolpath.path;

import materia.spatial.Vec3;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.WireFrame;
import std.collections.ReadonlyArray;

typedef WireFinding = {
  final opIndex:Int;
  final code:String;
  final provenance:Provenance;
  final message:String;
}

/**
  Wire geometry invariants before planning. Heat/stock/travel process rules
  also need the compiled trajectory and remain a separate pre-run check.
 **/
class WireOps {
  public static function validate(ops:ReadonlyArray<ToolpathOp>, setups:Array<Setup>):Array<WireFinding> {
    var setup = setups[0];
    var previous:Null<RuledGeometry.StationPoints> = null;
    var toolLength = 0.0;
    var depositing = false;
    final findings:Array<WireFinding> = [];
    for (index in 0...ops.length) {
      switch ops[index] {
        case SetSetup(id, _):
          for (candidate in setups) {
            if (candidate.id == id) setup = candidate;
          }
          previous = null;
        case ToolLengthOffset(_, length, _):
          toolLength = length;
        case Deposit(_, _, _, _):
          depositing = true;
        case DepositOff(_):
          depositing = false;
        case Move(kind, geometry, feed, tolerance, span), MachineMove(kind, geometry, feed, tolerance, span):
          try {
            switch geometry {
              case Ruled(a, b):
                final frame = setup.wireFrame;
                if (frame == null) throw "Ruled motion needs a wire frame in its setup";
                if (depositing) throw "Wire motion cannot deposit filament";
                if (toolLength != 0) throw "Wire motion does not use a tool-length offset";
                final total = RuledGeometry.length(geometry);
                final start = RuledGeometry.pointsAt(geometry, 0);
                final end = RuledGeometry.pointsAt(geometry, total);
                for (p in [start.a, end.a]) {
                  if (Math.abs(p.z - frame.stationA) > 1e-12) throw "Side A is outside station plane A";
                }
                for (p in [start.b, end.b]) {
                  if (Math.abs(p.z - frame.stationB) > 1e-12) throw "Side B is outside station plane B";
                }
                final machineMove = switch ops[index] {
                  case MachineMove(_, _, _, _, _):
                    true;
                  case _:
                    false;
                };
                final physicalStart = {
                  a: physical(frame, setup.workOrigin, start.a, machineMove),
                  b: physical(frame, setup.workOrigin, start.b, machineMove)
                };
                if (previous != null
                  && (physicalStart.a.distanceTo(previous.a) > 1e-9
                  || physicalStart.b.distanceTo(previous.b) > 1e-9)) {
                  throw "Consecutive wire moves must join at both stations";
                }
                if (!Math.isFinite(feed) || feed < 0 || ((kind == Cut || kind == Plunge || kind == Ramp) && feed == 0))
                  throw "Wire feed must be finite and positive for cutting";
                if (!Math.isFinite(tolerance) || tolerance < 0) throw "Wire tolerance must be finite and nonnegative";
                if (RuledGeometry.sideLength(a) == 0 || RuledGeometry.sideLength(b) == 0) {
                  findings.push({
                    opIndex: index,
                    code: "WIRE_PIVOT",
                    provenance: span,
                    message: 'Station ${RuledGeometry.sideLength(a) == 0 ? "A" : "B"} is stationary during this wire pivot'
                  });
                }
                previous = {
                  a: physical(frame, setup.workOrigin, end.a, machineMove),
                  b: physical(frame, setup.workOrigin, end.b, machineMove)
                };
              case _:
                if (setup.wireFrame != null) throw "A wire setup needs paired station motion";
                previous = null;
            }
          } catch (error:Exception) {
            final source = span.operationId == null ? 'G-code line ${span.line}' : 'CAM operation ${span.operationId}';
            throw 'wire path op $index ($source): $error';
          }
        case _:
      }
    }
    return findings;
  }

  static function physical(frame:WireFrame, origin:Vec3, point:Vec3, machine:Bool):Vec3 {
    final q = frame.point(point);
    return machine ? q : Vec3(q.x + origin.x, q.y + origin.y, q.z + origin.z);
  }
}
