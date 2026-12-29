package materia.cnc;

import materia.toolpath.path.Provenance;

enum CncSeverity {
  Error;
  Warning;
}

/** Stable code and source location for parser, interpreter, and lowering errors. */
class CncDiagnostic extends Exception {

  public function new(public final severity:CncSeverity, public final code:String, public final span:Provenance,
      message:String) {
    super(message);
  }

  override public function toString():String return 'G-code line ${span.line} column ${span.column}: $message';
}
