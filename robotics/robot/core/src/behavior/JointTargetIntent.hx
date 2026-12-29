package materia.robot.behavior;

/** One expiring joint command emitted by a Haxeon behavior. */
class JointTargetIntent {
  /** Absolute same-process monotonic deadline; zero means no expiry. */
  public final expiryNs:Int64;

  public function new(public final joint:Int, public final mode:Int, public final target:Float, expiryNs:Int64) {
    this.expiryNs = expiryNs;
  }
}
