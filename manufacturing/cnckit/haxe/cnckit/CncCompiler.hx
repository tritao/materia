package cnckit;

import cnckit.CncDiagnostic.CncSeverity;
import cnckit.interp.CncInterpreter;
import cnckit.parse.CncLexer;
import cnckit.printer.PrinterInterpreter;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryOffset;
import toolpathkit.path.Provenance;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Setup;
import toolpathkit.setup.TravelEnvelope;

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
    var initial = start ?? new Vec3(0.0, 0.0, 0.0);
    if (!Math.isFinite(initial.x)
      || !Math.isFinite(initial.y) || !Math.isFinite(initial.z)) {
      throw "CNC start needs finite XYZ";
    }
    if (controller.dialect == Printer) return compilePrinter(source, controller, initial, travel);
    var setups = [setupFor(controller, "1")];
    if (source == null) {
      var error = new CncDiagnostic(Error, "CNC_NULL_SOURCE", new Provenance(1, 1, 0), "CNC source must not be null");
      return new CncCompileResult(new ToolpathProgram([], controller.toolLibrary, setups), [error]);
    }
    var parsed = CncLexer.parse(source);
    var interpreter = new CncInterpreter(controller, initial);
    var interpreted = interpreter.interpret(parsed.blocks);
    var compensated = CncCompensator.resolve(interpreted);
    var machineOps = compensated.ops;
    var diagnostics = parsed.diagnostics.concat(interpreter.diagnostics);
    diagnostics = diagnostics.concat(compensated.diagnostics);
    var known = new Map<String, Bool>();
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
    var ops:Array<ToolpathOp> = [];
    var offset = controller.workOffset(54), toolLength = 0.0;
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
      for (violation in travel.check(new ToolpathProgram(ops,
        controller.toolLibrary, setups))) {
        diagnostics.push(new CncDiagnostic(Error,
          "CNC_TRAVEL",
          violation.provenance,
          violation.message()));
      }
    }
    if (ops.length == 0 && diagnostics.length == 0) {
      diagnostics.push(new CncDiagnostic(Error,
        "CNC_EMPTY",
        new Provenance(1, 1, 0),
        "G-code contains no executable motion or barrier"));
    }
    diagnostics.sort((a, b) -> {
      if (a.span.line != b.span.line) return a.span.line - b.span.line;
      return a.span.column - b.span.column;
    });
    return new CncCompileResult(new ToolpathProgram(ops, controller.toolLibrary, setups), diagnostics);
  }

  /**
    Tower coordinates use their installed guide-zero datums. Imported
    stations are at the tower planes, with work offsets resolved.
   **/
  public static function compileHotWire(source:String,
      controller:CncController, ?start:Array<Float>):CncCompileResult {
    var settings = controller.hotwire;
    if (settings == null) throw "Hot-wire import needs a configured hot-wire controller";
    var setup = new Setup("1", new Vec3(0, 0, 0), null, settings.frame, settings.wires);
    if (source == null) {
      return new CncCompileResult(new ToolpathProgram([], controller.toolLibrary, [setup]),
        [new CncDiagnostic(Error, "CNC_NULL_SOURCE", new Provenance(1, 1, 0), "CNC source must not be null")]);
    }
    var parsed = CncLexer.parse(source, HotWire);
    var interpreter = new cnckit.hotwire.HotWireInterpreter(settings, start ?? [0.0, 0.0, 0.0, 0.0]);
    var ops = interpreter.interpret(parsed.blocks), diagnostics = parsed.diagnostics.concat(interpreter.diagnostics);
    if (ops.length == 0 && diagnostics.length == 0) {
      diagnostics.push(new CncDiagnostic(Error,
        "CNC_EMPTY",
        new Provenance(1, 1, 0),
        "G-code contains no executable motion or barrier"));
    }
    diagnostics.sort((a, b) -> a.span.line == b.span.line ? a.span.column - b.span.column : a.span.line - b.span.line);
    return new CncCompileResult(new ToolpathProgram(ops, controller.toolLibrary, [setup]), diagnostics);
  }

  /** Printer G-code: one setup at the machine origin, markers and comments kept. */
  static function compilePrinter(source:String,
      controller:CncController, start:Vec3, travel:Null<TravelEnvelope>):CncCompileResult {
    var setups = [new Setup("1", new Vec3(0.0, 0.0, 0.0))];
    if (source == null) {
      var error = new CncDiagnostic(Error, "CNC_NULL_SOURCE", new Provenance(1, 1, 0), "CNC source must not be null");
      return new CncCompileResult(new ToolpathProgram([], controller.toolLibrary, setups), [error]);
    }
    var parsed = CncLexer.parse(source, Printer);
    var interpreter = new PrinterInterpreter(controller, start);
    var ops = interpreter.interpret(parsed.blocks);
    var diagnostics = parsed.diagnostics.concat(interpreter.diagnostics);
    var program = new ToolpathProgram(ops, controller.toolLibrary, setups);
    if (travel != null) {
      for (violation in travel.check(program)) {
        diagnostics.push(new CncDiagnostic(Error,
          "CNC_TRAVEL",
          violation.provenance,
          violation.message()));
      }
    }
    if (ops.length == 0 && diagnostics.length == 0) {
      diagnostics.push(new CncDiagnostic(Error,
        "CNC_EMPTY",
        new Provenance(1, 1, 0),
        "G-code contains no executable motion or barrier"));
    }
    diagnostics.sort((a, b) -> {
      if (a.span.line != b.span.line) return a.span.line - b.span.line;
      return a.span.column - b.span.column;
    });
    return new CncCompileResult(program, diagnostics, interpreter.homes);
  }

  static function setupFor(controller:CncController, id:String):Setup {
    var offset = controller.workOffset(controller.gCodeForSetup(id));
    return new Setup(id, new Vec3(offset[0], offset[1], offset[2]));
  }
}
