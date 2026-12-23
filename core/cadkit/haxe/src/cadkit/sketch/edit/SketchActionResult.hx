package cadkit.sketch.edit;

/** What a command did: whether it changed the sketch, and what to tell the user (an error, or a warning on success). */
class SketchActionResult {
  public final ok:Bool;
  public final message:String;
  /** The constraint a command made, when it made one (a dimension about to be edited, say). */
  public var created:Null<String> = null;

  public function new(ok:Bool, message:String = "") {
    this.ok = ok;
    this.message = message;
  }

  public static function success(message:String = ""):SketchActionResult
    return new SketchActionResult(true, message);

  public static function failure(message:String):SketchActionResult
    return new SketchActionResult(false, message);
}
