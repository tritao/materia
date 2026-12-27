package cnckit.parse;

import cnckit.CncDiagnostic;

class CncParseResult {

  public function new(public final blocks:Array<CncBlock>, public final diagnostics:Array<CncDiagnostic>) {}
}
