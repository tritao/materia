package materia.toolpath.motion;

import materia.toolpath.path.Provenance;

/** A lowering warning tied to its authored operation. */
class ToolpathDiagnostic {

  public function new(public final code:String, public final provenance:Provenance, public final message:String) {}
}
