package cadkit.sketch;

/** The point of a sketch entity nearest a query point. */
class NearestSketchEntity {
  public final entity:String;
  public final x:Float;
  public final y:Float;
  /** 0 at the entity's start, 1 at its end. */
  public final t:Float;
  public final distance:Float;

  public function new(entity:String, x:Float, y:Float, t:Float, distance:Float) {
    this.entity = entity;
    this.x = x;
    this.y = y;
    this.t = t;
    this.distance = distance;
  }
}
