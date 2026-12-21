package cadkit.sketch;

/** A problem `SketchCheck` found, what it involves, and the constraint that would fix it when there is one. */
class SketchIssue {
  /** "open-end", "gap", "tiny", "overlap" or "empty". */
  public final kind:String;
  public final message:String;
  public final entityIds:Array<String>;
  /** The points involved (the open end, or the two ends of a gap). */
  public final pointIds:Array<String>;
  /** Where to look, in sketch coordinates; the middle of what is involved. */
  public final x:Float;
  public final y:Float;
  /** A constraint that fixes the problem (the two ends of a gap made one point), or null. */
  public final fix:Null<SketchConstraint>;

  public function new(kind:String, message:String, entityIds:Array<String>, pointIds:Array<String>, x:Float, y:Float,
      ?fix:SketchConstraint) {
    this.kind = kind;
    this.message = message;
    this.entityIds = entityIds;
    this.pointIds = pointIds;
    this.x = x;
    this.y = y;
    this.fix = fix;
  }
}
