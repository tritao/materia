package materia.kinematics;

/** Forward speed (m/s) and yaw rate (rad/s) of a unicycle drive. */
struct UnicycleVelocity {
  public final linear:Float;
  public final angular:Float;
}

/** Wheel-derived bound |v| + |omega| b/2 <= groundSpeed, preserving commanded curvature. */
class UnicycleEnvelope {

  public function new(public final groundSpeed:Float, public final trackWidth:Float) {
    if (!Math.isFinite(groundSpeed) || groundSpeed < 0 || !Math.isFinite(trackWidth)
      || trackWidth <= 0) {
      throw "A wheel velocity envelope needs non-negative speed and positive track width";
    }
  }

  public function pathSpeed(curvature:Float):Float return groundSpeed / (1 + Math.abs(curvature) * trackWidth / 2);

  public function constrain(linear:Float, angular:Float):UnicycleVelocity {
    final requested = Math.abs(linear) + Math.abs(angular) * trackWidth / 2;
    final scale = requested > groundSpeed ? groundSpeed / requested : 1.0;
    return UnicycleVelocity(linear * scale, angular * scale);
  }
}
