package materia.motion.trajectory;

/**
 * Scalar limits used by a trajectory planner.
 *
 * A zero value means that the caller has not supplied a usable limit yet; a
 * planner must resolve it from the machine or reject the request. Jerk is
 * carried from the beginning so planners can add S-curve profiles without
 * changing the public motion API.
 */
class MotionLimits {

  public function new(public final maxVelocity:Float = 0.0, public final maxAcceleration:Float = 0.0,
      public final maxJerk:Float = 0.0) {
    requireNonnegative(maxVelocity, "maximum velocity");
    requireNonnegative(maxAcceleration, "maximum acceleration");
    requireNonnegative(maxJerk, "maximum jerk");
  }

  static function requireNonnegative(value:Float, label:String):Void {
    if (!Math.isFinite(value) || value < 0.0) throw 'Motion $label must be finite and non-negative';
  }
}
