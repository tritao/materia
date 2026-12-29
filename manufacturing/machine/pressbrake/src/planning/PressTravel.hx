package materia.machine.pressbrake.planning;

/** A finite travel interval in mm. A fixed optional axis has equal endpoints. */
class PressTravel {
  public function new(public final lower:Float, public final upper:Float) {
    if (!Math.isFinite(lower) || !Math.isFinite(upper) || upper < lower) throw "Invalid press travel interval";
  }
}
