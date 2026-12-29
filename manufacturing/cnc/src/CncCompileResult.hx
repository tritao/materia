package materia.cnc;

import materia.toolpath.path.ToolpathProgram;

/** G-code compilation result independent of motion execution. */
class CncCompileResult {
  public final diagnostics:Array<CncDiagnostic>;
  /** Did the program ask to home (`G28`)? Homing is the player's job, so it is not an operation. */
  public final homes:Bool;

  public function new(public final program:ToolpathProgram, diagnostics:Array<CncDiagnostic>, homes:Bool = false) {
    this.diagnostics = diagnostics.copy();
    this.homes = homes;
  }
}
