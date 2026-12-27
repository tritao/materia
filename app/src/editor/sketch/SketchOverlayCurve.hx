package app.editor.sketch;

/** One sketch curve ready to draw: its display polyline in sketch units and how it should look. */
class SketchOverlayCurve {
  public final entityId:String;
  /** The polyline as x, y pairs in sketch units. */
  public final points:Array<Float>;
  public final construction:Bool;
  /** The constraints leave it free to move. */
  public final free:Bool;
  public final selected:Bool;
  /** The pointer is over it. */
  public final hovered:Bool;

  public function new(entityId:String, points:Array<Float>, construction:Bool, free:Bool, selected:Bool,
      hovered:Bool = false) {
    this.entityId = entityId;
    this.points = points;
    this.construction = construction;
    this.free = free;
    this.selected = selected;
    this.hovered = hovered;
  }
}
