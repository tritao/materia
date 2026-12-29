package materia.stock.hobbing;
/** Controller sample. Rotary positions are unwrapped radians. */
class HobbingKeyframe {
  public function new(public final time:Float, public final axes:HobbingAxes) {
    if (!Math.isFinite(time)) throw "controller sample time must be finite";
  }
}
