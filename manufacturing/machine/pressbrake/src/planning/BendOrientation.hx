package materia.machine.pressbrake.planning;

/** Authored insertion: upward face, end toward the gauge and lateral bend centre, in mm. */
class BendOrientation {
  public function new(public final faceAUp:Bool, public final reverse:Bool, public final bedCenter:Float) {
    if (!Math.isFinite(bedCenter)) throw "Bend centre must be finite press-frame mm";
  }
}
