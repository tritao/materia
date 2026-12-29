package materia.motion;

/**
 * Per-command limits. Zero means use the compiled machine limit. A `planned`
 * joint move goes around obstacles: the compiler's motion planner finds its
 * path (COLLISION.md CL7).
 */
class MotionOptions {
  public final planned:Bool;

  public function new(public final maxVelocity:Float = 0.0,
      public final maxAcceleration:Float = 0.0,
      public final maxJerk:Float = 0.0,
      planned:Bool = false) {
    this.planned = planned == true;
    requireNonnegative(maxVelocity, "maximum velocity");
    requireNonnegative(maxAcceleration, "maximum acceleration");
    requireNonnegative(maxJerk, "maximum jerk");
  }

  static function requireNonnegative(value:Float, label:String):Void {
    if (!Math.isFinite(value) || value < 0.0) throw 'Motion option $label must be finite and non-negative';
  }
}
