package nativekit.sim;

/** One measured world contact, including object/object and robot/object pairs. SI units. */
struct SimContact {
  public final bodyA:Int;
  public final bodyB:Int;
  public final distance:Float;
  public final active:Bool;
  public final wrenchValid:Bool;
  /** World-axis contact force acting on bodyA; negate it for bodyB (newtons). */
  public final force:Array<Float>;
}
