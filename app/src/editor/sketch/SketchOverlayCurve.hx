package app.editor.sketch;

/** One sketch curve ready to draw: its display polyline in sketch units and how it should look. */
class SketchOverlayCurve {
  /** The polyline as x, y pairs in sketch units. */
  public final points:Array<Float>;
  /** The constraints leave it free to move. */
  public final free:Bool;
  /** The pointer is over it. */
  public final hovered:Bool;

  public function new(public final entityId:String, points:Array<Float>, public final construction:Bool, free:Bool,
      public final selected:Bool,
      hovered:Bool = false) {
    this.points = points;
    this.free = free;
    this.hovered = hovered;
  }
}
