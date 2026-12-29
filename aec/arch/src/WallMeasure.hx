package materia.arch;

import materia.bim.core.Storey;
import materia.bim.core.Wall;

/** Temporary baseline dimension. The fixed witness and side stay put while typing. */
struct WallMeasure {
  public final reference:Int;
  public final side:Int;
  public final across:Float;

  public function distance(target:Int):Float return (target * 1.0 - reference) * side;

  public function offset(origin:Int, text:String):Null<Float> {
    final length = DraftDistance.parse(text);
    return length > 0 ? reference * 1.0 - origin + side * length : null;
  }

  /** For an endpoint measure from the other end. For a move, use the closest
      parallel baseline on each side with a positive projected overlap. */
  public static function find(level:Storey, wall:Wall, finish:Null<Bool>, at:Int):Array<WallMeasure> {
    final start = wall.vertical ? wall.y : wall.x;
    final line = wall.vertical ? wall.x : wall.y;
    if (finish != null) return [WallMeasure(finish ? start : start + wall.length, finish ? 1 : -1, line)];
    var lower:Null<WallMeasure> = null;
    var upper:Null<WallMeasure> = null;
    for (other in level.walls) {
      if (other.id == wall.id || other.vertical != wall.vertical) continue;
      final ref = wall.vertical ? other.x : other.y;
      if (ref == at || ref == line) continue;
      final low = Math.max(start, wall.vertical ? other.y : other.x);
      final high = Math.min(start + wall.length, wall.vertical ? other.endY() : other.endX());
      if (high <= low) continue;
      final cross = (low + high) / 2;
      if (ref < at && (lower == null || ref > lower.reference))
        lower = WallMeasure(ref, 1, cross);
      if (ref > at && (upper == null || ref < upper.reference))
        upper = WallMeasure(ref, -1, cross);
    }
    final result:Array<WallMeasure> = [];
    if (lower != null) result.push(lower);
    if (upper != null) result.push(upper);
    return result;
  }
}
