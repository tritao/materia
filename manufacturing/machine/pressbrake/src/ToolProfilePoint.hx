package materia.machine.pressbrake;

/** A tooling section point in millimetres: across the throat and above the tip. */
class ToolProfilePoint {

  public function new(public final y:Float, public final z:Float) {
    if (!Math.isFinite(y) || !Math.isFinite(z)) throw "Tool profile point needs finite coordinates";
  }
}
