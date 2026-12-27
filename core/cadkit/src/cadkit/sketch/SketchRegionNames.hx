package cadkit.sketch;

/**
  Names for regions that survive edits. A region is named by the entities that bound
  it: `r.line0+line1+arc2`, with `|` and a hole's entities for each hole. An entity that the other curves split into
  several pieces is told apart by counting its pieces along it: `circle0.1`, `circle0.2`. Changing a dimension moves
  the pieces but not which entity bounds which region, so the name stays; adding a curve that splits a region, or
  removing one that bounded it, changes the names of exactly the regions it touches.
 */
class SketchRegionNames {
  /** Sets each piece's token and each region's name. Regions with the same bounding entities are numbered (`#2`). */
  public static function assign(regions:Array<SketchRegion>):Void {
    // Where along each entity the pieces lie (the same piece seen from the two regions it separates counts once).
    var along = new Map<String, Array<Float>>();
    for (region in regions) {
      for (piece in region.pieces) {
        var list = along.get(piece.entityId);
        if (list == null) {
          list = [];
          along.set(piece.entityId, list);
        }
        if (!contains(list, piece.t))
          list.push(piece.t);
      }
    }
    for (list in along)
      std.Comparison.sort(list);
    for (region in regions) {
      for (piece in region.pieces) {
        var list = along.get(piece.entityId);
        piece.token = (list == null
          || list.length <= 1) ? piece.entityId : piece.entityId + "." + (indexOf(list, piece.t) + 1);
      }
    }
    var seen = new Map<String, Int>();
    for (region in regions) {
      var loops = region.loops();
      var parts:Array<String> = [];
      for (loop in loops) {
        var tokens = [for (piece in loop) piece.token];
        std.Comparison.sort(tokens);
        parts.push(tokens.join("+"));
      }
      var holes = parts.slice(1);
      std.Comparison.sort(holes);
      var name = "r." + (parts.length == 0 ? "" : parts[0]) + (holes.length == 0 ? "" : "|" + holes.join("|"));
      var count = seen.exists(name) ? seen.get(name) + 1 : 1;
      seen.set(name, count);
      region.name = count == 1 ? name : name + "#" + count;
    }
  }

  private static function contains(list:Array<Float>, value:Float):Bool {
    for (item in list) {
      if (Math.abs(item - value) < 1e-6)
        return true;
    }
    return false;
  }

  private static function indexOf(list:Array<Float>, value:Float):Int {
    for (index in 0...list.length) {
      if (Math.abs(list[index] - value) < 1e-6)
        return index;
    }
    return 0;
  }
}
