package materia.cad.sketch.edit;

/** What a command did: whether it changed the sketch, and what to tell the user (an error, or a warning on success). */
class SketchActionResult {
  /** The constraint a command made, when it made one (a dimension about to be edited, say). */
  public var created:Null<String> = null;

  public function new(public final ok:Bool, public final message:String = "") {}

  public static function success(message:String = ""):SketchActionResult
    return SketchActionResult(true, message);

  public static function failure(message:String):SketchActionResult
    return SketchActionResult(false, message);
}
