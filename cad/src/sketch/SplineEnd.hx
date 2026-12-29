package materia.cad.sketch;

/** How a spline's first and second derivatives at one end depend on its control points (see `SketchSpline.endCoefficients`). */
class SplineEnd {
  /** The index of the first control point the coefficients are for. */
  public final first:Int;

  public function new(first:Int, public final c1:Array<Float>, public final c2:Array<Float>) {
    this.first = first;
  }
}
