package cadkit.sketch.edit;

/** One way out of a conflict: constraints to delete, and what the sketch is like once they are gone (checked by solving without them). */
class ResolutionSet {
  public final constraintIds:Array<String>;
  /** The sketch solves without them. */
  public final restores:Bool;
  /** ... and nothing is left over-constrained (it solves as under- or fully constrained, not merely redundant). */
  public final clean:Bool;
  /** The sketch's degrees of freedom without them, when it solves. */
  public final degreesOfFreedom:Int;

  public function new(constraintIds:Array<String>, restores:Bool, clean:Bool, degreesOfFreedom:Int) {
    this.constraintIds = constraintIds;
    this.restores = restores;
    this.clean = clean;
    this.degreesOfFreedom = degreesOfFreedom;
  }

  public function label():String
    return "Delete " + constraintIds.join(", ");
}
