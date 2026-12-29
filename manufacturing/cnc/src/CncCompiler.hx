package materia.cnc;

import materia.cnc.CncDiagnostic.CncSeverity;
import materia.cnc.interp.CncInterpreter;
import materia.cnc.parse.CncLexer;
import materia.cnc.printer.PrinterInterpreter;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.TravelEnvelope;

/** Parses and interprets G-code into the shared toolpath format. */
class CncCompiler {
  /** Returns diagnostics and the surviving toolpath operations. */
  public static function compileDetailed(source:String,
      controller:CncController, ?start:Vec3, ?travel:TravelEnvelope):CncCompileResult {
    if (controller == null) throw "CNC compiler needs a controller";
    if (controller.dialect == HotWire) {
      if (start != null || travel != null)
        throw "Hot-wire import needs four-axis start/travel through its wire binding";
      return compileHotWire(source, controller);
    }
    final initial = start ?? Vec3(0.0, 0.0, 0.0);
    if (!Math.isFinite(initial.x)
      || !Math.isFinite(initial.y) || !Math.isFinite(initial.z)) {
      throw "CNC start needs finite XYZ";
    }
    if (controller.dialect == Printer) return compilePrinter(source, controller, initial, travel);
    final setups = [setupFor(controller, "1")];
    if (source == null) {
      final error = CncDiagnostic(Error, "CNC_NULL_SOURCE", Provenance(1, 1, 0), "CNC source must not be null");
      return CncCompileResult(ToolpathProgram([], controller.toolLibrary, setups), [error]);
    }
    final parsed = CncLexer.parse(source);
    final interpreter = CncInterpreter(controller, initial);
    final interpreted = interpreter.interpret(parsed.blocks);
    final compensated = CncCompensator.resolve(interpreted);
    final machineOps = compensated.ops;
    var diagnostics = parsed.diagnostics.concat(interpreter.diagnostics);
    diagnostics = diagnostics.concat(compensated.diagnostics);
    final known = Map<String, Bool>();
    known.set("1", true);
    for (op in machineOps) {
      if (op is SetSetup(id, _)) {
        if (!known.exists(id)) {
          setups.push(setupFor(controller, id));
          known.set(id, true);
        }
      }
    }
    // The interpreter tracks the controlled point in machine coordinates;
    // moves become programmed points in the active setup (see ToolpathOp).
    final ops:Array<ToolpathOp> = [];
    var offset = controller.workOffset(54);
    var toolLength = 0.0;
    for (op in machineOps) {
      switch op {
        case SetSetup(id, _):
          offset = controller.workOffset(controller.gCodeForSetup(id));
          ops.push(op);
        case ToolLengthOffset(_, length, _):
          toolLength = length;
          ops.push(op);
        case Move(kind, geometry, feed, tolerance, provenance):
          ops.push(ToolpathOp.Move(kind,
            GeometryOffset.translate(geometry, [-offset[0], -offset[1], -offset[2] - toolLength]),
            feed,
            tolerance,
            provenance));
        case _:
          ops.push(op);
      }
    }
    if (travel != null) {
      for (violation in travel.check(ToolpathProgram(ops,
        controller.toolLibrary, setups))) {
        diagnostics.push(CncDiagnostic(Error,
          "CNC_TRAVEL",
          violation.provenance,
          violation.message()));
      }
    }
    if (ops.length == 0 && diagnostics.length == 0) {
      diagnostics.push(CncDiagnostic(Error,
        "CNC_EMPTY",
        Provenance(1, 1, 0),
        "G-code contains no executable motion or barrier"));
    }
    diagnostics.sort((a, b) -> {
      if (a.span.line != b.span.line) return a.span.line - b.span.line;
      return a.span.column - b.span.column;
    });
    return CncCompileResult(ToolpathProgram(ops, controller.toolLibrary, setups), diagnostics);
  }

  /**
    Tower coordinates use their installed guide-zero datums. Imported
    stations are at the tower planes, with work offsets resolved.
   **/
  public static function compileHotWire(source:String,
      controller:CncController, ?start:Array<Float>):CncCompileResult {
    final settings = controller.hotwire;
    if (settings == null) throw "Hot-wire import needs a configured hot-wire controller";
    final setup = Setup("1", Vec3(0, 0, 0), null, settings.frame, settings.wires);
    if (source == null) {
      return CncCompileResult(ToolpathProgram([], controller.toolLibrary, [setup]),
        [CncDiagnostic(Error, "CNC_NULL_SOURCE", Provenance(1, 1, 0), "CNC source must not be null")]);
    }
    final parsed = CncLexer.parse(source, HotWire);
    final interpreter = materia.cnc.hotwire.HotWireInterpreter(settings, start ?? [0.0, 0.0, 0.0, 0.0]);
    final ops = interpreter.interpret(parsed.blocks);
    final diagnostics = parsed.diagnostics.concat(interpreter.diagnostics);
    if (ops.length == 0 && diagnostics.length == 0) {
      diagnostics.push(CncDiagnostic(Error,
        "CNC_EMPTY",
        Provenance(1, 1, 0),
        "G-code contains no executable motion or barrier"));
    }
    diagnostics.sort((a, b) -> a.span.line == b.span.line ? a.span.column - b.span.column : a.span.line - b.span.line);
    return CncCompileResult(ToolpathProgram(ops, controller.toolLibrary, [setup]), diagnostics);
  }

  /** Printer G-code: one setup at the machine origin, markers and comments kept. */
  static function compilePrinter(source:String,
      controller:CncController, start:Vec3, travel:Null<TravelEnvelope>):CncCompileResult {
    final setups = [Setup("1", Vec3(0.0, 0.0, 0.0))];
    if (source == null) {
      final error = CncDiagnostic(Error, "CNC_NULL_SOURCE", Provenance(1, 1, 0), "CNC source must not be null");
      return CncCompileResult(ToolpathProgram([], controller.toolLibrary, setups), [error]);
    }
    final parsed = CncLexer.parse(source, Printer);
    final interpreter = PrinterInterpreter(controller, start);
    final ops = interpreter.interpret(parsed.blocks);
    final diagnostics = parsed.diagnostics.concat(interpreter.diagnostics);
    final program = ToolpathProgram(ops, controller.toolLibrary, setups);
    if (travel != null) {
      for (violation in travel.check(program)) {
        diagnostics.push(CncDiagnostic(Error,
          "CNC_TRAVEL",
          violation.provenance,
          violation.message()));
      }
    }
    if (ops.length == 0 && diagnostics.length == 0) {
      diagnostics.push(CncDiagnostic(Error,
        "CNC_EMPTY",
        Provenance(1, 1, 0),
        "G-code contains no executable motion or barrier"));
    }
    diagnostics.sort((a, b) -> {
      if (a.span.line != b.span.line) return a.span.line - b.span.line;
      return a.span.column - b.span.column;
    });
    return CncCompileResult(program, diagnostics, interpreter.homes);
  }

  static function setupFor(controller:CncController, id:String):Setup {
    final offset = controller.workOffset(controller.gCodeForSetup(id));
    return Setup(id, Vec3(offset[0], offset[1], offset[2]));
  }
}
