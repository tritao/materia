import materia.cnc.CncDiagnostic;
import materia.cnc.CncDiagnostic.CncSeverity;
import materia.motion.program.MotionProgram;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.motion.ToolpathSourceMap;
import materia.toolpath.path.ToolpathOp;

/** Test harness for checking interpretation and execution together. */
class CncTestCompiler {
  public final rig:CncTestRig;
  public private(set) var warnings:Array<String> = [];

  public function new(rig:CncTestRig) this.rig = rig;

  public function compileDetailed(source:String):CncTestCompileResult {
    final ir = rig.compileDetailed(source);
    final diagnostics = ir.diagnostics.copy();
    var program:Null<MotionProgram> = null;
    var sourceMap = ToolpathSourceMap();
    if (ir.program.ops.length > 0) {
      try {
        final lowered = ToolpathMotion.lower(ir.program, rig.binding);
        program = lowered.program;
        sourceMap = lowered.sourceMap;
        for (warning in lowered.diagnostics) {
          diagnostics.push(CncDiagnostic(Warning,
            warning.code,
            warning.provenance,
            warning.message));
        }
      } catch (error:Exception) {
        diagnostics.push(CncDiagnostic(Error,
          "CNC_LOWER",
          materia.toolpath.path.Provenance(1, 1, 0),
          '$error'));
      }
    }
    diagnostics.sort((a, b) -> {
      if (a.span.line != b.span.line) return a.span.line - b.span.line;
      return a.span.column - b.span.column;
    });
    warnings = [for (diagnostic in diagnostics) if (diagnostic.severity
      == Warning) 'G-code line ${diagnostic.span.line}: ${diagnostic.message}'];
    return CncTestCompileResult(program, ir.program.ops, sourceMap, diagnostics);
  }

  public function compile(source:String):MotionProgram {
    final result = compileDetailed(source);
    for (diagnostic in result.diagnostics) {
      if (diagnostic.severity == Error) throw diagnostic.toString();
    }
    if (result.program == null) throw "G-code contains no executable motion or barrier";
    return result.program;
  }
}

class CncTestCompileResult {

  public function new(public final program:Null<MotionProgram>,
      public final ops:Array<ToolpathOp>,
      public final sourceMap:ToolpathSourceMap,
      public final diagnostics:Array<CncDiagnostic>) {}
}
