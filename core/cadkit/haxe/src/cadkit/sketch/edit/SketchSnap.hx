package cadkit.sketch.edit;

/**
	Where a tool's point lands and why: on an existing point, on a line's midpoint,
	on a curve, in line with another point, on the grid, or nowhere in particular. Snapping alone changes nothing in
	the sketch; the tool turns the snap into constraints when it commits.
*/
class SketchSnap {
  /** "point", "midpoint", "curve", "align", "grid" or "free". */
  public final kind:String;
  public final x:Float;
  public final y:Float;
  /** The existing point snapped to ("point"). */
  public final pointId:Null<String>;
  /** The entity snapped onto ("midpoint": a line; "curve": a line, circle or arc). */
  public final entityId:Null<String>;
  /** Dashed guide lines to draw, as x0, y0, x1, y1 groups ("align"). */
  public final guides:Array<Float>;

  public function new(kind:String, x:Float, y:Float, ?pointId:String, ?entityId:String, ?guides:Array<Float>) {
    this.kind = kind;
    this.x = x;
    this.y = y;
    this.pointId = pointId;
    this.entityId = entityId;
    this.guides = guides == null ? [] : guides;
  }

  /** The glyph or hint to show next to the cursor. */
  public function hint():String
    return switch kind {
      case "point": "coincident";
      case "midpoint": "midpoint";
      case "curve": "on curve";
      case "align": "aligned";
      default: "";
    };
}
