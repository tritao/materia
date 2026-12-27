package cadkit.sketch;

/** The nearest point of a conic to a point, as `SketchConic.foot` finds it. */
class ConicFoot {
  /** The signed distance (Q - C(u)) . n: zero when the point is on the conic. */
  public final r:Float;
  public final u:Float;
  /** Its gradient over Q.x, Q.y, S.x, S.y, P.x, P.y, E.x, E.y, rho. */
  public final g:Array<Float>;

  public function new(r:Float, u:Float, g:Array<Float>) {
    this.r = r;
    this.u = u;
    this.g = g;
  }
}
