package materia.bim.core;

/** A non-overlapping rectangular part of a room in absolute millimetres. */
struct FootprintPart implements std.Equatable {
  public final id:String;
  public final x:Int;
  public final y:Int;
  public final width:Int;
  public final depth:Int;

  /** Leave full-span trimmer strips and shorter header bays at an opening. */
  public function subtract(cut:FootprintPart, turned:Bool):Array<FootprintPart> {
    if (!overlaps(cut)) return [this];
    final left = x.max(cut.x);
    final right = east().min(cut.east());
    final bottom = y.max(cut.y);
    final top = north().min(cut.north());
    final result:Array<FootprintPart> = [];
    function add(a:Int, b:Int, c:Int, d:Int):Void {
      if (c > a && d > b) result.push(FootprintPart(id, a, b, c - a, d - b));
    }
    if (turned) {
      add(x, y, east(), bottom);
      add(x, bottom, left, top);
      add(right, bottom, east(), top);
      add(x, top, east(), north());
    } else {
      add(x, y, left, north());
      add(left, y, right, bottom);
      add(left, top, right, north());
      add(right, y, east(), north());
    }
    return result;
  }

  public function east():Int return x + width;
  public function north():Int return y + depth;
  public function contains(px:Float, py:Float):Bool return px >= x && px <= east() && py >= y && py <= north();
  public function overlaps(b:FootprintPart):Bool
    return x < b.east() && b.x < east() && y < b.north() && b.y < north();
  public function touches(b:FootprintPart):Bool
    return ((x == b.east() || east() == b.x) && y < b.north() && b.y < north())
      || ((y == b.north() || north() == b.y) && x < b.east() && b.x < east());
}
