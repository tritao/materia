package materia.cad.sketch;

/** The curvature comb of one curve (see `SketchCurvature`): where it was sampled, the teeth, and the curvature at each sample. */
class CurvatureComb {
  /** The entity it is for. */
  public final entityId:String;
  /** Sample points along the curve, as x, y pairs. */
  public final points:Array<Float>;
  /** The signed curvature at each sample (positive when the curve turns counterclockwise as it is walked from its start to its end). */
  public final curvature:Array<Float>;
  /** Teeth as x0, y0, x1, y1 groups: from each sample point away from the centre of curvature, as long as the curvature times the scale. */
  public final teeth:Array<Float>;

  public function new(entityId:String, points:Array<Float>, curvature:Array<Float>, teeth:Array<Float>) {
    this.entityId = entityId;
    this.points = points;
    this.curvature = curvature;
    this.teeth = teeth;
  }

  /** The largest curvature magnitude along the curve. */
  public function peak():Float {
    var best = 0.0;
    for (value in curvature)
      best = Math.max(best, Math.abs(value));
    return best;
  }
}
