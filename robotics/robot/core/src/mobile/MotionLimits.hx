package materia.robot.mobile;

/** Configurable speed and acceleration limits for planar base commands. */
class MotionLimits {
  public final maxLateralSpeed:Float;
  public final maxLateralAcceleration:Float;

  public function new(public final maxLinearSpeed:Float,
      public final maxAngularSpeed:Float,
      public final maxLinearAcceleration:Float = 1.0e300,
      public final maxAngularAcceleration:Float = 1.0e300,
      maxLateralSpeed:Float = -1.0,
      maxLateralAcceleration:Float = -1.0) {
    requirePositive(maxLinearSpeed, "maxLinearSpeed");
    requirePositive(maxAngularSpeed, "maxAngularSpeed");
    requirePositive(maxLinearAcceleration, "maxLinearAcceleration");
    requirePositive(maxAngularAcceleration, "maxAngularAcceleration");
    final lateralSpeed = maxLateralSpeed < 0.0 ? maxLinearSpeed : maxLateralSpeed;
    final lateralAcceleration = maxLateralAcceleration < 0.0 ? maxLinearAcceleration : maxLateralAcceleration;
    requirePositive(lateralSpeed, "maxLateralSpeed");
    requirePositive(lateralAcceleration, "maxLateralAcceleration");
    this.maxLateralSpeed = lateralSpeed;
    this.maxLateralAcceleration = lateralAcceleration;
  }

  /** Applies speed limits, then acceleration limits when a duration is supplied. */
  public function constrain(target:Twist2, previous:Twist2, ?durationSeconds:Float):Twist2 {
    if (target == null) throw "MotionLimits requires a target twist";
    var linear = clamp(target.linear, maxLinearSpeed);
    var angular = clamp(target.angular, maxAngularSpeed);
    var lateral = clamp(target.lateral, maxLateralSpeed);
    if (durationSeconds != null) {
      if (!Math.isFinite(durationSeconds)
        || durationSeconds <= 0.0) {
        throw "Acceleration limiting requires a finite positive duration";
      }
      final origin = previous ?? Twist2.zero();
      linear = approach(origin.linear, linear, maxLinearAcceleration * durationSeconds);
      angular = approach(origin.angular, angular, maxAngularAcceleration * durationSeconds);
      lateral = approach(origin.lateral, lateral, maxLateralAcceleration * durationSeconds);
    }
    return Twist2(linear, angular, lateral);
  }

  static function clamp(value:Float, magnitude:Float):Float {
    return if (value > magnitude) magnitude else if (value < -magnitude) -magnitude else value;
  }

  static function approach(from:Float, to:Float, amount:Float):Float {
    if (to > from) return Math.min(to, from + amount);
    return Math.max(to, from - amount);
  }

  static function requirePositive(value:Float, name:String):Void {
    if (Math.isNaN(value) || value <= 0.0) throw '$name must be positive';
  }
}
