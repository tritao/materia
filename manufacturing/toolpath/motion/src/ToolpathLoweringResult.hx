package materia.toolpath.motion;

import materia.motion.program.MotionProgram;

class ToolpathLoweringResult {
  /** How many corners between moves the path stops at, by reason; tangent-continuous and rounded corners are not among them. */
  public final stops:Map<String, Int>;

  public function new(public final program:Null<MotionProgram>,
      public final sourceMap:ToolpathSourceMap,
      public final diagnostics:Array<ToolpathDiagnostic>,
      ?stops:Map<String, Int>) {
    this.stops = stops ?? Map();
  }
}
