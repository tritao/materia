package toolpathkit.motion;

import toolpathkit.path.Provenance;

/** A fatal wire preflight diagnostic, retaining the authored source span. */
class WireProcessError extends Exception {
  public final diagnostic:ToolpathDiagnostic;
  public final timeSeconds:Null<Float>;

  public function new(code:String, source:Provenance, message:String, ?timeSeconds:Float) {
    var created = new ToolpathDiagnostic(code, source, message);
    diagnostic = created;
    this.timeSeconds = timeSeconds;
    super(format(created, timeSeconds));
  }

  static function format(diagnostic:ToolpathDiagnostic, timeSeconds:Null<Float>):String {
    var source = diagnostic.provenance;
    var location = source.kind == Cam
      ? 'CAM operation ${source.operationId}' : 'G-code line ${source.line} column ${source.column}';
    if (source.featureRef != null) location += ' (${source.featureRef})';
    if (timeSeconds != null) location += ' at compiled plan time $timeSeconds s';
    return '${diagnostic.code}: $location: ${diagnostic.message}';
  }
}
