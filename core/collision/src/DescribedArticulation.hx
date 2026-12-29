package materia.collision;

/**
 * One articulation of a `CollisionDescription` (a robot, a CAD mechanism):
 * its bodies, and the reference configuration they are posed at when the
 * description is built (CL-D3: overlap at reference applies among them).
 */
class DescribedArticulation {
  /** What the reference configuration is ("home", "zero", or the caller's name). */
  public final reference:String;

  public function new(public final name:String, public final bodies:Array<Int>, reference:String) {
    this.reference = reference;
  }
}
