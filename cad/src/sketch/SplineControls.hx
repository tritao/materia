package materia.cad.sketch;

/** A spline's control points in a pose, as coordinate lists, with where each one's variables start. */
class SplineControls {

  public function new(public final xs:Array<Float>, public final ys:Array<Float>, public final vars:Array<Int>,
      public final degree:Int) {}
}
