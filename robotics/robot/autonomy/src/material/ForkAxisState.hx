package materia.robot.material;

/** Immutable observed position, velocity, and effort for one fork axis. */
class ForkAxisState {

  public function new(public final position:Float, public final velocity:Float, public final effort:Float) {
    for (value in [position,
      velocity, effort]) {
      if (!Math.isFinite(value)) throw "Fork axis state values must be finite";
    }
  }
}
