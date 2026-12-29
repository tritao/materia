package materia.cnc.parse;

import materia.cnc.CncDiagnostic;

class CncParseResult {

  public function new(public final blocks:Array<CncBlock>, public final diagnostics:Array<CncDiagnostic>) {}
}
