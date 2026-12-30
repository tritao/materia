package materia.cnc.commands;

import materia.cnc.commands.CncCommandService;
import materia.project.HxonInput;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.TravelEnvelope;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.fs.Files;

/** A program that has been read without errors, with the source it came from. */
private class OpenProgram {

  public function new(public final source:String, public final program:ToolpathProgram,
      public final controller:CncController) {}
}

/** Holds the open program and the machine it is read with, and carries out the CNC commands on them. */
class CncCommandHandler implements CncCommandService {
  static final OFFSETS:ReadonlyArray<WorkOffset> = [WorkOffset.G54, G55, G56, G57, G58, G59];

  /** The program that is open, for a caller to simulate or show. */
  public var program:Null<ToolpathProgram> {
    get return open?.program;
  }

  var open:Null<OpenProgram>;
  var machine = CncMachine([], [for (offset in OFFSETS) WorkOrigin(offset, CncPoint(0, 0, 0))],
    CncPoint(0, 0, 500), null);

  public function new() {}

  function current():Result<OpenProgram, CncCommandError> {
    final shown = open;
    return shown == null ? Err(CncCommandError("no_program", "Open a program first")) : Ok(shown);
  }

  public function inspectMachine():CncMachine return machine;

  public function configureMachine(request:ConfigureMachineRequest):Result<CncMachine, CncCommandError> {
    if (request.travel != null && request.clearTravel)
      return Err(CncCommandError("invalid_input", 'Provide either "travel" or "clearTravel", not both'));
    var tools = [for (tool in machine.tools) tool];
    for (tool in request.tools ?? []) {
      tools = tools.filter(other -> other.number != tool.number);
      tools.push(tool);
    }
    tools.sort((a, b) -> std.Comparison.compare(a.number, b.number));
    var workOffsets = [for (place in machine.workOffsets) place];
    for (origin in request.workOffsets ?? [])
      workOffsets = [for (other in workOffsets) other.offset == origin.offset ? origin : other];
    return change(machine with {
      tools: tools,
      workOffsets: workOffsets,
      home: request.home ?? machine.home,
      travel: request.clearTravel ? null : request.travel ?? machine.travel
    });
  }

  /** Takes on `next` if the open program can be read with it, and leaves everything as it was otherwise. */
  function change(next:CncMachine):Result<CncMachine, CncCommandError> {
    _ = try controllerOf(next);
    _ = try travelOf(next);
    final shown = open;
    if (shown != null) open = try read(shown.source, next);
    machine = next;
    return Ok(next);
  }

  public function checkGcode(request:GcodeInput):Result<GcodeCheck, CncCommandError> {
    final source = try textOf(request);
    return Ok(switch compile(source, machine) {
      case Ok(compiled):
        final valid = firstError(compiled.result) == null;
        GcodeCheck(valid, [for (found in compiled.result.diagnostics) GcodeProblem(found.severity == Error
          ? ProblemSeverity.Error : ProblemSeverity.Warning, found.code, found.span.line, found.span.column,
          found.message)], valid ? summarize(compiled.result.program, machine) : null);
      case Err(error):
        GcodeCheck(false, [GcodeProblem(ProblemSeverity.Error, error.code, 1, 1, error.message)], null);
    });
  }

  public function openGcode(request:GcodeInput):Result<CncProgramSummary, CncCommandError> {
    final next = try read(try textOf(request), machine);
    open = next;
    return Ok(summarize(next.program, machine));
  }

  public function inspectProgram():Result<CncProgramSummary, CncCommandError>
    return Ok(summarize((try current()).program, machine));

  public function listOperations(request:ListOperationsRequest):Result<CncOperations, CncCommandError> {
    final ops = (try current()).program.ops;
    final listed:Array<CncOperation> = [];
    final from = request.offset.min(ops.length);
    final count = request.limit.min(ops.length - from);
    for (index in from...from + count) listed.push(try describe(index, ops[index]));
    return Ok(CncOperations(ops.length, listed));
  }

  public function readGcode():Result<GcodeSource, CncCommandError> {
    final shown = try current();
    final undefined = summarize(shown.program, machine).undefinedTools;
    if (undefined.length > 0) {
      return Err(CncCommandError("undefined_tools",
        'The machine has no tool ${undefined.join(", ")}, which the program changes to'));
    }
    return Ok(GcodeSource(try attempt("export_failed", () -> CncWriter.write(shown.program, shown.controller))));
  }

  public function saveGcode(request:SaveGcodeRequest):Result<SavedGcode, CncCommandError> {
    final path = request.path;
    final content = Bytes.ofString((try readGcode()).source);
    try (request.overwrite ? Files.writeAtomic(path, content) : Files.create(path,
      content)).mapErr(error -> switch error {
        case AlreadyExists:
          CncCommandError("file_exists", 'There is already a file at "$path"; set overwrite to replace it');
        case _: CncCommandError("save_failed", 'Cannot write $path: $error');
      });
    return Ok(SavedGcode(path));
  }

  static function textOf(input:GcodeInput):Result<String, CncCommandError>
    return HxonInput.resolveText(input.path, input.source).mapErr(error -> CncCommandError(switch error {
      case ReadFailed(_, _): "read_failed";
      case MissingInput | AmbiguousInput: "invalid_input";
    }, HxonInput.describeError(error)));

  /** The kits' classes throw at what they cannot take. */
  static function attempt<T>(code:String, call:() -> T):Result<T, CncCommandError> {
    try return Ok(call()) catch (error:Exception) return Err(CncCommandError(code, error.message));
  }

  static function read(source:String, machine:CncMachine):Result<OpenProgram, CncCommandError> {
    final compiled = try compile(source, machine);
    final error = firstError(compiled.result);
    if (error != null) {
      final errors = compiled.result.diagnostics.count(found -> found.severity == Error);
      return Err(CncCommandError("invalid_program", errors == 1 ? '$error' : '$error (and ${errors - 1} more errors)'));
    }
    return Ok(OpenProgram(source, compiled.result.program, compiled.controller));
  }

  static function compile(source:String,
      machine:CncMachine):Result<{result:CncCompileResult, controller:CncController}, CncCommandError> {
    final controller = try controllerOf(machine), travel = try travelOf(machine);
    return attempt("invalid_program",
      () -> {
        result: CncCompiler.compileDetailed(source, controller, position(machine.home), travel),
        controller: controller
      });
  }

  static function firstError(result:CncCompileResult):Null<CncDiagnostic>
    return result.diagnostics.find(found -> found.severity == Error);

  static function controllerOf(machine:CncMachine):Result<CncController, CncCommandError> {
    final controller = CncController();
    for (tool in machine.tools) controller.toolLibrary.set(try attempt("invalid_tool", () -> shaped(tool)));
    for (place in machine.workOffsets) {
      controller.setWorkOffset(gCode(place.offset), metres(place.origin.x), metres(place.origin.y),
        metres(place.origin.z));
    }
    final home = position(machine.home);
    for (code in [28, 30]) controller.setHomePosition(code, home.x, home.y, home.z);
    return Ok(controller);
  }

  static function travelOf(machine:CncMachine):Result<Null<TravelEnvelope>, CncCommandError> {
    final travel = machine.travel;
    if (travel == null) return Ok(null);
    return Ok(try attempt("invalid_travel",
      () -> TravelEnvelope(position(travel.minimum), position(travel.maximum))));
  }

  static function shaped(tool:CncTool):Tool {
    var profile = switch tool.shape {
      case Flat(size): CutterProfile.flat(metres(size.diameter), metres(size.fluteLength));
      case Ball(size): CutterProfile.ball(metres(size.diameter), metres(size.fluteLength));
      case BullNose(size):
        CutterProfile.bullNose(metres(size.diameter), metres(size.cornerRadius), metres(size.fluteLength));
      case Vee(size):
        CutterProfile.vee(metres(size.diameter), size.angle * Math.PI / 180, metres(size.fluteLength));
    };
    final shank = tool.shank;
    final holder = tool.holder;
    if (shank != null) profile = profile.withShank(metres(shank.diameter), metres(shank.length));
    if (holder != null) profile = profile.withHolder(metres(holder.diameter), metres(holder.length));
    return Tool.shaped(tool.number, metres(tool.length), profile);
  }

  static function summarize(program:ToolpathProgram, machine:CncMachine):CncProgramSummary {
    var moves = 0;
    var feedLength = 0.0;
    var rapidLength = 0.0;
    var seconds = 0.0;
    final tools:Array<Int> = [];
    final offsets:Array<WorkOffset> = [];
    final low = [0.0, 0.0, 0.0];
    final high = [0.0, 0.0, 0.0];
    final frame = ToolpathFrame.of(program);
    var measured = false;
    function measure(kind:MoveKind, geometry:PathGeometry, feed:Float):Void {
      moves++;
      final length = GeometryTools.length(geometry);
      if (isRapid(kind)) {
        rapidLength += length;
      }
      else {
        feedLength += length;
        seconds += length / feed;
      }
    }
    for (op in program.ops) {
      frame.advance(op);
      switch op {
        case Move(kind, geometry, feed, _, _):
          measure(kind, geometry, feed);
          final origin = frame.setup.workOrigin;
          final offset = workOffset(frame.setup.id);
          if (!offsets.contains(offset)) offsets.push(offset);
          // A move starts where another went, or at home.
          for (distance in GeometryTools.extremeDistances(geometry)) {
            if (distance > 0) {
              final point = GeometryTools.pointAt(geometry, distance);
              for (axis => value in [point.x + origin.x, point.y + origin.y, point.z + origin.z]) {
                low[axis] = measured ? Math.min(low[axis], value) : value;
                high[axis] = measured ? Math.max(high[axis], value) : value;
              }
              measured = true;
            }
          }
        case MachineMove(kind, geometry, feed, _, _): measure(kind, geometry, feed);
        case ToolChange(number, _): if (!tools.contains(number)) tools.push(number);
        case Dwell(time, _): seconds += time;
        case _:
      }
    }
    tools.sort((a, b) -> std.Comparison.compare(a, b));
    return CncProgramSummary(program.ops.length, moves, tools,
      tools.filter(number -> !machine.tools.any(tool -> tool.number == number)), offsets, millimetres(feedLength),
      millimetres(rapidLength), seconds, !measured ? null : CncBounds(point(Vec3(low[0], low[1], low[2])),
      point(Vec3(high[0], high[1], high[2]))));
  }

  static function describe(index:Int, op:ToolpathOp):Result<CncOperation, CncCommandError> {
    function made(span:Provenance, action:CncAction):Result<CncOperation, CncCommandError>
      return Ok(CncOperation(index, span.line, action));
    return switch op {
      case Move(kind, geometry, feed, _, span): made(span, Move(move(kind, geometry, feed, false)));
      case MachineMove(kind, geometry, feed, _, span): made(span, Move(move(kind, geometry, feed, true)));
      case ToolChange(number, span): made(span, ToolChange(number));
      case ToolLengthOffset(_, length, span): made(span, ToolLength(millimetres(length)));
      case SetSetup(id, span): made(span, SelectWorkOffset(workOffset(id)));
      case Spindle(direction, rpm, span): made(span, Spindle(switch direction {
          case Off: 0.0;
          case Clockwise: rpm;
          case CounterClockwise: -rpm;
        }));
      case Coolant(mist, flood, span): made(span, Coolant(mist, flood));
      case Dwell(seconds, span): made(span, Dwell(seconds));
      case OptionalStop(span): made(span, Stop(true));
      case ProgramStop(span): made(span, Stop(false));
      case End(span): made(span, End);
      case _: Err(CncCommandError("unsupported_operation", 'Operation $index is not one of a milling program'));
    }
  }

  static function move(kind:MoveKind, geometry:PathGeometry, feed:Float, machineCoordinates:Bool):CncMove {
    final length = GeometryTools.length(geometry);
    return CncMove(isRapid(kind) ? CncMoveKind.Rapid : Feed, geometry.match(Line(_, _)) ? CncPath.Line : Arc,
      point(GeometryTools.pointAt(geometry, 0)), point(GeometryTools.pointAt(geometry, length)), millimetres(length),
      isRapid(kind) ? null : millimetres(feed) * 60, machineCoordinates);
  }

  /** Whether a move is written as `G0`. */
  static function isRapid(kind:MoveKind):Bool return kind.match(Rapid | Link | Retract);

  static function gCode(offset:WorkOffset):Int return 54 + OFFSETS.indexOf(offset);

  /** The work offset of a setup, which the controller numbers from 1. */
  static function workOffset(setup:String):WorkOffset return OFFSETS[Int.parse(setup).unwrapOr(1) - 1];

  static function metres(millimetres:Float):Float return millimetres / 1000;
  static function millimetres(metres:Float):Float return metres * 1000;
  static function position(at:CncPoint):Vec3 return Vec3(metres(at.x), metres(at.y), metres(at.z));
  static function point(at:Vec3):CncPoint
    return CncPoint(millimetres(at.x), millimetres(at.y), millimetres(at.z));
}
