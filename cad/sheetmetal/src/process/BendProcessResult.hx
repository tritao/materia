package materia.cad.sheetmetal.process;

/** Predicted dimensions are mm, angles radians and force kN. Radii refer to the inner surface. */
struct BendProcessResult {
  public final innerRadius:Float;
  public final loadedRadius:Float;
  public final targetAngle:Float;
  public final loadedAngle:Float;
  public final overbend:Float;
  public final depth:Float;
  public final analyticDepth:Float;
  public final depthOffset:Float;
  /** A radius/depth measurement applied; force and flange minimum remain assumed. */
  public final calibrated:Bool;
  public final force:Float;
  public final minimumFlange:Float;
  public final radiusBend:Bool;
  public final recommendedOpening:Bool;
}
