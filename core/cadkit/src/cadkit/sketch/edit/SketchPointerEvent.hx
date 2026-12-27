package cadkit.sketch.edit;

/** A pointer event in sketch coordinates, with the modifiers a tool cares about. */
struct SketchPointerEvent implements Hashable {
  public final x:Float;
  public final y:Float;
  /** How many sketch units one screen pixel covers at this zoom. */
  public final pixel:Float;
  public final shift:Bool;
  public final ctrl:Bool;
  /** 1 for a press, 2 for the second press of a double click. */
  public final clicks:Int;

  public function new(x:Float, y:Float, pixel:Float, shift:Bool = false, ctrl:Bool = false, clicks:Int = 1) {
    this.x = x;
    this.y = y;
    this.pixel = pixel;
    this.shift = shift;
    this.ctrl = ctrl;
    this.clicks = clicks;
  }
}
