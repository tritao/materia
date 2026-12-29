package materia.machine.pressbrake.planning;

/** Contact datums of one installed station in the open press frame, in mm. */
class PressStationGeometry {
  /** Positive contact depth is below the die top; negative depth is above it. */
  public function ramTravel(depth:Float):Float return openTipHeight - dieTopHeight + depth;
  public function new(public final id:String, public final dieTopHeight:Float, public final punchLineY:Float,
      public final openTipHeight:Float) {
    if (id == null || id == "" || !Math.isFinite(dieTopHeight) || !Math.isFinite(punchLineY)
      || !Math.isFinite(openTipHeight) || openTipHeight <= dieTopHeight) {
      throw "Invalid open tooling station datums";
    }
  }
}
