package materia.cad.sketch;

/** Where a conic touches a line, as `SketchConic.contact` finds it: the parameter, the point, and how the point moves with S, the apex, E and the weight. */
struct ConicContact implements Hashable {
  /** The point moves with the weight w by (P - C) times this; `SketchConic.weightSlope` takes it on to rho. */
  public final wW:Float;

  public function new(public final u:Float, public final x:Float, public final y:Float, public final wS:Float,
      public final wP:Float, public final wE:Float, wW:Float) {
    this.wW = wW;
  }
}
