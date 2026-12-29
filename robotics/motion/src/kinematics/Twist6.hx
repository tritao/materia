package materia.motion.kinematics;

/** Immutable linear and angular tool velocity in one reference frame. */
class Twist6 {

  public function new(public final linearX:Float, public final linearY:Float, public final linearZ:Float,
      public final angularX:Float, public final angularY:Float, public final angularZ:Float) {
    if (!Math.isFinite(linearX) || !Math.isFinite(linearY) || !Math.isFinite(linearZ) || !Math.isFinite(angularX)
      || !Math.isFinite(angularY) || !Math.isFinite(angularZ)) {
      throw "Twist6 components must be finite";
    }
  }

  public function toArray():Array<Float> return [linearX, linearY, linearZ, angularX, angularY, angularZ];
}
