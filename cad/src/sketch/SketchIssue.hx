package materia.cad.sketch;

/** A problem `SketchCheck` found, what it involves, and the constraint that would fix it when there is one. */
class SketchIssue {
  /** "open-end", "gap", "tiny", "overlap" or "empty". */
  public final kind:String;
  /** The points involved (the open end, or the two ends of a gap). */
  public final pointIds:Array<String>;
  /** Where to look, in sketch coordinates; the middle of what is involved. */
  public final x:Float;
  /** A constraint that fixes the problem (the two ends of a gap made one point), or null. */
  public final fix:Null<SketchConstraint>;

  public function new(kind:String, public final message:String, public final entityIds:Array<String>,
      pointIds:Array<String>, x:Float, public final y:Float,
      ?fix:SketchConstraint) {
    this.kind = kind;
    this.pointIds = pointIds;
    this.x = x;
    this.fix = fix;
  }
}
