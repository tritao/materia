package app;

import materia.project.SceneArtifact.SceneArtifactPrinting;
import toolpathkit.motion.PrintingMotionBinding;
import toolpathkit.path.Point3;

/** Shared parser/lowering for device execution and geometry preview. No runtime owner. */
class PrintMotionDefinition {
  final job:SceneArtifactPrinting;
  final configured:PrintingMotionBinding;
  final controller:cnckit.CncController;
  public function new(job:SceneArtifactPrinting,configured:PrintingMotionBinding) {
    this.job=job; this.configured=configured; controller=configured.gcodeController();
  }
  public function compile(position:Point3):{
    program:motionkit.program.MotionProgram,sourceMap:toolpathkit.motion.ToolpathSourceMap,
    toolpath:toolpathkit.path.ToolpathProgram
  } {
    var compiled=cnckit.CncCompiler.compileDetailed(job.source,controller,position,configured.machine.travel);
    var errors=[for (diagnostic in compiled.diagnostics)
      if (diagnostic.severity==cnckit.CncDiagnostic.CncSeverity.Error) diagnostic.toString()];
    if (errors.length>0) throw 'The print program: ${errors.join("; ")}';
    var lowered=toolpathkit.motion.ToolpathMotion.lower(compiled.program,configured.machine);
    if (lowered.program==null)
      throw 'The print program: ${[for (diagnostic in lowered.diagnostics) diagnostic.message].join("; ")}';
    return {program:lowered.program,sourceMap:lowered.sourceMap,toolpath:compiled.program};
  }
}
