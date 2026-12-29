package materia.arch;

/** Note footprints in the same display units as the labels being placed. */
struct NoteBox {
  public final x:Float;
  public final y:Float;
  public final halfWidth:Float;
  public final halfHeight:Float;

  public static function layout(notes:Array<PlanNote>, x:(Float) -> Float, y:(Float) -> Float, size:Float,
      halfHeight:Float):Array<NoteBox>
    return [for (n in notes) NoteBox(x(n.x), y(n.y), n.width(size) / 2, halfHeight)];

  /** Keep the room label centred horizontally. Prefer the nearest clear gap within the room. */
  public static function clearY(boxes:Array<NoteBox>, candidate:NoteBox, top:Float, bottom:Float, gap:Float):Float {
    final x = candidate.x;
    final y = candidate.y;
    final halfWidth = candidate.halfWidth;
    final halfHeight = candidate.halfHeight;
    if (boxes.length == 0) return y;
    final nearby = boxes.filter(b -> Math.abs(b.x - x) < b.halfWidth + halfWidth + gap);
    function blocked(at:Float):Bool
      return nearby.exists(b -> Math.abs(b.y - at) + 0.0001 < b.halfHeight + halfHeight + gap);
    if (!blocked(y)) return y;
    var best = y;
    var distance = Math.POSITIVE_INFINITY;
    for (box in nearby) {
      for (side in [-1, 1]) {
        final at = box.y + side * (box.halfHeight + halfHeight + gap);
        if (at - halfHeight < top || at + halfHeight > bottom || Math.abs(at - y) >= distance || blocked(at)) continue;
        distance = Math.abs(at - y);
        best = at;
      }
    }
    return best;
  }
}
