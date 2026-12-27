package app.core.ui;

/** Two scene objects closer than the near distance, colliding when they overlap by more than the contact tolerance. */
class SceneCollisionPair {
  /** Scene object ids, in a stable order. */
  public final a:String;
  /** Signed distance in metres: negative is penetration depth. */
  public final distance:Float;
  /** The closest points, in world metres (on `a`, then on `b`). */
  public final pointA:Array<Float>;

  public function new(a:String, public final b:String, distance:Float, pointA:Array<Float>,
      public final pointB:Array<Float>, final overlapping:Bool) {
    this.a = a;
    this.distance = distance;
    this.pointA = pointA;
  }

  /** Overlapping by more than the contact tolerance; resting or flush objects are only touching. */
  public function colliding():Bool return overlapping;
}
