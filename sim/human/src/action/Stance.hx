package materia.human.action;

/** Where a worker stands and how it holds its body to reach a point: what StancePlanner weighs between. */
struct Stance {
  /** Why this depth cannot reach the point, or null when it can. */
  public final failure:Null<String>;
  /** How deep a crouch, 0 upright to 1 the full crouch. */
  public final crouch:Float;
  /** How deep a kneel, 0 upright to 1 the lowest; a stance is a crouch or a kneel, not both. */
  public final kneel:Float;
  public final lean:Float;
  /** How far the body bends at the hips on top of the lean, in radians. */
  public final hinge:Float;
  /** How far back from the point, along the line to it, the shoulder's root stands. */
  public final standDistance:Float;
  /** How far short of clearing the surface's edge the belly falls once the lean and the stretch are spent. */
  public final shortfall:Float;
  /** The unit direction from the worker to the point on the floor. */
  public final ux:Float;
  public final uy:Float;
  public final lateral:Float;
  /** Whether the point is no further below the shoulder than the arm comfortably reaches. */
  public final comfortable:Bool;
  /** Whether the reach ends within `reachMargin` of the arm's limit: possible, but only just. */
  public final tight:Bool;
}
