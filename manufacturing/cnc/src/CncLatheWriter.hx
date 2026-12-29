package materia.cnc;

import materia.spatial.Vec3;
import materia.toolpath.geometry.ArcPlane;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;

typedef CncLatheOptions = {
  /** `X` words are diameters (`G7`, the default) rather than radii (`G8`). */
  ?diameterMode:Bool
}

/**
 * LinuxCNC lathe post for turning programs, in millimetres. The program's `X` is the radius and `Z` the spindle
 * axis; `Y` must stay zero. Tools are called in turret format (`T0101 M6`), the spindle runs at constant RPM, and
 * moves under `FeedPerRevolution` are written as synchronized `G33` threading passes.
 */
class CncLatheWriter {
  public static function write(program:ToolpathProgram, ?options:CncLatheOptions):String {
    if (program == null) throw "Lathe G-code export needs a program";
    final diameterMode = options?.diameterMode ?? true;
    final lines = ["G18 G21 G90 G94", diameterMode ? "G7" : "G8", "G61"];
    var pitch = 0.0;
    var spindleStopped = false;
    var ended = false;
    function words(point:Vec3):String {
      if (Math.abs(point.y) > 1e-9) throw "Lathe G-code has no Y axis";
      return 'X${CncWriter.millimetres(diameterMode ? point.x * 2 : point.x)} Z${CncWriter.millimetres(point.z)}';
    }
    for (op in program.ops) {
      switch op {
        case SetSetup(id, _):
          lines.push('G${workOffset(id)}');
        case Move(Rapid, geometry, _, _, span), Move(Link, geometry, _, _, span), Move(Retract, geometry, _, _, span):
          switch geometry {
            case Line(_, end):
              lines.push('G0 ${words(end)}');
            case _:
              throw 'Lathe export line ${span.line}: a rapid needs a line';
          }
        case Move(_, geometry, speed, _, span):
          if (!(speed > 0)) throw 'Lathe export line ${span.line}: a feed move needs positive speed';
          switch geometry {
            case Line(start, end):
              if (pitch > 0) {
                if (Math.abs(end.z - start.z) <= 1e-12)
                  throw 'Lathe export line ${span.line}: threading must move in Z';
                lines.push('G33 ${words(end)} K${CncWriter.millimetres(pitch)}');
              } else {
                lines.push('G1 ${words(end)} F${CncWriter.number(speed * 60000.0)}');
              }
            case Circular(center, _, _, sweep, plane, rise):
              if (pitch > 0 || plane != ArcPlane.XZ || Math.abs(rise) > 1e-12) {
                throw 'Lathe export line ${span.line}: only arcs in the XZ plane can be posted';
              }
              final start = GeometryTools.pointAt(geometry, 0.0);
              final end = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
              // I and K are radius offsets from the start, in diameter mode too.
              lines.push('${sweep > 0.0 ? "G2" : "G3"} ${words(end)} I${CncWriter.millimetres(center.x - start.x)} '
                + 'K${CncWriter.millimetres(center.z - start.z)} F${CncWriter.number(speed * 60000.0)}');
            case _:
              throw 'Lathe export line ${span.line}: only lines and XZ arcs can be posted';
          }
        case FeedPerRevolution(_, _, distance, _):
          pitch = distance;
        case ToolChange(number, _):
          final turret = '$number'.padStart(2, "0");
          lines.push('T$turret$turret M6');
        case Spindle(direction, rpm, _):
          switch direction {
            case Off:
              lines.push("M5");
              spindleStopped = true;
            case Clockwise, CounterClockwise:
              if (!(rpm > 0)) throw "Lathe spindle start needs positive RPM";
              lines.push('G97 S${CncWriter.number(rpm)} ${direction == Clockwise ? "M3" : "M4"}');
              spindleStopped = false;
          }
        case Dwell(seconds, _):
          lines.push('G4 P${CncWriter.number(seconds)}');
        case Coolant(mist, flood, _):
          if (!mist && !flood) lines.push("M9");
          if (mist) lines.push("M7");
          if (flood) lines.push("M8");
        case ToolLengthOffset(number, _, _):
          lines.push(number == 0 ? "G49" : 'G43 H$number');
        case OptionalStop(_):
          lines.push("M1");
        case ProgramStop(_):
          lines.push("M0");
        case End(_):
          if (!spindleStopped) lines.push("M5");
          lines.push("M2");
          ended = true;
        case MachineMove(_, _, _, _, span):
          throw 'Lathe export line ${span.line}: machine-coordinate moves are not supported';
        case PositionJoint(_, _, _), WaitSignal(_, _, _, _), ElectronicGear(_, _, _), ReleaseGear(_, _),
          Deposit(_, _, _, _), DepositOff(_), FilamentMove(_, _, _), Heat(_, _, _, _), Fan(_, _, _), Layer(_, _, _),
          Feature(_, _), PrintObject(_, _, _):
          throw "Lathe G-code cannot express indexing, gearing or printing operations";
      }
    }
    if (!ended) {
      if (!spindleStopped) lines.push("M5");
      lines.push("M2");
    }
    return lines.join("\n") + "\n";
  }

  /** Setup IDs `1` to `6` are `G54` to `G59`. */
  static function workOffset(id:String):Int {
    final number = switch Int.parse(id) {
      case Ok(value): value;
      case Err(_): 0;
    };
    if (number < 1 || number > 6) throw 'Lathe export cannot map setup $id to G54-G59';
    return number + 53;
  }
}
