package materia.motion;

/** A machine-coordinate target for one logical motion axis. */
class AxisTarget {

  public function new(public final axis:String, public final position:Float) {
    if (axis == null || axis.trim() == "") throw "Axis target needs a non-empty axis ID";
    if (!Math.isFinite(position)) throw "Axis target position must be finite";
  }
}
