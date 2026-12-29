package materia.robot.mobile;

/** Immutable x/y coordinate in a base footprint, measured in metres. */
class FootprintPoint {

  public function new(public final x:Float, public final y:Float) {
    if (!Math.isFinite(x) || !Math.isFinite(y)) throw "Footprint points must be finite";
  }
}
