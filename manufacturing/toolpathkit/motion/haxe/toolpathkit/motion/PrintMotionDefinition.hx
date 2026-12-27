package toolpathkit.motion;

import cnckit.CncCompiler;
import cnckit.CncController;
import cnckit.CncDiagnostic.CncSeverity;
import materia.project.SceneArtifact.SceneArtifactPrinting;
import motionkit.program.MotionProgram;
import spatialkit.Vec3;
import toolpathkit.path.ToolpathProgram;

/** Shared parser/lowering for device execution and geometry preview. No runtime owner. */
class PrintMotionDefinition {
  final job:SceneArtifactPrinting;
  final configured:PrintingMotionBinding;
  final controller:CncController;

  public function new(job:SceneArtifactPrinting, configured:PrintingMotionBinding) {
    this.job = job;
    this.configured = configured;
    controller = configured.gcodeController();
  }

  public function compile(position:Vec3):{
    program:MotionProgram,
    sourceMap:ToolpathSourceMap,
    toolpath:ToolpathProgram
  } {
    var compiled = CncCompiler.compileDetailed(job.source, controller, position, configured.machine.travel);
    var errors = [for (diagnostic in compiled.diagnostics) if (diagnostic.severity
      == CncSeverity.Error) diagnostic.toString()];
    if (errors.length > 0) throw 'The print program: ${errors.join("; ")}';
    var lowered = ToolpathMotion.lower(compiled.program, configured.machine);
    var loweredProgram = lowered.program;
    if (loweredProgram
      == null) {
      throw 'The print program: ${[for (diagnostic in lowered.diagnostics) diagnostic.message].join("; ")}';
    }
    return {program: loweredProgram, sourceMap: lowered.sourceMap, toolpath: compiled.program};
  }
}
