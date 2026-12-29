package materia.cnc;

import materia.spatial.Vec3;
import materia.toolpath.geometry.ArcPlane;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.TravelEnvelope;

/** LinuxCNC post for shared toolpath operations, in millimetres. */
class CncWriter {
  public static function write(program:ToolpathProgram, controller:CncController, ?travel:TravelEnvelope):String {
    if (program == null || controller == null) throw "G-code export needs a program and controller";
    if (controller.dialect == HotWire) throw "Hot-wire G-code needs its dedicated tower-coordinate post";
    final ops = program.ops;
    for (op in ops) {
      switch op {
        case Move(_, Ruled(_, _), _, _, span), MachineMove(_, Ruled(_, _), _, _, span):
          throw 'CNC export line ${span.line}: ruled paths need a hot-wire post';
        case _:
      }
    }
    final printing = materia.toolpath.path.PrinterOps.first(ops);
    if (printing
      != null) {
      throw 'CNC export line ${materia.toolpath.path.PrinterOps.provenance(printing).line}: LinuxCNC has no extruder, heater or fan; '
        + 'write printing operations with the printer writer';
    }
    var activeSetup = program.setups[0];
    // Each setup is validated alone, so it starts with the tool state in effect.
    var activeTool:Null<ToolpathOp> = null;
    var activeLength:Null<ToolpathOp> = null;
    final bySetup = Map<String, Array<ToolpathOp>>();
    for (setup in program.setups) bySetup.set(setup.id, []);
    function setupOps(id:String):Array<ToolpathOp> {
      var list = bySetup.get(id);
      if (list == null) {
        list = [];
        bySetup.set(id, list);
      }
      return list;
    }
    for (op in ops) {
      switch op {
        case SetSetup(id, _):
          for (setup in program.setups) {
            if (setup.id == id) activeSetup = setup;
          }
          for (state in [activeTool, activeLength]) {
            if (state != null) setupOps(activeSetup.id).push(state);
          }
        case ToolChange(_, _):
          activeTool = op;
          setupOps(activeSetup.id).push(op);
        case ToolLengthOffset(_, _, _):
          activeLength = op;
          setupOps(activeSetup.id).push(op);
        case _:
          setupOps(activeSetup.id).push(op);
      }
    }
    for (setup in program.setups) {
      if (setup.stock != null) setup.validate(setupOps(setup.id), program.tools);
    }
    if (travel != null) {
      final violations = travel.check(program);
      if (violations.length > 0) throw 'CNC export line ${violations[0].provenance.line}: ${violations[0].message()}';
    }
    final lines = ["G21 G90 G17 G61"];
    var plane = ArcPlane.XY;
    var activeTolerance = 0.0;
    function setTolerance(tolerance:Float):Void {
      if (!Math.isFinite(tolerance) || tolerance < 0.0) throw "CNC G-code needs a nonnegative finite tolerance";
      if (Math.abs(tolerance - activeTolerance) <= 1e-12) return;
      lines.push(tolerance == 0.0 ? "G61" : 'G64 P${millimetres(tolerance)}');
      activeTolerance = tolerance;
    }
    var index = 0;
    while (index < ops.length) {
      final op = ops[index];
      switch op {
        case SetSetup(id, _):
          lines.push('G${controller.gCodeForSetup(id)}');
        case MachineMove(kind, geometry, speed, tolerance, _):
          switch geometry {
            case Line(_, end):
              if (kind == Rapid) {
                lines.push('G53 G0 ${xyz(end)}');
              }
              else {
                if (speed <= 0.0) throw "CNC G-code feed needs positive speed";
                setTolerance(tolerance);
                lines.push('G53 G1 F${number(speed * 60000.0)} ${xyz(end)}');
              }
            case _:
              throw "CNC G-code export needs a line for machine move";
          }
        case Move(Rapid, geometry, _, _, _), Move(Link, geometry, _, _, _), Move(Retract, geometry, _, _, _):
          switch geometry {
            case Line(start, end):
              lines.push((Math.abs(start.x - end.x) < 1e-12
                && Math.abs(start.y - end.y) < 1e-12) ? 'G0 Z${millimetres(end.z)}' : 'G0 ${xyz(end)}');
            case _:
              throw "CNC rapid export needs a line";
          }
        case Move(_, geometry, speed, blend, _):
          if (speed <= 0.0) throw "CNC G-code feed needs positive speed";
          setTolerance(blend);
          var command = 'F${number(speed * 60000.0)} ';
          switch geometry {
            case Line(_, end):
              command += 'G1 ${xyz(end)}';
            case Arc(center, _, _, sweep):
              if (plane != XY) {
                command += "G17 ";
                plane = XY;
              }
              final start = GeometryTools.pointAt(geometry, 0.0);
              final end = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
              command += '${sweep < 0.0 ? "G2" : "G3"} ${xyz(end)} '
                + 'I${millimetres(center.x - start.x)} ' + 'J${millimetres(center.y - start.y)}';
            case Circular(center, _, _, sweep, arcPlane, _):
              if (plane != arcPlane) {
                command += switch arcPlane {
                  case XY:
                    "G17 ";
                  case XZ:
                    "G18 ";
                  case YZ:
                    "G19 ";
                };
                plane = arcPlane;
              }
              final start = GeometryTools.pointAt(geometry, 0.0);
              final end = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
              final clockwise = arcPlane == XZ ? sweep > 0.0 : sweep < 0.0;
              command += '${clockwise ? "G2" : "G3"} ${xyz(end)} ';
              command += switch arcPlane {
                case XY:
                  'I${millimetres(center.x - start.x)} J${millimetres(center.y - start.y)}';
                case XZ:
                  'I${millimetres(center.x - start.x)} K${millimetres(center.z - start.z)}';
                case YZ:
                  'J${millimetres(center.y - start.y)} K${millimetres(center.z - start.z)}';
              };
            case Ruled(_, _):
              throw "Ruled paths need a hot-wire post";
          }
          lines.push(command);
        case Dwell(seconds, _):
          lines.push('G4 P${number(seconds)}');
        case ToolChange(number, _):
          lines.push('T$number M6');
          final tool = program.tools.tool(number);
          lines.push('(T$number D${millimetres(tool.nominalDiameter)} measured ${millimetres(tool.diameter)}, ${tool.cutter == null ? "flat" : "profiled"})');
          if (tool.length == 0) lines.push("(touch off Z with this tool; no length offset)");
        case ToolLengthOffset(number, length, _):
          if (number > 0 && Math.abs(controller.toolLength(number) - length)
            > 1e-9) {
            throw 'CNC G-code H$number length disagrees with controller setup';
          }
          lines.push(number == 0 ? "G49" : 'G43 H$number');
        case OptionalStop(_):
          lines.push("M1");
        case ProgramStop(_):
          lines.push("M0");
        case End(_):
          lines.push("M2");
        case PositionJoint(joint, position, span):
          lines.push('G0 ${rotaryWord(joint, controller, span.line)}${number(position * 180 / Math.PI)}');
        case WaitSignal(_, _, _, _), FeedPerRevolution(_, _, _, _), ElectronicGear(_, _, _), ReleaseGear(_,
          _):
          throw "Controller has no electronic gearbox export binding";
        case Spindle(direction, rpm, _):
          switch direction {
            case Off:
              lines.push("M5");
            case Clockwise, CounterClockwise:
              if (rpm <= 0.0) throw "CNC spindle start needs positive RPM";
              lines.push('S${number(rpm)} ${direction == Clockwise ? "M3" : "M4"}');
          }
        case Coolant(mist, flood, _):
          if (!mist && !flood) {
            lines.push("M9");
          }
          else {
            if (mist) lines.push("M7");
            if (flood) lines.push("M8");
          }
        case Deposit(_,
          _, _, _), DepositOff(_), FilamentMove(_, _, _), Heat(_, _, _, _), Fan(_, _, _), Layer(_, _, _), Feature(_,
          _), PrintObject(_,
          _,
          _):
          throw "printing operations were refused above";
      }
      index++;
    }
    return lines.join("\n") + "\n";
  }

  /**
    The G-code word that positions `joint`: a joint named `A`, `B` or `C` uses that word. The controller's bound
    rotary joint uses the last part of its name when that is `A`, `B` or `C`, and `A` otherwise.
   **/
  static function rotaryWord(joint:String, controller:CncController, line:Int):String {
    if (joint == "A" || joint == "B" || joint == "C") return joint;
    if (joint != controller.rotaryJoint)
      throw 'CNC export line $line: unknown rotary axis "$joint"; name it A, B or C, or bind it with setRotaryAxis';
    final parts = joint.split("/");
    final name = parts[parts.length - 1];
    return name == "B" || name == "C" ? name : "A";
  }

  public static function xyz(point:Vec3):String return 'X${millimetres(point.x)} Y${millimetres(point.y)} Z${millimetres(point.z)}';

  public static function millimetres(metres:Float):String return number(metres * 1000.0);

  /** Six decimal places in millimetres avoid exponent syntax in G-code. */
  public static function number(value:Float):String {
    if (!Math.isFinite(value)) throw "CNC G-code cannot export non-finite values";
    final sign = value < 0.0 ? "-" : "";
    final magnitude = Math.abs(value);
    var whole = Math.floor(magnitude);
    var fraction = Math.round((magnitude - whole) * 1000000.0);
    if (fraction == 1000000) {
      whole++;
      fraction = 0;
    }
    if (fraction == 0) return sign + '$whole';
    var digits = '$fraction'.padStart(6, "0");
    while (digits.endsWith("0")) digits = digits.removeSuffix("0");
    return sign + '$whole' + "." + digits;
  }
}
