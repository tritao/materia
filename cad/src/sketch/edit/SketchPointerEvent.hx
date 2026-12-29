package materia.cad.sketch.edit;

/** A pointer event in sketch coordinates, with the modifiers a tool cares about. */
struct SketchPointerEvent implements Hashable {
  /** How many sketch units one screen pixel covers at this zoom. */
  public final pixel:Float;
  /** 1 for a press, 2 for the second press of a double click. */
  public final clicks:Int;

  public function new(public final x:Float, public final y:Float, pixel:Float, public final shift:Bool = false,
      public final ctrl:Bool = false, clicks:Int = 1) {
    this.pixel = pixel;
    this.clicks = clicks;
  }
}
