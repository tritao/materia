package materia.robot.mobile;

import materia.spatial.Pose2;

/** Body-frame planar velocity: +X forward, +Y lateral, and +Z yaw rate. */
class Twist2 {

  public function new(public final linear:Float = 0.0, public final angular:Float = 0.0,
      public final lateral:Float = 0.0) {
    if (!Math.isFinite(linear)
      || !Math.isFinite(angular) || !Math.isFinite(lateral)) {
      throw "Twist2 values must be finite";
    }
  }

  public static function zero():Twist2 return Twist2();

  /** Integrates this constant body-frame velocity from `pose` for a non-negative duration. */
  public function integrate(pose:Pose2, durationSeconds:Float):Pose2 {
    if (!Math.isFinite(durationSeconds)
      || durationSeconds < 0.0) {
      throw "Pose2 integration requires a finite non-negative duration";
    }
    return pose.integrateDisplacement(linear * durationSeconds,
      angular * durationSeconds,
      lateral * durationSeconds);
  }
}
