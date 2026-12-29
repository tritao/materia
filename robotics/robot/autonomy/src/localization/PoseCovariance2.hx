package materia.robot.localization;

/** Symmetric 3×3 covariance for planar x, y, and yaw. */
class PoseCovariance2 {

  public function new(public final xx:Float = 0.0,
      public final xy:Float = 0.0,
      public final xYaw:Float = 0.0,
      public final yy:Float = 0.0,
      public final yYaw:Float = 0.0,
      public final yawYaw:Float = 0.0) {
    for (value in [xx,
      xy, xYaw, yy, yYaw, yawYaw]) {
      if (!Math.isFinite(value)) throw "Pose covariance values must be finite";
    }
    if (xx < 0.0 || yy < 0.0 || yawYaw < 0.0) throw "Pose covariance variances must be non-negative";
  }

  public static function zero():PoseCovariance2 return PoseCovariance2();
}
