package materia.motion.planner;

/** Corner policy for geometric-path planning. */
class PathPlanningOptions {

  public function new(public final exactStop:Bool = true,
      public final blendTolerance:Float = 0.0,
      public final maxBlendTurnAngleRadians:Float = Math.PI * 5.0 / 6.0) {
    if (!Math.isFinite(blendTolerance)
      || blendTolerance < 0.0) {
      throw "Path blend tolerance must be finite and non-negative";
    }
    if (!Math.isFinite(maxBlendTurnAngleRadians) || maxBlendTurnAngleRadians <= 0.0
      || maxBlendTurnAngleRadians >= Math.PI) {
      throw "Path maximum blend turn angle must be between zero and pi";
    }
  }

  public static function exactStopMode():PathPlanningOptions return PathPlanningOptions(true, 0.0);

  public static function blend(tolerance:Float,
      maxTurnAngleRadians:Float = Math.PI * 5.0 / 6.0):PathPlanningOptions return PathPlanningOptions(false,
    tolerance,
    maxTurnAngleRadians);
}
