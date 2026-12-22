package toolpathkit.motion;

import toolpathkit.path.Provenance;

/** A fatal wire preflight diagnostic, retaining the authored source span. */
class WireProcessError {
  public final diagnostic:ToolpathDiagnostic;
  public final timeSeconds:Null<Float>;

  public function new(code:String, source:Provenance, message:String, ?timeSeconds:Float) {
    diagnostic = new ToolpathDiagnostic(code, source, message);
    this.timeSeconds = timeSeconds;
  }

  public function toString():String {
    var source = diagnostic.provenance;
    var location = source.kind == Cam
      ? 'CAM operation ${source.operationId}' : 'G-code line ${source.line} column ${source.column}';
    if (source.featureRef != null) location += ' (${source.featureRef})';
    if (timeSeconds != null) location += ' at compiled plan time $timeSeconds s';
    return '${diagnostic.code}: $location: ${diagnostic.message}';
  }
}
