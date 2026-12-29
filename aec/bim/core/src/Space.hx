package materia.bim.core;

/** Primary footprint rectangle for a `Space`, in mm. */
typedef SpaceBounds = {
  x:Int,
  y:Int,
  width:Int,
  depth:Int
}

/** One spatial identity. The public dimensions bound the union of its footprint parts. */
class Space {
  public final x:Int;
  public final y:Int;
  public final width:Int;
  public final depth:Int;
  public final parts:Array<FootprintPart>;
  public final labelPart:FootprintPart;
  public final furniture:Array<{label:String, bounds:FootprintPart, role:String}> = [];

  public function new(public final id:String, public final label:String, public final use:String,
      bounds:SpaceBounds, ?extensions:Array<FootprintPart>) {
    final primary = FootprintPart(id, bounds.x, bounds.y, bounds.width, bounds.depth);
    parts = [primary];
    var left = bounds.x;
    var bottom = bounds.y;
    var right = primary.east();
    var top = primary.north();
    var largest = primary;
    if (extensions != null) {
      for (p in extensions) {
        parts.push(p);
        left = left.min(p.x);
        bottom = bottom.min(p.y);
        right = right.max(p.east());
        top = top.max(p.north());
        if (p.width * 1.0 * p.depth > largest.width * 1.0 * largest.depth) largest = p;
      }
    }
    labelPart = largest;
    this.x = left;
    this.y = bottom;
    this.width = right - left;
    this.depth = top - bottom;
  }

  public function east():Int return x + width;
  public function north():Int return y + depth;
  public function areaM2():Float {
    var area = 0.0;
    for (p in parts) area += p.width * 1.0 * p.depth;
    return area / 1000000.0;
  }

  public function validateFootprint():Result<Void, String> {
    if (width <= 0 || depth <= 0) return Err('Invalid footprint extent #$id');
    final reached = [parts[0]];
    for (i in 0...parts.length) {
      final p = parts[i];
      if (p.width <= 0 || p.depth <= 0 || p.x > 2147483647 - p.width || p.y > 2147483647 - p.depth)
        return Err('Invalid footprint part #${p.id}');
      for (j in 0...i) {
        if (p.overlaps(parts[j])) return Err('Overlapping parts of room #$id');
      }
    }
    var cursor = 0;
    while (cursor < reached.length) {
      final current = reached[cursor++];
      for (p in parts) {
        if (current.touches(p) && !reached.contains(p)) reached.push(p);
      }
    }
    if (reached.length != parts.length) return Err('Parts of room #$id must share an edge');
    return Ok();
  }
}
