package cadkit.sketch.edit;

/** What lies under a point of the sketch: a sketch point or an entity (and where, and how far off). */
class SketchPick {
  /** "point" or "entity". */
  public final kind:String;
  public final id:String;
  /** The picked spot on the point or curve, in sketch coordinates. */
  public final x:Float;
  public final y:Float;
  /** Distance from the query point, in sketch units. */
  public final distance:Float;

  public function new(kind:String, id:String, x:Float, y:Float, distance:Float) {
    this.kind = kind;
    this.id = id;
    this.x = x;
    this.y = y;
    this.distance = distance;
  }
}
