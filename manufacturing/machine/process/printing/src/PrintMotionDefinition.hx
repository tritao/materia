package materia.machine.process.printing;

import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncDiagnostic.CncSeverity;
import materia.motion.program.MotionProgram;
import materia.spatial.Vec3;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.motion.ToolpathSourceMap;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/** Shared parser/lowering for device execution and geometry preview. No runtime owner. */
class PrintMotionDefinition {
  final controller:CncController;

  public function new(final job:SceneArtifactPrinting, final configured:PrintingMotionBinding) {
    controller = configured.gcodeController();
  }

  public function compile(position:Vec3):{
    program:MotionProgram,
    sourceMap:ToolpathSourceMap,
    toolpath:ToolpathProgram
  } {
    final compiled = CncCompiler.compileDetailed(job.source, controller, position, configured.machine.travel);
    final errors = [for (diagnostic in compiled.diagnostics) if (diagnostic.severity
      == CncSeverity.Error) diagnostic.toString()];
    if (errors.length > 0) throw 'The print program: ${errors.join("; ")}';
    final lowered = ToolpathMotion.lower(compiled.program, configured.machine);
    final loweredProgram = lowered.program;
    if (loweredProgram
      == null) {
      throw 'The print program: ${[for (diagnostic in lowered.diagnostics) diagnostic.message].join("; ")}';
    }
    return {program: loweredProgram, sourceMap: lowered.sourceMap, toolpath: compiled.program};
  }
}
