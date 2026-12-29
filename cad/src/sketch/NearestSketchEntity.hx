package materia.cad.sketch;

/** The point of a sketch entity nearest a query point. */
class NearestSketchEntity {
  /** 0 at the entity's start, 1 at its end. */
  public final t:Float;

  public function new(public final entity:String, public final x:Float, public final y:Float, t:Float,
      public final distance:Float) {
    this.t = t;
  }
}
