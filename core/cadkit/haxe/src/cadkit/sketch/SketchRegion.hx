package cadkit.sketch;

/**
  A bounded area the sketch's curves enclose: its boundary as pieces of entities, its
  area, and a name that stays the same while the sketch keeps the same shape of regions (see `SketchRegionNames`).
  Construction entities enclose nothing.
 */
class SketchRegion {
  /** `r.` and the entities of the outer boundary, then the holes' after `|`; stable under dimension edits. */
  public var name:String;
  public final area:Float;
  /** A point strictly inside the region, in sketch coordinates. */
  public final insideX:Float;
  public final insideY:Float;
  /** Curves crossed by a ray from the inside point to infinity: odd for what an even-odd fill would fill. */
  public final crossings:Int;
  /** Outer boundary first, then each hole, in walking order (the outer counterclockwise, holes clockwise). */
  public final pieces:Array<SketchRegionPiece>;

  public function new(name:String, area:Float, insideX:Float, insideY:Float, crossings:Int,
      pieces:Array<SketchRegionPiece>) {
    this.name = name;
    this.area = area;
    this.insideX = insideX;
    this.insideY = insideY;
    this.crossings = crossings;
    this.pieces = pieces;
  }

  /** Whether an even-odd fill would fill the region: the default for what a feature takes from a sketch. */
  public function filled():Bool
    return crossings % 2 == 1;

  /** The pieces of each loop: the outer boundary at index 0, then the holes. */
  public function loops():Array<Array<SketchRegionPiece>> {
    var result:Array<Array<SketchRegionPiece>> = [];
    for (piece in pieces) {
      while (result.length <= piece.loop)
        result.push([]);
      result[piece.loop].push(piece);
    }
    return result;
  }
}
